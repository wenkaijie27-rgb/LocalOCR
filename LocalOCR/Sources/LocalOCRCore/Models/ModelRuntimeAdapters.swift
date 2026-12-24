import CoreGraphics
import CoreML
import CoreVideo
import Foundation

/// The outcome of checking a model: usable, or why not.
public struct ModelCheckResult: Equatable, Sendable {
    public let ok: Bool
    public let message: String?

    public static let passed = ModelCheckResult(ok: true, message: nil)
    public static func passed(_ note: String) -> ModelCheckResult { ModelCheckResult(ok: true, message: note) }
    public static func failed(_ reason: String) -> ModelCheckResult { ModelCheckResult(ok: false, message: reason) }
}

/// What a smoke test needs from the outside world.
public struct ModelSmokeEnvironment: Sendable {
    public var pythonURL: URL?
    public var helperScript: URL?
    public var whisperCLI: String?
    /// A transcription model to run a voice activity model with (whisper-cli needs both).
    public var transcribeModel: URL?
    /// The speaker-diarize tool that runs speaker models.
    public var speakerTool: String?
    public var timeout: TimeInterval

    public init(pythonURL: URL? = nil, helperScript: URL? = nil, whisperCLI: String? = nil, transcribeModel: URL? = nil, speakerTool: String? = nil, timeout: TimeInterval = 900) {
        self.pythonURL = pythonURL
        self.helperScript = helperScript
        self.whisperCLI = whisperCLI
        self.transcribeModel = transcribeModel
        self.speakerTool = speakerTool
        self.timeout = timeout
    }

    @MainActor
    public static func current(settings: AppSettings) -> ModelSmokeEnvironment {
        let base = URL(fileURLWithPath: (settings.ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let python = base.appendingPathComponent(".venv/bin/python")
        let script = base.appendingPathComponent("model_smoke.py")
        let fm = FileManager.default
        let transcribe = ModelLocator.locate(id: settings.subtitleModel, role: .transcribe, settings: settings)
        return ModelSmokeEnvironment(
            pythonURL: fm.isExecutableFile(atPath: python.path) ? python : nil,
            helperScript: fm.fileExists(atPath: script.path) ? script : nil,
            whisperCLI: LocalModelScanner.findWhisperCLI(transcribeBasePath: settings.transcribeBasePath),
            transcribeModel: transcribe,
            speakerTool: SpeakerDiarizerTool.locate(ocrBasePath: settings.ocrBasePath)
        )
    }
}

/// Loads one model format. The catalog, the manual repo field and the installer only offer models whose
/// format has an adapter; pipelines ask the adapter for the file to load instead of hard-coding names.
public protocol ModelRuntimeAdapter: Sendable {
    var runtime: ModelRuntime { get }
    /// Whether a repository or folder with these files (relative paths) holds a model in this format.
    func accepts(fileNames: [String]) -> Bool
    /// The file or folder a pipeline loads, inside an installed model folder (or the file itself).
    func loadablePath(in installed: URL) -> URL?
    /// Quick check without loading: the right files are there and look like this format.
    func validate(_ installed: URL) -> ModelCheckResult
    /// Loads the model and runs it once on a tiny sample.
    func smokeTest(_ installed: URL, role: ModelRole, environment: ModelSmokeEnvironment) async -> ModelCheckResult
}

public enum ModelRuntimeAdapters {
    /// Detection order matters: a detector repo ships an ONNX file next to safetensors and a config.
    public static let all: [any ModelRuntimeAdapter] = [CoreMLRuntimeAdapter(), ONNXRuntimeAdapter(), WhisperCppRuntimeAdapter(), MLXRuntimeAdapter()]

    public static func adapter(for runtime: ModelRuntime) -> (any ModelRuntimeAdapter)? {
        all.first { $0.runtime == runtime }
    }

    public static func detectRuntime(fileNames: [String]) -> ModelRuntime? {
        all.first { $0.accepts(fileNames: fileNames) }?.runtime
    }

    /// The runtime a role would load these files with, if any.
    public static func runtime(for role: ModelRole, fileNames: [String]) -> ModelRuntime? {
        role.runtimes.compactMap { adapter(for: $0) }.first { $0.accepts(fileNames: fileNames) }?.runtime
    }

    public static func hasLoadableFiles(at folder: URL) -> Bool {
        detectRuntime(fileNames: fileNames(in: folder)) != nil
    }

    /// Files at the top of a model folder plus those one folder down ("onnx/model.onnx").
    public static func fileNames(in folder: URL) -> [String] {
        let fm = FileManager.default
        var names: [String] = []
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
            names.append(name)
            let sub = folder.appendingPathComponent(name)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue, !name.lowercased().hasSuffix(".mlpackage"),
               let inner = try? fm.contentsOfDirectory(atPath: sub.path) {
                names += inner.map { "\(name)/\($0)" }
            }
        }
        return names
    }

    /// The path a pipeline should load for an installed model, or nil when its files are not usable.
    public static func loadablePath(for model: DiscoveredModel) -> URL? {
        adapter(for: model.runtime)?.loadablePath(in: URL(fileURLWithPath: model.path))
    }
}

// MARK: - MLX (Hugging Face safetensors + config.json, loaded by mlx-vlm / mlx-lm)

public struct MLXRuntimeAdapter: ModelRuntimeAdapter {
    public init() {}
    public var runtime: ModelRuntime { .mlx }

