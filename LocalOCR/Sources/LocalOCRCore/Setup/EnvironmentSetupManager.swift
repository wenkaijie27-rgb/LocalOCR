import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Observation

public struct SetupDiagnostic: Sendable, Equatable {
    public let summary: String
    public let suggestion: String
    public let canAutoRepair: Bool
    public let suggestChinaMirror: Bool
    public let suggestRecreateVenv: Bool

    public init(
        summary: String,
        suggestion: String,
        canAutoRepair: Bool = true,
        suggestChinaMirror: Bool = false,
        suggestRecreateVenv: Bool = false
    ) {
        self.summary = summary
        self.suggestion = suggestion
        self.canAutoRepair = canAutoRepair
        self.suggestChinaMirror = suggestChinaMirror
        self.suggestRecreateVenv = suggestRecreateVenv
    }
}

public struct EnvironmentHealthReport: Sendable, Equatable {
    public let runtimeSynced: Bool
    public let helpersReady: Bool
    public let pythonReady: Bool
    public let mlxReady: Bool
    public let ffmpegReady: Bool
    public let whisperReady: Bool
    public let whisperModelReady: Bool
    public let screenRecordingGranted: Bool
    public let accessibilityGranted: Bool
    public let hardwareSummary: String

    public static let placeholder = EnvironmentHealthReport(
        runtimeSynced: false,
        helpersReady: false,
        pythonReady: false,
        mlxReady: false,
        ffmpegReady: false,
        whisperReady: false,
        whisperModelReady: false,
        screenRecordingGranted: false,
        accessibilityGranted: false,
        hardwareSummary: ""
    )

    public init(
        runtimeSynced: Bool,
        helpersReady: Bool,
        pythonReady: Bool,
        mlxReady: Bool,
        ffmpegReady: Bool,
        whisperReady: Bool,
        whisperModelReady: Bool,
        screenRecordingGranted: Bool,
        accessibilityGranted: Bool,
        hardwareSummary: String
    ) {
        self.runtimeSynced = runtimeSynced
        self.helpersReady = helpersReady
        self.pythonReady = pythonReady
        self.mlxReady = mlxReady
        self.ffmpegReady = ffmpegReady
        self.whisperReady = whisperReady
        self.whisperModelReady = whisperModelReady
        self.screenRecordingGranted = screenRecordingGranted
        self.accessibilityGranted = accessibilityGranted
        self.hardwareSummary = hardwareSummary
    }
}

@MainActor
@Observable
public final class EnvironmentSetupManager {
    public private(set) var isWorking = false
    public private(set) var activeTaskName: String = ""
    public private(set) var statusMessage: String = ""
    public private(set) var progress: Double? = nil
    public private(set) var lastError: String? = nil
    public private(set) var diagnostic: SetupDiagnostic? = nil
    public private(set) var logLines: [String] = []

    public private(set) var isConfiguringSubtitle = false
    public private(set) var subtitleStatusMessage: String = ""
    public private(set) var subtitleProgress: Double? = nil
    public private(set) var subtitleError: String? = nil

    public private(set) var isSigningApp = false
    public private(set) var signingMessage: String = ""

    private var activeTask: Task<Void, Never>?

    public init() {}

    // MARK: - Runtime Bundle Sync

    @discardableResult
    public func syncBundledRuntimeIfNeeded(ocrBasePath: String) -> Bool {
        let fm = FileManager.default
        let targetBase = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)

        // Never overwrite an active git checkout in developer mode
        if fm.fileExists(atPath: targetBase.appendingPathComponent(".git").path) {
            return true
        }

        guard let bundledRuntime = Bundle.main.resourceURL?.appendingPathComponent("runtime", isDirectory: true),
              fm.fileExists(atPath: bundledRuntime.path) else {
            return fm.fileExists(atPath: targetBase.appendingPathComponent("ocr_server.py").path)
        }