    public func accepts(fileNames: [String]) -> Bool {
        let top = Set(fileNames.filter { !$0.contains("/") }.map { $0.lowercased() })
        guard top.contains("config.json") else { return false }
        return top.contains { $0.hasSuffix(".safetensors") } || top.contains("model.safetensors.index.json")
    }

    public func loadablePath(in installed: URL) -> URL? {
        validate(installed).ok ? installed : nil
    }

    public func validate(_ installed: URL) -> ModelCheckResult {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: installed.path)) ?? []
        guard accepts(fileNames: names) else {
            return .failed(L10n.now("缺少 config.json 或权重文件", "config.json or the weights are missing"))
        }
        guard let data = try? Data(contentsOf: installed.appendingPathComponent("config.json")),
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            return .failed(L10n.now("config.json 读不出来", "config.json cannot be read"))
        }
        return .passed
    }

    public func smokeTest(_ installed: URL, role: ModelRole, environment: ModelSmokeEnvironment) async -> ModelCheckResult {
        let check = validate(installed)
        guard check.ok else { return check }
        return await PythonSmokeRunner.run(role: role, runtime: runtime, path: installed, environment: environment)
    }
}

// MARK: - whisper.cpp (ggml .bin files)

public struct WhisperCppRuntimeAdapter: ModelRuntimeAdapter {
    public init() {}
    public var runtime: ModelRuntime { .whisperCpp }

    public func accepts(fileNames: [String]) -> Bool {
        fileNames.contains {
            let leaf = ($0 as NSString).lastPathComponent.lowercased()
            return leaf.hasPrefix("ggml-") && leaf.hasSuffix(".bin")
        }
    }

    public func loadablePath(in installed: URL) -> URL? {
        validate(installed).ok ? installed : nil
    }

    public func validate(_ installed: URL) -> ModelCheckResult {
        guard let handle = try? FileHandle(forReadingFrom: installed) else {
            return .failed(L10n.now("找不到模型文件", "Model file not found"))
        }
        defer { try? handle.close() }
        let size = ((try? FileManager.default.attributesOfItem(atPath: installed.path))?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 100_000 else { return .failed(L10n.now("文件不完整", "The file is incomplete")) }
        let magic = (try? handle.read(upToCount: 4)) ?? Data()
        // whisper.cpp writes GGML_FILE_MAGIC (0x67676d6c) little-endian ("lmgg"); newer files may be GGUF.
        guard magic == Data("lmgg".utf8) || magic == Data("GGUF".utf8) else {
            return .failed(L10n.now("不是 whisper.cpp 能读的 ggml 文件", "Not a ggml file whisper.cpp can read"))
        }
        return .passed
    }

    public func smokeTest(_ installed: URL, role: ModelRole, environment: ModelSmokeEnvironment) async -> ModelCheckResult {
        let check = validate(installed)
        guard check.ok else { return check }
        guard let cli = environment.whisperCLI else {
            return .passed(L10n.now("没有 whisper-cli，只检查了文件", "whisper-cli is missing; only the file was checked"))
        }
        let wav = SmokeSamples.speechWAV()
        var args: [String]
        switch role {
        case .voiceActivity:
            guard let transcribe = environment.transcribeModel else {
                return .passed(L10n.now("还没有转写模型，只检查了文件", "No transcription model yet; only the file was checked"))
            }
            args = ["-m", transcribe.path, "--vad", "--vad-model", installed.path]
        default:
            args = ["-m", installed.path]
        }
        args += ["-f", wav.path, "-l", "en", "-t", "2", "-np", "-nt"]
        let result = await ProcessRunner.run(executable: cli, arguments: args, timeout: min(environment.timeout, 300))
        if result.exitCode == 0 { return .passed }
        return .failed(result.timedOut ? L10n.now("试运行超时", "The test run timed out") : L10n.now("试运行失败：\(result.outputTail)", "The test run failed: \(result.outputTail)"))
    }
}

// MARK: - Core ML (.mlpackage / .mlmodelc)

public struct CoreMLRuntimeAdapter: ModelRuntimeAdapter {
    public init() {}
    public var runtime: ModelRuntime { .coreML }

    public func accepts(fileNames: [String]) -> Bool {
        fileNames.contains { name in
            name.split(separator: "/").contains { $0.lowercased().hasSuffix(".mlpackage") || $0.lowercased().hasSuffix(".mlmodelc") }
        }
    }

    /// Files of a speaker pipeline: several models loaded together, so the folder itself is what loads.
    static let speakerPipelineFiles = ["Segmentation.mlmodelc", "FBank.mlmodelc", "Embedding.mlmodelc", "PldaRho.mlmodelc", "plda-parameters.json"]

    static func isSpeakerPipeline(_ folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder.appendingPathComponent("Segmentation.mlmodelc").path)
    }

    public func loadablePath(in installed: URL) -> URL? {
        let ext = installed.pathExtension.lowercased()
        if ext == "mlpackage" || ext == "mlmodelc" { return installed }
        if Self.isSpeakerPipeline(installed) { return validate(installed).ok ? installed : nil }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: installed.path)) ?? []).sorted()
        // A compiled model loads faster; take it when both are there.
        if let compiled = names.first(where: { $0.lowercased().hasSuffix(".mlmodelc") }) {
            return installed.appendingPathComponent(compiled, isDirectory: true)
        }
        if let package = names.first(where: { $0.lowercased().hasSuffix(".mlpackage") }) {
            return installed.appendingPathComponent(package, isDirectory: true)
        }
        return nil
    }

    public func validate(_ installed: URL) -> ModelCheckResult {
        let fm = FileManager.default
        if Self.isSpeakerPipeline(installed) {
            let missing = Self.speakerPipelineFiles.filter { !fm.fileExists(atPath: installed.appendingPathComponent($0).path) }
            if !missing.isEmpty { return .failed(L10n.now("缺少 \(missing.joined(separator: "、"))", "Missing \(missing.joined(separator: ", "))")) }
            let parts = Self.speakerPipelineFiles.filter { $0.hasSuffix(".mlmodelc") }
            let complete = parts.allSatisfy { fm.fileExists(atPath: installed.appendingPathComponent($0).appendingPathComponent("coremldata.bin").path) }
            return complete ? .passed : .failed(L10n.now("编译后的模型不完整", "The compiled model is incomplete"))
        }
        guard let model = loadablePath(in: installed) else { return .failed(L10n.now("没有 Core ML 模型文件", "No Core ML model file")) }
        if model.pathExtension.lowercased() == "mlpackage" {
            return fm.fileExists(atPath: model.appendingPathComponent("Manifest.json").path) ? .passed : .failed(L10n.now("模型包不完整", "The model package is incomplete"))
        }
        let parts = (try? fm.contentsOfDirectory(atPath: model.path)) ?? []
        return parts.contains("coremldata.bin") ? .passed : .failed(L10n.now("编译后的模型不完整", "The compiled model is incomplete"))
    }

    public func smokeTest(_ installed: URL, role: ModelRole, environment: ModelSmokeEnvironment) async -> ModelCheckResult {
        let check = validate(installed)
        if role == .speakers || Self.isSpeakerPipeline(installed) {
            guard check.ok else { return check }
            guard let tool = environment.speakerTool else { return .passed(L10n.now("没有 speaker-diarize，只检查了文件", "speaker-diarize is missing; only the file was checked")) }
            return await SpeakerDiarizerTool(executable: tool, models: installed).check(timeout: min(environment.timeout, 300))
        }
        guard check.ok, let model = loadablePath(in: installed) else { return check }
        return await Task.detached(priority: .utility) { Self.loadAndPredict(model) }.value
    }

    /// Compiles if needed, loads on the CPU, and predicts once with blank inputs of the declared shapes.
    static func loadAndPredict(_ url: URL) -> ModelCheckResult {
        do {
            var compiledURL = url
            var tempCompiled: URL?
            if url.pathExtension.lowercased() == "mlpackage" {
                compiledURL = try MLModel.compileModel(at: url)
                tempCompiled = compiledURL
            }
            defer { if let tempCompiled { try? FileManager.default.removeItem(at: tempCompiled) } }
            let config = MLModelConfiguration()
            config.computeUnits = .cpuOnly
            let model = try MLModel(contentsOf: compiledURL, configuration: config)
            var features: [String: MLFeatureValue] = [:]
            for (name, desc) in model.modelDescription.inputDescriptionsByName {
                guard let value = blankValue(for: desc) else {
                    return .failed(L10n.now("不认识输入「\(name)」的类型", "Unknown type of input “\(name)”"))
                }
                features[name] = value
            }
            _ = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: features))
            return .passed
        } catch {
            return .failed(L10n.now("加载失败：\(error.localizedDescription)", "Could not load: \(error.localizedDescription)"))
        }
    }

    private static func blankValue(for desc: MLFeatureDescription) -> MLFeatureValue? {
        switch desc.type {
        case .image:
            guard let constraint = desc.imageConstraint else { return nil }
            let width = max(1, constraint.pixelsWide), height = max(1, constraint.pixelsHigh)
            let gray = constraint.pixelFormatType == kCVPixelFormatType_OneComponent8
            guard let image = SmokeSamples.blankImage(width: width, height: height, gray: gray) else { return nil }
            return try? MLFeatureValue(cgImage: image, constraint: constraint, options: nil)
        case .multiArray:
            guard let constraint = desc.multiArrayConstraint else { return nil }
            let shape = constraint.shape.map { $0.intValue > 0 ? $0 : NSNumber(value: 64) }
            guard let array = try? MLMultiArray(shape: shape, dataType: constraint.dataType) else { return nil }
            return MLFeatureValue(multiArray: array)
        case .double: return MLFeatureValue(double: 0)
        case .int64: return MLFeatureValue(int64: 0)
        case .string: return MLFeatureValue(string: "")
        default: return nil
        }
    }
}