        do {
            try fm.createDirectory(at: targetBase, withIntermediateDirectories: true)
            let binTarget = targetBase.appendingPathComponent("bin", isDirectory: true)
            try fm.createDirectory(at: binTarget, withIntermediateDirectories: true)

            let rootFiles = [
                "ocr_server.py",
                "ocr_mlx.py",
                "doc_parser.py",
                "translator.py",
                "lexicon.py",
                "mlx_memory.py",
                "comic_translator.py",
                "pdf_translator.py",
                "subtitle_worker.py",
                "download_model.py",
                "model_smoke.py",
                "onnx_inpaint.py",
                "crop_reader.py",
                "web_ui.html",
                "requirements.txt",
                "requirements.lock",
            ]
            for name in rootFiles {
                let src = bundledRuntime.appendingPathComponent(name)
                let dst = targetBase.appendingPathComponent(name)
                if fm.fileExists(atPath: src.path) {
                    try copyIfNewerOrMissing(src: src, dst: dst)
                }
            }

            let bundledBin = bundledRuntime.appendingPathComponent("bin", isDirectory: true)
            for tool in ["vision-ocr", "searchable-pdf", "translated-pdf", "speaker-diarize"] {
                let src = bundledBin.appendingPathComponent(tool)
                let dst = binTarget.appendingPathComponent(tool)
                if fm.fileExists(atPath: src.path) {
                    try copyIfNewerOrMissing(src: src, dst: dst)
                    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dst.path)
                }
            }
            return true
        } catch {
            appendLog(L10n.now("[Runtime] 同步内置运行环境失败: \(error.localizedDescription)", "[Runtime] Could not copy the built-in runtime: \(error.localizedDescription)"))
            return false
        }
    }

    private func copyIfNewerOrMissing(src: URL, dst: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) {
            let srcAttrs = try fm.attributesOfItem(atPath: src.path)
            let dstAttrs = try fm.attributesOfItem(atPath: dst.path)
            let srcSize = (srcAttrs[.size] as? NSNumber)?.uint64Value ?? 0
            let dstSize = (dstAttrs[.size] as? NSNumber)?.uint64Value ?? 0
            let srcDate = (srcAttrs[.modificationDate] as? Date) ?? .distantPast
            let dstDate = (dstAttrs[.modificationDate] as? Date) ?? .distantPast
            if srcSize == dstSize && dstDate >= srcDate {
                return
            }
            try fm.removeItem(at: dst)
        }
        try fm.copyItem(at: src, to: dst)
    }

    // MARK: - Diagnostics & Health Probe

    public nonisolated static func diagnoseSetupError(_ rawOutput: String, usedChinaMirror: Bool) -> SetupDiagnostic {
        let lower = rawOutput.lowercased()
        if lower.contains("x86_64") || lower.contains("not supported on this architecture") {
            return SetupDiagnostic(
                summary: L10n.now("当前检测到非原生 Apple Silicon 运行环境", "Picktype is not running natively on Apple Silicon"),
                suggestion: L10n.now("MLX 本地 AI 引擎需要 Apple Silicon（M 系列芯片）原生运行。若在 Rosetta 下打开，请在访达「显示简介」中取消勾选“使用 Rosetta 打开”；仍可使用内置 Apple Vision 与在线翻译。", "MLX needs to run natively on Apple Silicon. If the app was opened with Rosetta, turn off “Open using Rosetta” in Finder › Get Info. Apple Vision and online translation still work."),
                canAutoRepair: false
            )
        }
        if lower.contains("timed out")
            || lower.contains("connection")
            || lower.contains("could not resolve")
            || lower.contains("network is unreachable")
            || lower.contains("ssl")
            || lower.contains("443")
            || lower.contains("failed to fetch")
        {
            return SetupDiagnostic(
                summary: usedChinaMirror ? L10n.now("镜像源连接中断或超时", "The mirror was interrupted or timed out") : L10n.now("官方 PyPI / GitHub 下载网络超时", "Downloading from PyPI / GitHub timed out"),
                suggestion: usedChinaMirror
                    ? L10n.now("已启用国内镜像仍遇到网络波动，点击「修复并重试」将自动清理残缺缓存并切换重试。", "The network failed even with the China mirror. Click Repair & Retry to clear the partial cache and try again.")
                    : L10n.now("点击「修复并重试」将自动切换到清华大学 PyPI 国内镜像并继续安装。", "Click Repair & Retry to continue with the Tsinghua PyPI mirror."),
                canAutoRepair: true,
                suggestChinaMirror: true,
                suggestRecreateVenv: false
            )
        }
        if lower.contains("no space left") {
            return SetupDiagnostic(
                summary: L10n.now("磁盘可用空间不足", "Not enough free disk space"),
                suggestion: L10n.now("Python 依赖包需约 1.5 GB 空间，请清理磁盘后点击重试。", "The Python packages need about 1.5 GB. Free some space, then retry."),
                canAutoRepair: false
            )
        }
        if lower.contains("permission denied") || lower.contains("operation not permitted") {
            return SetupDiagnostic(
                summary: L10n.now("目标运行目录无写入权限", "The runtime folder is not writable"),
                suggestion: L10n.now("请确保应用运行目录可写，或将其放在默认的 Application Support 目录后点击「修复并重试」。", "Make the folder writable, or use the default one in Application Support, then click Repair & Retry."),
                canAutoRepair: true,
                suggestChinaMirror: usedChinaMirror,
                suggestRecreateVenv: true
            )
        }
        return SetupDiagnostic(
            summary: L10n.now("Python 虚拟环境或依赖安装异常", "Installing the Python environment or its packages failed"),
            suggestion: L10n.now("可能是历史残留环境或中断导致的缓存损坏，点击「修复并重试」将重建干净的 Python 3.12 虚拟环境并重装依赖。", "An old or interrupted install may be in the way. Click Repair & Retry to rebuild the Python 3.12 environment."),
            canAutoRepair: true,
            suggestChinaMirror: usedChinaMirror,
            suggestRecreateVenv: true
        )
    }

    public nonisolated static func probeHealth(ocrBasePath: String, transcribeBasePath: String) -> EnvironmentHealthReport {
        let fm = FileManager.default
        let ocrURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
        let transURL = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)

        let runtimeSynced = fm.fileExists(atPath: ocrURL.appendingPathComponent("ocr_server.py").path)
            && fm.fileExists(atPath: ocrURL.appendingPathComponent("requirements.txt").path)
        let binURL = ocrURL.appendingPathComponent("bin", isDirectory: true)
        let helpersReady = ["vision-ocr", "searchable-pdf", "translated-pdf"].allSatisfy {
            fm.isExecutableFile(atPath: binURL.appendingPathComponent($0).path)
        }

        let pyURL = ocrURL.appendingPathComponent(".venv/bin/python")
        let pythonReady = fm.isExecutableFile(atPath: pyURL.path)
        var mlxReady = false
        if pythonReady {
            let checkProc = Process()
            checkProc.executableURL = pyURL
            checkProc.arguments = ["-c", "import mlx, mlx_lm, mlx_vlm, onnxruntime, fastapi"]
            checkProc.standardOutput = FileHandle.nullDevice
            checkProc.standardError = FileHandle.nullDevice
            if (try? checkProc.run()) != nil {
                checkProc.waitUntilExit()
                mlxReady = (checkProc.terminationStatus == 0)
            }
        }

        let ffmpegReady = LocalModelScanner.findExecutable("ffmpeg") != nil
        let whisperReady = LocalModelScanner.findWhisperCLI(transcribeBasePath: transURL.path) != nil
        let whisperModelReady = LocalModelScanner.scanSpeechModels(transcribeBasePath: transURL.path).contains { $0.role == .transcribe }

        let screenOK = isScreenRecordingGranted()
        let axOK = isAccessibilityGranted()

        return EnvironmentHealthReport(
            runtimeSynced: runtimeSynced,
            helpersReady: helpersReady,
            pythonReady: pythonReady,
            mlxReady: mlxReady,
            ffmpegReady: ffmpegReady,
            whisperReady: whisperReady,
            whisperModelReady: whisperModelReady,
            screenRecordingGranted: screenOK,
            accessibilityGranted: axOK,
            hardwareSummary: readHardwareSummary()
        )
    }

    public nonisolated static func readHardwareSummary() -> String {
        let profile = HardwareProfile.detect()
        let osVer = ProcessInfo.processInfo.operatingSystemVersion
        let osStr = "macOS \(osVer.majorVersion).\(osVer.minorVersion)"
        return "\(profile.summaryBadge(lang: L10n.currentLanguage)) · \(osStr)"
    }

    // MARK: - Automatic Zero-CLI Python + MLX Setup & Self-Healing

    public func setupPythonEnvironment(
        ocrBasePath: String,
        useChinaMirror: Bool,
        forceRecreate: Bool = false,
        onFinished: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard !isWorking else { return }
        isWorking = true
        activeTaskName = "python_env"
        lastError = nil
        diagnostic = nil
        logLines.removeAll()
        progress = 0.05
        statusMessage = L10n.now("正在同步内置脚本与原生组件…", "Copying the built-in scripts and tools…")

        activeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isWorking = false
                self.activeTaskName = ""
            }

            let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
            let synced = self.syncBundledRuntimeIfNeeded(ocrBasePath: ocrBasePath)
            guard synced else {
                let err = L10n.now("未能同步运行脚本到 \(baseURL.path)", "Could not copy the scripts to \(baseURL.path)")
                self.lastError = err
                self.statusMessage = err
                self.diagnostic = Self.diagnoseSetupError("permission denied", usedChinaMirror: useChinaMirror)
                onFinished?(false)
                return
            }

            self.appendLog(L10n.now("✓ 已同步运行脚本与 Swift 原生辅助组件到 \(baseURL.path)", "✓ Scripts and tools copied to \(baseURL.path)"))
            self.progress = 0.15

            do {
                // Step 1: Locate or fetch standalone uv (no Homebrew / sudo needed)
                self.statusMessage = L10n.now("正在准备轻量包管理器 uv（免 Homebrew）…", "Preparing the package manager uv (no Homebrew needed)…")
                let uvURL = try await self.ensureUVBinary(baseURL: baseURL, useChinaMirror: useChinaMirror)
                self.appendLog(L10n.now("✓ uv 就绪: \(uvURL.path)", "✓ uv ready: \(uvURL.path)"))
                self.progress = 0.30

                // Step 2: Create or repair Python 3.12 virtual environment
                let venvURL = baseURL.appendingPathComponent(".venv", isDirectory: true)
                let pyURL = venvURL.appendingPathComponent("bin/python")
                if forceRecreate && FileManager.default.fileExists(atPath: venvURL.path) {
                    self.appendLog(L10n.now("⟳ 清理旧虚拟环境并重新创建…", "⟳ Rebuilding the old environment…"))
                    try? FileManager.default.removeItem(at: venvURL)
                }

                if !FileManager.default.isExecutableFile(atPath: pyURL.path) {
                    self.statusMessage = L10n.now("正在初始化独立 Python 3.12 环境…", "Creating a separate Python 3.12 environment…")
                    let venvRes = try await self.runStreamingCommand(
                        executable: uvURL.path,
                        arguments: ["venv", "--python", "3.12", "--clear", venvURL.path],
                        workingDirectory: baseURL
                    )
                    if venvRes.exitCode != 0 {
                        throw NSError(domain: "LocalOCRSetup", code: Int(venvRes.exitCode), userInfo: [
                            NSLocalizedDescriptionKey: venvRes.outputTail,
                        ])
                    }
                }
                self.appendLog(L10n.now("✓ Python 3.12 虚拟环境就绪", "✓ Python 3.12 environment ready"))
                self.progress = 0.45

                // Step 3: Install requirements.txt with automatic mirror/self-heal fallback
                let reqURL = baseURL.appendingPathComponent("requirements.txt")
                self.statusMessage = useChinaMirror
                    ? L10n.now("正在通过国内镜像安装识别和翻译需要的组件（首次约 1–2 分钟）…", "Installing the recognition and translation packages from the China mirror (1–2 minutes the first time)…")
                    : L10n.now("正在安装识别和翻译需要的组件（首次约 1–2 分钟）…", "Installing the recognition and translation packages (1–2 minutes the first time)…")

                // Pin to the known-good versions when the bundled constraints file is present.
                let lockURL = baseURL.appendingPathComponent("requirements.lock")
                let constraintArgs = FileManager.default.fileExists(atPath: lockURL.path) ? ["-c", lockURL.path] : []
                var installArgs = ["pip", "install", "--python", pyURL.path, "-r", reqURL.path] + constraintArgs
                if useChinaMirror {
                    installArgs.append(contentsOf: ["--index-url", "https://pypi.tuna.tsinghua.edu.cn/simple"])
                }
                var installRes = try await self.runStreamingCommand(
                    executable: uvURL.path,
                    arguments: installArgs,
                    workingDirectory: baseURL
                )

                // Automatic self-heal on first failure: toggle Tsinghua mirror & clear uv cache once
                if installRes.exitCode != 0 && !useChinaMirror {
                    self.appendLog(L10n.now("⚠ 默认源安装受阻，自动切换清华大学镜像重试…", "⚠ The default source failed; retrying with the Tsinghua mirror…"))
                    self.statusMessage = L10n.now("检测到网络波动，正在自动切换国内镜像并重试…", "Network trouble; switching to the China mirror and retrying…")
                    _ = try? await self.runStreamingCommand(executable: uvURL.path, arguments: ["cache", "clean"], workingDirectory: baseURL)
                    let mirrorArgs = ["pip", "install", "--python", pyURL.path, "-r", reqURL.path] + constraintArgs + ["--index-url", "https://pypi.tuna.tsinghua.edu.cn/simple"]
                    installRes = try await self.runStreamingCommand(
                        executable: uvURL.path,
                        arguments: mirrorArgs,
                        workingDirectory: baseURL
                    )
                }

                if installRes.exitCode != 0 {
                    throw NSError(domain: "LocalOCRSetup", code: Int(installRes.exitCode), userInfo: [
                        NSLocalizedDescriptionKey: installRes.outputTail,
                    ])
                }

                self.progress = 0.88
                self.statusMessage = L10n.now("正在检查组件是否装好…", "Checking the installation…")
                let verifyRes = try await self.runStreamingCommand(
                    executable: pyURL.path,
                    arguments: ["-c", "import mlx, mlx_lm, mlx_vlm, onnxruntime, fastapi; print('ENV_OK')"],
                    workingDirectory: baseURL
                )
                if verifyRes.exitCode != 0 || !verifyRes.outputTail.contains("ENV_OK") {
                    throw NSError(domain: "LocalOCRSetup", code: 2, userInfo: [
                        NSLocalizedDescriptionKey: verifyRes.outputTail.isEmpty ? L10n.now("关键推理库导入校验失败", "The model libraries could not be loaded") : verifyRes.outputTail,
                    ])
                }

                self.progress = 1.0
                self.statusMessage = L10n.now("AI 运行环境配置完成 ✓", "The runtime is ready ✓")
                self.appendLog(L10n.now("✓ 全部核心依赖自检通过，Apple Silicon 硬件加速已就绪", "✓ All packages checked; Apple Silicon acceleration is ready"))
                onFinished?(true)
            } catch is CancellationError {
                self.statusMessage = L10n.now("已取消环境配置", "Setup cancelled")
                onFinished?(false)
            } catch {
                let raw = error.localizedDescription
                let diag = Self.diagnoseSetupError(raw, usedChinaMirror: useChinaMirror)
                self.diagnostic = diag
                self.lastError = diag.summary
                self.statusMessage = L10n.now("配置遇到问题：\(diag.summary)", "Setup problem: \(diag.summary)")
                self.appendLog(L10n.now("✗ 错误详情：\(raw)", "✗ Details: \(raw)"))
                onFinished?(false)
            }
        }
    }

    public func repairAndRetryPythonEnvironment(
        ocrBasePath: String,
        currentUseChinaMirror: Bool,
        onFinished: (@MainActor (Bool) -> Void)? = nil
    ) {
        let diag = diagnostic
        let nextMirror = currentUseChinaMirror || (diag?.suggestChinaMirror == true)
        let recreate = diag?.suggestRecreateVenv ?? true
        setupPythonEnvironment(
            ocrBasePath: ocrBasePath,
            useChinaMirror: nextMirror,
            forceRecreate: recreate,
            onFinished: onFinished
        )
    }

    public func cancel() {
        activeTask?.cancel()
        activeTask = nil
    }

    private func ensureUVBinary(baseURL: URL, useChinaMirror: Bool) async throws -> URL {
        let fm = FileManager.default
        let toolsDir = baseURL.appendingPathComponent("tools", isDirectory: true)
        try fm.createDirectory(at: toolsDir, withIntermediateDirectories: true)
        let localUV = toolsDir.appendingPathComponent("uv")
        if fm.isExecutableFile(atPath: localUV.path) {
            return localUV
        }
        if let systemUV = LocalModelScanner.findExecutable("uv") {
            return URL(fileURLWithPath: systemUV)
        }

        let tmpDir = fm.temporaryDirectory.appendingPathComponent("localocr_uv_\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        #if arch(arm64)
        let asset = "uv-aarch64-apple-darwin.tar.gz"
        #else
        let asset = "uv-x86_64-apple-darwin.tar.gz"
        #endif

        let urls = useChinaMirror
            ? [
                "https://ghfast.top/https://github.com/astral-sh/uv/releases/latest/download/\(asset)",
                "https://github.com/astral-sh/uv/releases/latest/download/\(asset)",
            ]
            : [
                "https://github.com/astral-sh/uv/releases/latest/download/\(asset)",
            ]

        let tarPath = tmpDir.appendingPathComponent(asset)
        var downloaded = false
        for urlStr in urls {
            guard let url = URL(string: urlStr) else { continue }
            appendLog(L10n.now("↓ 下载 uv: \(urlStr)", "↓ Downloading uv: \(urlStr)"))
            do {
                try await downloadFile(from: url, to: tarPath, onProgress: { [weak self] pct in
                    self?.progress = 0.15 + pct * 0.13
                })
                downloaded = true
                break
            } catch {
                appendLog(L10n.now("⚠ 下载源失败 (\(url.host ?? ""))：\(error.localizedDescription)", "⚠ Download failed (\(url.host ?? "")): \(error.localizedDescription)"))
            }
        }

        guard downloaded else {
            throw NSError(domain: "LocalOCRSetup", code: -10, userInfo: [
                NSLocalizedDescriptionKey: "Failed to fetch standalone uv binary (network timed out)",
            ])
        }

        let extractRes = try await runStreamingCommand(
            executable: "/usr/bin/tar",
            arguments: ["-xzf", tarPath.path, "-C", tmpDir.path],
            workingDirectory: tmpDir
        )
        guard extractRes.exitCode == 0 else {
            throw NSError(domain: "LocalOCRSetup", code: -11, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("解压 uv 失败: \(extractRes.outputTail)", "Could not unpack uv: \(extractRes.outputTail)"),
            ])
        }

        guard let foundUV = findFile(named: "uv", inside: tmpDir) else {
            throw NSError(domain: "LocalOCRSetup", code: -12, userInfo: [
                NSLocalizedDescriptionKey: L10n.now("未在压缩包内找到 uv 可执行文件", "uv was not found in the archive"),
            ])
        }

        if fm.fileExists(atPath: localUV.path) {
            try fm.removeItem(at: localUV)
        }
        try fm.copyItem(at: foundUV, to: localUV)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: localUV.path)
        return localUV
    }

    private func findFile(named name: String, inside root: URL) -> URL? {
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in enumerator {
            if url.lastPathComponent == name {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue {
                    return url
                }
            }
        }
        return nil
    }

    // MARK: - Optional Subtitle Engine & Model Setup (Step 5)

    public func setupSubtitleEngineAndModel(
        transcribeBasePath: String,
        useMirror: Bool,
        ocrBasePath: String? = nil,
        whisperItem: ModelEntry? = nil,
        onFinished: (@MainActor (Bool) -> Void)? = nil
    ) {
        guard !isConfiguringSubtitle else { return }
        // whisper-cli and a whisper.cpp model always come first: they are what a job falls back to. The default
        // MLX model is added when nothing else was asked for (first setup), or when it is the model asked for.
        let selectedItem = (whisperItem?.runtime == .whisperCpp ? whisperItem : nil) ?? ModelCatalog.whisperItems.first!
        let speechItem: ModelEntry? = whisperItem.map { $0.runtime == .mlx ? $0 : nil }
            ?? ModelCatalog.entry(id: AppSettings.defaultTranscribeModel)
        isConfiguringSubtitle = true
        subtitleError = nil
        subtitleProgress = 0.05
        subtitleStatusMessage = L10n.now("正在检测 ffmpeg 与 whisper-cli…", "Looking for ffmpeg and whisper-cli…")

        Task { [weak self] in
            guard let self else { return }
            defer { self.isConfiguringSubtitle = false }

            let fm = FileManager.default
            let transBase = URL(fileURLWithPath: (transcribeBasePath as NSString).expandingTildeInPath, isDirectory: true)
            let modelsDir = transBase.appendingPathComponent("models", isDirectory: true)
            try? fm.createDirectory(at: modelsDir, withIntermediateDirectories: true)

            do {
                let needFFmpeg = LocalModelScanner.findExecutable("ffmpeg") == nil
                let needWhisper = LocalModelScanner.findWhisperCLI(transcribeBasePath: transBase.path) == nil

                if needFFmpeg || needWhisper {
                    if let brew = LocalModelScanner.findExecutable("brew") {
                        var pkgs: [String] = []
                        if needWhisper { pkgs.append("whisper-cpp") }
                        if needFFmpeg { pkgs.append("ffmpeg") }
                        self.subtitleStatusMessage = L10n.now("正在通过 Homebrew 安装 \(pkgs.joined(separator: " & "))…", "Installing \(pkgs.joined(separator: " & ")) with Homebrew…")
                        self.subtitleProgress = 0.15
                        let res = try await self.runStreamingCommand(
                            executable: brew,
                            arguments: ["install"] + pkgs,
                            workingDirectory: transBase
                        )
                        if res.exitCode != 0 {
                            throw NSError(domain: "LocalOCRSubtitleSetup", code: Int(res.exitCode), userInfo: [
                                NSLocalizedDescriptionKey: L10n.now("安装字幕命令行组件失败：\(res.outputTail)", "Installing the subtitle tools failed: \(res.outputTail)"),
                            ])
                        }
                    } else {
                        // Homebrew refuses to run as root ("Don't run this as root!"), so it must not be
                        // installed through `do shell script … with administrator privileges`. Its installer
                        // also needs an interactive sudo prompt on macOS. Hand it to Terminal as the current
                        // user, where the official installer can ask for the password itself.
                        self.subtitleStatusMessage = L10n.now("未检测到 Homebrew，正在打开「终端」运行官方安装程序…", "Homebrew not found; opening Terminal to run its installer…")
                        let opened = Self.openHomebrewInstallerInTerminal()
                        throw NSError(domain: "LocalOCRSubtitleSetup", code: -20, userInfo: [
                            NSLocalizedDescriptionKey: opened
                                ? L10n.now("已在「终端」中打开 Homebrew 安装程序：请按提示输入开机密码，等待 whisper-cpp 与 ffmpeg 安装完成后，回到这里重新点击配置。", "The Homebrew installer is open in Terminal: enter your Mac password there, wait until whisper-cpp and ffmpeg are installed, then come back and click the setup button again.")
                                : L10n.now("未检测到 Homebrew，且无法自动打开「终端」。请访问 https://brew.sh 安装 Homebrew 后执行 `brew install whisper-cpp ffmpeg`，再回到这里重新配置。", "Homebrew was not found and Terminal could not be opened. Install Homebrew from https://brew.sh, run `brew install whisper-cpp ffmpeg`, then set up again here."),
                        ])
                    }
                }

                self.subtitleProgress = 0.40
                let binURL = modelsDir.appendingPathComponent(selectedItem.id)
                if !fm.fileExists(atPath: binURL.path) {
                    // Same path as every model install: staging folder, test run, then moved into place.
                    self.subtitleStatusMessage = L10n.now("正在下载 \(selectedItem.displayName) (\(selectedItem.sizeDescription))…", "Downloading \(selectedItem.displayName) (\(selectedItem.sizeDescription))…")
                    let paths = ModelInstallPaths(ocrBasePath: ocrBasePath ?? "~/OCR", transcribeBasePath: transBase.path)
                    let environment = ModelSmokeEnvironment(whisperCLI: LocalModelScanner.findWhisperCLI(transcribeBasePath: transBase.path))
                    let outcome = await ModelInstallPipeline.run(
                        selectedItem,
                        paths: paths,
                        fetcher: HuggingFaceModelFetcher(),
                        useMirror: useMirror,
                        smokeTest: { staged in
                            await WhisperCppRuntimeAdapter().smokeTest(staged, role: selectedItem.role, environment: environment)
                        },
                        progress: { [weak self] frac, _ in
                            Task { @MainActor in self?.subtitleProgress = 0.40 + frac * (speechItem == nil ? 0.58 : 0.30) }
                        }
                    )
                    guard outcome.isSuccess else {
                        throw NSError(domain: "LocalOCRSubtitleSetup", code: -30, userInfo: [
                            NSLocalizedDescriptionKey: outcome.localizedMessage(name: selectedItem.displayName, L10n.currentLanguage),
                        ])
                    }
                }

                var speechNote = ""
                if let speechItem, let ocrBasePath {
                    speechNote = await self.installSpeechModel(
                        speechItem, ocrBasePath: ocrBasePath, transcribeBase: transBase, useMirror: useMirror)
                }

                self.subtitleProgress = 1.0
                self.subtitleStatusMessage = speechNote.isEmpty ? L10n.now("视频字幕引擎与模型配置完成 ✓", "The subtitle tools and model are ready ✓") : speechNote
                onFinished?(true)
            } catch {
                self.subtitleError = error.localizedDescription
                self.subtitleStatusMessage = L10n.now("字幕配置失败：\(error.localizedDescription)", "Subtitle setup failed: \(error.localizedDescription)")
                onFinished?(false)
            }
        }
    }

    /// Installs an MLX speech model after the whisper.cpp one. Needs the Python environment; when it is missing or the
    /// install fails, setup still succeeds and jobs use the whisper.cpp model. Returns a line for the status, or "".
    private func installSpeechModel(_ item: ModelEntry, ocrBasePath: String, transcribeBase: URL, useMirror: Bool) async -> String {
        let fm = FileManager.default
        let paths = ModelInstallPaths(ocrBasePath: ocrBasePath, transcribeBasePath: transcribeBase.path)
        let dest = paths.speechModelsDir.appendingPathComponent(SpeechModelKind.folderName(for: item.id), isDirectory: true)
        if SpeechModelKind.isMLXFolder(dest) { return "" }
        let base = paths.ocrBase
        let python = base.appendingPathComponent(".venv/bin/python")
        let script = base.appendingPathComponent("model_smoke.py")
        guard fm.isExecutableFile(atPath: python.path), fm.fileExists(atPath: script.path) else {
            return L10n.now("字幕组件已装好，先用 Whisper 转写；装好 Python 环境后可在模型页下载 \(item.displayName)", "The subtitle tools are ready and use Whisper for now; once Python is set up, download \(item.displayName) on the Models page")
        }
        subtitleStatusMessage = L10n.now("正在下载 \(item.displayName) (\(item.sizeDescription))…", "Downloading \(item.displayName) (\(item.sizeDescription))…")
        let environment = ModelSmokeEnvironment(pythonURL: python, helperScript: script)
        let start = subtitleProgress ?? 0.98
        let outcome = await ModelInstallPipeline.run(
            item,
            paths: paths,
            fetcher: HuggingFaceModelFetcher(),
            useMirror: useMirror,
            smokeTest: { staged in
                await MLXRuntimeAdapter().smokeTest(staged, role: item.role, environment: environment)
            },
            progress: { [weak self] frac, _ in
                Task { @MainActor in self?.subtitleProgress = start + frac * (0.995 - start) }
            }
        )
        if outcome.isSuccess { return "" }
        return L10n.now("字幕组件已装好，先用 Whisper 转写；", "The subtitle tools are ready and use Whisper for now; ") + outcome.localizedMessage(name: item.displayName, L10n.currentLanguage)
    }

    // MARK: - Permissions & Persistent Local Signing (Step 6)

    public nonisolated static func isScreenRecordingGranted() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    public nonisolated static func requestScreenRecordingAccess() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public nonisolated static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    public nonisolated static func isAccessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    public nonisolated static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    public func applyPersistentLocalSignature(onFinished: (@MainActor (Bool) -> Void)? = nil) {
        guard !isSigningApp else { return }
        isSigningApp = true
        signingMessage = L10n.now("正在本机钥匙串生成持久化签名并写入应用…", "Creating a local certificate in your Keychain and signing the app…")

        Task { [weak self] in
            guard let self else { return }
            defer { self.isSigningApp = false }

            let bundlePath = Bundle.main.bundlePath
            guard bundlePath.hasSuffix(".app") else {
                self.signingMessage = L10n.now("当前以 SwiftPM 开发模式运行，通过 build.sh 打包即自动带持久化签名。", "This is a development build; build.sh signs the packaged app.")
                onFinished?(false)
                return
            }

            if bundlePath.contains("/AppTranslocation/") || bundlePath.hasPrefix("/Volumes/") {
                self.signingMessage = L10n.now("请先将应用拖入「应用程序 (/Applications)」文件夹后再执行持久化签名（当前运行在只读磁盘映像或临时隔离路径中）。", "Move the app to Applications first; it is running from a disk image or a temporary location.")
                onFinished?(false)
                return
            }

            let fm = FileManager.default
            let keychainPath = fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Keychains/login.keychain-db")
                .path
            let tmpWork = URL(fileURLWithPath: NSTemporaryDirectory())

            do {
                // Phase 1: Always create/locate signing identity as the current user in login.keychain-db
                let ensureScript = Self.makeEnsureSigningIdentityScript(keychainPath: keychainPath)
                let ensureRes = try await self.runStreamingCommand(
                    executable: "/bin/bash",
                    arguments: ["-c", ensureScript],
                    workingDirectory: tmpWork
                )
                guard ensureRes.exitCode == 0,
                      let identityHash = Self.extractIdentityHash(from: ensureRes.outputTail) else {
                    let detail = ensureRes.outputTail.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.signingMessage = L10n.now("签名失败（证书准备）：\(detail.isEmpty ? "exit \(ensureRes.exitCode)" : detail)", "Signing failed (certificate): \(detail.isEmpty ? "exit \(ensureRes.exitCode)" : detail)")
                    onFinished?(false)
                    return
                }

                // Phase 2: Re-sign bundle using explicit identity hash & keychain (escalate only if /Applications requires admin)
                let signScript = Self.makeSignAppBundleScript(
                    appBundlePath: bundlePath,
                    identityHash: identityHash,
                    keychainPath: keychainPath
                )
                let macOSDir = (bundlePath as NSString).appendingPathComponent("Contents/MacOS")
                let isWritable = fm.isWritableFile(atPath: bundlePath) && fm.isWritableFile(atPath: macOSDir)

                let ok: Bool
                if isWritable {
                    let signRes = try await self.runStreamingCommand(
                        executable: "/bin/bash",
                        arguments: ["-c", signScript],
                        workingDirectory: tmpWork
                    )
                    ok = (signRes.exitCode == 0)
                    if !ok {
                        let detail = signRes.outputTail.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.signingMessage = L10n.now("签名失败：\(detail.isEmpty ? "exit \(signRes.exitCode)" : detail)", "Signing failed: \(detail.isEmpty ? "exit \(signRes.exitCode)" : detail)")
                    }
                } else {
                    let adminRes = try await self.runAdminShellScript(signScript)
                    ok = adminRes.ok
                    if !ok {
                        let detail = adminRes.output.trimmingCharacters(in: .whitespacesAndNewlines)
                        self.signingMessage = detail.isEmpty
                            ? L10n.now("未获取管理员授权或签名未完成。", "No administrator approval, or signing did not finish.")
                            : L10n.now("签名失败：\(detail)", "Signing failed: \(detail)")
                    }
                }
                if ok {
                    self.signingMessage = L10n.now("持久化代码签名已就绪 ✓（以后覆盖升级同一证书将保留系统权限）", "The app is signed ✓ (updates with the same certificate keep its permissions)")
                }
                onFinished?(ok)
            } catch {
                self.signingMessage = L10n.now("签名出错：\(error.localizedDescription)", "Signing error: \(error.localizedDescription)")
                onFinished?(false)
            }
        }
    }

    public nonisolated static func extractIdentityHash(from output: String) -> String? {
        for line in output.components(separatedBy: .newlines).reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("IDENTITY_HASH=") {
                let candidate = String(trimmed.dropFirst("IDENTITY_HASH=".count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if candidate.count == 40, candidate.allSatisfy({ $0.isHexDigit }) {
                    return candidate.uppercased()
                }
            }
        }
        return nil
    }

    public nonisolated static func makeEnsureSigningIdentityScript(keychainPath: String) -> String {
        let escapedKeychain = keychainPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        return """
        set -euo pipefail
        KEYCHAIN='\(escapedKeychain)'
        SIGN_CN="LocalOCR Local Dev"
        OPENSSL_BIN="/usr/bin/openssl"
        if [ ! -x "$OPENSSL_BIN" ]; then
          OPENSSL_BIN="$(command -v openssl || true)"
        fi

        find_hash() {
          local h=""
          h="$(security find-identity -p codesigning "$KEYCHAIN" 2>/dev/null | awk -v cn="$SIGN_CN" '$0 ~ cn { print $2; exit }' || true)"
          if [ -z "$h" ]; then
            h="$(security find-identity -p codesigning 2>/dev/null | awk -v cn="$SIGN_CN" '$0 ~ cn { print $2; exit }' || true)"
          fi
          if [ -z "$h" ]; then
            h="$(security find-certificate -c "$SIGN_CN" -Z "$KEYCHAIN" 2>/dev/null | awk '/SHA-1 hash:/ { print $3; exit }' || true)"
          fi
          printf '%s' "$h"
        }

        HASH="$(find_hash)"
        if [ -z "$HASH" ]; then
          if [ -z "$OPENSSL_BIN" ] || [ ! -x "$OPENSSL_BIN" ]; then
            echo "未找到系统 OpenSSL 工具 (/usr/bin/openssl)" >&2
            exit 1
          fi
          TMP_D="$(mktemp -d)"
          trap 'rm -rf "$TMP_D"' EXIT
          cat > "$TMP_D/ext.cnf" <<'EOF'
        [ req ]
        default_bits = 2048
        distinguished_name = dn
        x509_extensions = codesign_ext
        prompt = no
        [ dn ]
        CN = LocalOCR Local Dev
        O = LocalOCR
        [ codesign_ext ]
        keyUsage = digitalSignature
        extendedKeyUsage = codeSigning
        basicConstraints = CA:false
        subjectKeyIdentifier = hash
        EOF
          "$OPENSSL_BIN" req -x509 -newkey rsa:2048 -nodes \
            -keyout "$TMP_D/key.pem" -out "$TMP_D/cert.pem" \
            -days 3650 -config "$TMP_D/ext.cnf"
          if ! "$OPENSSL_BIN" pkcs12 -export \
            -out "$TMP_D/dev.p12" -inkey "$TMP_D/key.pem" \
            -in "$TMP_D/cert.pem" -passout pass:localocr 2>/dev/null; then
            "$OPENSSL_BIN" pkcs12 -export -legacy \
              -out "$TMP_D/dev.p12" -inkey "$TMP_D/key.pem" \
              -in "$TMP_D/cert.pem" -passout pass:localocr
          fi
          security import "$TMP_D/dev.p12" \
            -k "$KEYCHAIN" -P localocr -T /usr/bin/codesign -A
          security add-trusted-cert -d -r trustRoot -p codeSign \
            -k "$KEYCHAIN" "$TMP_D/cert.pem" >/dev/null 2>&1 || true
          HASH="$(find_hash)"
        fi

        if [ -z "$HASH" ]; then
          echo "未能在钥匙串中找到可用的 LocalOCR Local Dev 签名证书" >&2
          exit 1
        fi
        printf 'IDENTITY_HASH=%s\\n' "$HASH"
        """
    }

    public nonisolated static func makeSignAppBundleScript(
        appBundlePath: String,
        identityHash: String,
        keychainPath: String
    ) -> String {
        let escapedApp = appBundlePath.replacingOccurrences(of: "'", with: "'\"'\"'")
        let escapedHash = identityHash.replacingOccurrences(of: "'", with: "'\"'\"'")
        let escapedKeychain = keychainPath.replacingOccurrences(of: "'", with: "'\"'\"'")
        return """
        set -euo pipefail
        APP='\(escapedApp)'
        HASH='\(escapedHash)'
        KEYCHAIN='\(escapedKeychain)'
        xattr -cr "$APP" 2>/dev/null || true
        if [ -d "$APP/Contents/Resources/runtime/bin" ]; then
          for tool in "$APP/Contents/Resources/runtime/bin/"*; do
            [ -f "$tool" ] && codesign --force --sign "$HASH" --keychain "$KEYCHAIN" "$tool"
          done
        fi
        for bin in "$APP/Contents/MacOS/"*; do
          [ -f "$bin" ] && codesign --force --sign "$HASH" --keychain "$KEYCHAIN" "$bin"
        done
        codesign --force --sign "$HASH" --keychain "$KEYCHAIN" "$APP"
        codesign --verify --deep --strict "$APP"
        """
    }

    // MARK: - Subprocess & Download Primitives

    private func appendLog(_ line: String) {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        logLines.append(trimmed)
        if logLines.count > 120 {
            logLines.removeFirst(logLines.count - 120)
        }
    }

    /// Writes a `.command` script that installs Homebrew (as the current user, with the
    /// installer's own interactive sudo prompt) plus whisper-cpp & ffmpeg, then opens it in Terminal.
    nonisolated static func makeHomebrewInstallCommandScript() -> String {
        """
        #!/bin/bash
        set -e
        echo "Picktype：正在安装 Homebrew（请按提示输入开机密码）…"
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
        if [ -x /opt/homebrew/bin/brew ]; then
          eval "$(/opt/homebrew/bin/brew shellenv)"
        elif [ -x /usr/local/bin/brew ]; then
          eval "$(/usr/local/bin/brew shellenv)"
        fi
        echo "Picktype：正在安装 whisper-cpp 与 ffmpeg…"
        brew install whisper-cpp ffmpeg
        echo ""
        echo "✓ 完成。现在可以回到 Picktype 重新点击「配置字幕引擎」，然后关闭此窗口。"
        """
    }

    @discardableResult
    static func openHomebrewInstallerInTerminal() -> Bool {
        let fm = FileManager.default
        let scriptURL = fm.temporaryDirectory.appendingPathComponent("LocalOCR-Install-Homebrew-\(UUID().uuidString.prefix(8)).command")
        do {
            try makeHomebrewInstallCommandScript().write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
        } catch {
            return false
        }
        let terminalURL = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        if fm.fileExists(atPath: terminalURL.path) {
            NSWorkspace.shared.open([scriptURL], withApplicationAt: terminalURL, configuration: NSWorkspace.OpenConfiguration())
            return true
        }
        return NSWorkspace.shared.open(scriptURL)
    }

    private func runAdminShellScript(_ script: String) async throws -> (ok: Bool, output: String) {
        let escaped = script
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges"
        let res = try await runStreamingCommand(
            executable: "/usr/bin/osascript",
            arguments: ["-e", appleScript],
            workingDirectory: URL(fileURLWithPath: NSTemporaryDirectory())
        )
        return (res.exitCode == 0, res.outputTail)
    }

    private func runStreamingCommand(
        executable: String,
        arguments: [String],
        workingDirectory: URL
    ) async throws -> (exitCode: Int32, outputTail: String) {
        try Task.checkCancellation()

        final class LockedOutput: @unchecked Sendable {
            private let lock = NSLock()
            private var buffer = ""

            func append(_ chunk: String) {
                lock.lock()
                buffer.append(chunk)
                if buffer.count > 16_000 {
                    buffer = String(buffer.suffix(12_000))
                }
                lock.unlock()
            }

            func tail(_ maxChars: Int = 2_000) -> String {
                lock.lock()
                defer { lock.unlock() }
                return String(buffer.suffix(maxChars))
            }
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                proc.currentDirectoryURL = workingDirectory

                var env = ProcessInfo.processInfo.environment
                let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(basePath)"
                env["PYTHONUNBUFFERED"] = "1"
                proc.environment = env

                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe

                let output = LockedOutput()

                pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
                    let data = handle.availableData
                    guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
                    output.append(chunk)
                    let lines = chunk.components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                    if !lines.isEmpty {
                        Task { @MainActor [weak self] in
                            for l in lines.suffix(6) {
                                self?.appendLog(l)
                            }
                        }
                    }
                }

                proc.terminationHandler = { finished in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let rem = pipe.fileHandleForReading.readDataToEndOfFile()
                    if !rem.isEmpty, let s = String(data: rem, encoding: .utf8) {
                        output.append(s)
                    }
                    continuation.resume(returning: (finished.terminationStatus, output.tail()))
                }

                do {
                    try proc.run()
                } catch {
                    pipe.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func downloadFile(
        from remoteURL: URL,
        to destinationURL: URL,
        onProgress: @escaping @MainActor @Sendable (Double) -> Void
    ) async throws {
        final class ProgressBox: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
            var continuation: CheckedContinuation<URL, Error>?
            let onFraction: @Sendable (Double) -> Void
            init(onFraction: @escaping @Sendable (Double) -> Void) {
                self.onFraction = onFraction
            }
            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
                if totalBytesExpectedToWrite > 0 {
                    onFraction(min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))))
                }
            }
            func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
                let tmpCopy = FileManager.default.temporaryDirectory.appendingPathComponent("dl_\(UUID().uuidString)")
                do {
                    try FileManager.default.copyItem(at: location, to: tmpCopy)
                    continuation?.resume(returning: tmpCopy)
                    continuation = nil
                } catch {
                    continuation?.resume(throwing: error)
                    continuation = nil
                }
            }
            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                if let error {
                    continuation?.resume(throwing: error)
                    continuation = nil
                }
            }
        }

        let box = ProgressBox { frac in
            Task { @MainActor in onProgress(frac) }
        }
        let session = URLSession(configuration: .default, delegate: box, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let tempLocation: URL = try await withCheckedThrowingContinuation { cont in
            box.continuation = cont
            let req = URLRequest(url: remoteURL, timeoutInterval: 30)
            session.downloadTask(with: req).resume()
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            try fm.removeItem(at: destinationURL)
        }
        try fm.moveItem(at: tempLocation, to: destinationURL)
    }
}