// MARK: - ONNX (.onnx, run by onnxruntime in the Python environment)

public struct ONNXRuntimeAdapter: ModelRuntimeAdapter {
    public init() {}
    public var runtime: ModelRuntime { .onnx }

    public func accepts(fileNames: [String]) -> Bool {
        fileNames.contains { $0.lowercased().hasSuffix(".onnx") }
    }

    public func loadablePath(in installed: URL) -> URL? {
        if installed.pathExtension.lowercased() == "onnx" { return installed }
        let fm = FileManager.default
        // Exports sit at the top of the repo or one folder down (e.g. onnx/model.onnx).
        var names: [String] = []
        for name in (try? fm.contentsOfDirectory(atPath: installed.path)) ?? [] {
            if name.lowercased().hasSuffix(".onnx") {
                names.append(name)
            } else if let inner = try? fm.contentsOfDirectory(atPath: installed.appendingPathComponent(name).path) {
                names += inner.filter { $0.lowercased().hasSuffix(".onnx") }.map { "\(name)/\($0)" }
            }
        }
        // Several exports in one repo: the quantized one is smaller and is what the app downloads.
        let ranked = names.sorted { lhs, rhs in
            let lq = lhs.lowercased().contains("int8") || lhs.lowercased().contains("quant")
            let rq = rhs.lowercased().contains("int8") || rhs.lowercased().contains("quant")
            if lq != rq { return lq }
            return lhs < rhs
        }
        return ranked.first.map { installed.appendingPathComponent($0) }
    }

    public func validate(_ installed: URL) -> ModelCheckResult {
        guard let file = loadablePath(in: installed) else { return .failed(L10n.now("没有 ONNX 模型文件", "No ONNX model file")) }
        // Files in the Hugging Face cache are links to blobs: measure the blob.
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.resolvingSymlinksInPath().path))?[.size] as? NSNumber)?.intValue ?? 0
        return size > 1024 ? .passed : .failed(L10n.now("模型文件不完整", "The model file is incomplete"))
    }

    public func smokeTest(_ installed: URL, role: ModelRole, environment: ModelSmokeEnvironment) async -> ModelCheckResult {
        let check = validate(installed)
        guard check.ok, let file = loadablePath(in: installed) else { return check }
        return await PythonSmokeRunner.run(role: role, runtime: runtime, path: file, environment: environment)
    }
}

// MARK: - Helpers

enum PythonSmokeRunner {
    static func run(role: ModelRole, runtime: ModelRuntime, path: URL, environment: ModelSmokeEnvironment) async -> ModelCheckResult {
        guard let python = environment.pythonURL, let script = environment.helperScript else {
            return .failed(L10n.now("运行环境还没装好，无法试运行", "The runtime is not installed yet, so the model cannot be tested"))
        }
        let result = await ProcessRunner.run(
            executable: python.path,
            arguments: [script.path, "--role", role.rawValue, "--runtime", runtime.rawValue, "--path", path.path],
            timeout: environment.timeout
        )
        if result.timedOut { return .failed(L10n.now("试运行超时", "The test run timed out")) }
        let line = result.output.split(separator: "\n").last { $0.hasPrefix("{") }.map(String.init) ?? ""
        guard let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .failed(L10n.now("试运行没有结果：\(result.outputTail)", "The test run gave no result: \(result.outputTail)"))
        }
        if obj["ok"] as? Bool == true { return .passed }
        return .failed((obj["error"] as? String) ?? L10n.now("试运行失败", "The test run failed"))
    }
}

struct ProcessResult: Sendable {
    let exitCode: Int32
    let output: String
    let timedOut: Bool
    var outputTail: String { String(output.suffix(300)).trimmingCharacters(in: .whitespacesAndNewlines) }
}

private final class TimeoutFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    func set() { lock.lock(); fired = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return fired }
}

enum ProcessRunner {
    static func run(executable: String, arguments: [String], timeout: TimeInterval) async -> ProcessResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                do {
                    try proc.run()
                } catch {
                    continuation.resume(returning: ProcessResult(exitCode: -1, output: error.localizedDescription, timedOut: false))
                    return
                }
                let flag = TimeoutFlag()
                let timer = DispatchWorkItem {
                    if proc.isRunning {
                        flag.set()
                        proc.terminate()
                    }
                }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                timer.cancel()
                let timedOut = flag.value
                continuation.resume(returning: ProcessResult(
                    exitCode: proc.terminationStatus,
                    output: String(data: data, encoding: .utf8) ?? "",
                    timedOut: timedOut
                ))
            }
        }
    }
}

/// Tiny inputs made on the fly, so no binary samples ship with the app.
public enum SmokeSamples {
    /// One second of a 16 kHz mono tone, as whisper-cli wants it.
    public static func speechWAV() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("localocr-smoke-16k.wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let sampleRate = 16_000
        var samples = [Int16](repeating: 0, count: sampleRate)
        for i in 0..<sampleRate {
            samples[i] = Int16(sin(Double(i) * 2 * .pi * 220 / Double(sampleRate)) * 3000)
        }
        var data = Data()
        func append<T>(_ value: T) { withUnsafeBytes(of: value) { data.append(contentsOf: $0) } }
        let byteCount = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36) + byteCount)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(sampleRate)); append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(byteCount)
        samples.forEach { append($0.littleEndian) }
        try? data.write(to: url)
        return url
    }

    public static func blankImage(width: Int, height: Int, gray: Bool) -> CGImage? {
        let space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB()
        let info = gray ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info) else {
            return nil
        }
        ctx.setFillColor(gray ? CGColor(gray: 1, alpha: 1) : CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}
