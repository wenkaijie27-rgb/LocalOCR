@preconcurrency import CoreML
import FluidAudio
import Foundation

// speaker-diarize — who spoke when, on this Mac (FluidAudio offline pipeline: pyannote Community-1 segmentation,
// WeSpeaker embeddings, PLDA + VBx clustering). The app owns the model files; this tool never downloads anything.
//
//   speaker-diarize check   --models DIR
//   speaker-diarize diarize --models DIR --audio WAV --out JSON
//   speaker-diarize embed   --models DIR --audio WAV --spans JSON --out JSON
//
// Every command prints one JSON line {"ok": true|false, ...} on stdout; results go to --out.

struct Failure: Error, CustomStringConvertible { let description: String }

func option(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func require(_ name: String) throws -> String {
    guard let value = option(name) else { throw Failure(description: "missing \(name)") }
    return value
}

func emit(_ object: [String: Any]) {
    if let data = try? JSONSerialization.data(withJSONObject: object), let line = String(data: data, encoding: .utf8) {
        print(line)
    }
}

/// The model files may sit at the top of the folder or in a subfolder (FluidAudio's own cache layout).
func modelFolder(_ root: URL) throws -> URL {
    let fm = FileManager.default
    for candidate in [root, root.appendingPathComponent("speaker-diarization")] {
        if fm.fileExists(atPath: candidate.appendingPathComponent("Segmentation.mlmodelc").path) { return candidate }
    }
    throw Failure(description: "Segmentation.mlmodelc not found in \(root.path)")
}

func loadPLDAPsi(_ folder: URL) throws -> [Double] {
    let data = try Data(contentsOf: folder.appendingPathComponent("plda-parameters.json"))
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let tensors = root["tensors"] as? [String: Any],
          let psi = tensors["psi"] as? [String: Any],
          let base64 = psi["data_base64"] as? String,
          let decoded = Data(base64Encoded: base64, options: [.ignoreUnknownCharacters]),
          decoded.count >= MemoryLayout<Float>.size else {
        throw Failure(description: "plda-parameters.json is not readable")
    }
    var floats = [Float](repeating: 0, count: decoded.count / MemoryLayout<Float>.size)
    _ = floats.withUnsafeMutableBytes { decoded.copyBytes(to: $0) }
    return floats.map(Double.init)
}

func loadModels(_ root: URL) throws -> OfflineDiarizerModels {
    let folder = try modelFolder(root)
    let start = Date()
    func load(_ name: String, _ units: MLComputeUnits) throws -> MLModel {
        let config = MLModelConfiguration()
        config.computeUnits = units
        do {
            return try MLModel(contentsOf: folder.appendingPathComponent(name), configuration: config)
        } catch {
            throw Failure(description: "\(name): \(error.localizedDescription)")
        }
    }
    return OfflineDiarizerModels(
        segmentationModel: try load("Segmentation.mlmodelc", .all),
        fbankModel: try load("FBank.mlmodelc", .cpuOnly),  // FluidAudio: the filterbank is fastest on the CPU
        embeddingModel: try load("Embedding.mlmodelc", .all),
        pldaRhoModel: try load("PldaRho.mlmodelc", .all),
        pldaPsi: try loadPLDAPsi(folder),
        compilationDuration: Date().timeIntervalSince(start)
    )
}

func makeManager(_ root: URL) throws -> (OfflineDiarizerManager, OfflineDiarizerConfig) {
    var config = OfflineDiarizerConfig.default
    if let threshold = option("--threshold").flatMap(Double.init) { config.clustering.threshold = threshold }
    let manager = OfflineDiarizerManager(config: config)
    manager.initialize(models: try loadModels(root))
    return (manager, config)
}

func write(_ object: [String: Any], to path: String) throws {
    try JSONSerialization.data(withJSONObject: object).write(to: URL(fileURLWithPath: path))
}

func rounded(_ values: [Float]) -> [Double] { values.map { (Double($0) * 10_000).rounded() / 10_000 } }

/// Two seconds of two alternating tones: enough for every model to run once.
func sampleWAV() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("speaker-diarize-check.wav")
    let rate = 16_000
    var data = Data()
    func put<T>(_ v: T) { withUnsafeBytes(of: v) { data.append(contentsOf: $0) } }
    let count = rate * 3
    data.append(contentsOf: Array("RIFF".utf8)); put(UInt32(36 + count * 2))
    data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
    put(UInt32(rate)); put(UInt32(rate * 2)); put(UInt16(2)); put(UInt16(16))
    data.append(contentsOf: Array("data".utf8)); put(UInt32(count * 2))
    for i in 0..<count {
        let f = (i / rate) % 2 == 0 ? 180.0 : 260.0
        put(Int16(sin(Double(i) * 2 * .pi * f / Double(rate)) * 4000).littleEndian)
    }
    try data.write(to: url)
    return url
}

func run() async throws {
    let command = CommandLine.arguments.dropFirst().first ?? ""
    let models = URL(fileURLWithPath: try require("--models"))
    switch command {
    case "check":
        let started = Date()
        let (manager, config) = try makeManager(models)
        let disk = try AudioSourceFactory().makeDiskBackedSource(from: try sampleWAV(), targetSampleRate: config.segmentation.sampleRate)
        defer { disk.source.cleanup() }
        _ = try await manager.process(audioSource: disk.source, audioLoadingSeconds: disk.loadDuration)
        emit(["ok": true, "seconds": Date().timeIntervalSince(started)])

    case "diarize":
        let (manager, config) = try makeManager(models)
        let disk = try AudioSourceFactory().makeDiskBackedSource(
            from: URL(fileURLWithPath: try require("--audio")), targetSampleRate: config.segmentation.sampleRate)
        defer { disk.source.cleanup() }
        let duration = Double(disk.source.sampleCount) / Double(config.segmentation.sampleRate)
        let started = Date()
        let result = try await manager.process(audioSource: disk.source, audioLoadingSeconds: disk.loadDuration) { done, total in
            FileHandle.standardError.write(Data("progress \(done)/\(total)\n".utf8))
        }
        let seconds = Date().timeIntervalSince(started)
        let segments: [[String: Any]] = result.segments.map {
            [
                "speaker": $0.speakerId,
                "start": Double($0.startTimeSeconds),
                "end": Double($0.endTimeSeconds),
                "embedding": rounded($0.embedding),
            ]
        }
        var centroids: [String: Any] = [:]
        for (id, vector) in result.speakerDatabase ?? [:] { centroids[id] = rounded(vector) }
        try write(["audioSeconds": duration, "seconds": seconds, "segments": segments, "centroids": centroids], to: try require("--out"))
        emit(["ok": true, "seconds": seconds, "audioSeconds": duration, "segments": segments.count, "speakers": centroids.count])

    case "embed":
        let (manager, config) = try makeManager(models)
        let disk = try AudioSourceFactory().makeDiskBackedSource(
            from: URL(fileURLWithPath: try require("--audio")), targetSampleRate: config.segmentation.sampleRate)
        defer { disk.source.cleanup() }
        let raw = try Data(contentsOf: URL(fileURLWithPath: try require("--spans")))
        guard let pairs = try JSONSerialization.jsonObject(with: raw) as? [[Double]] else {
            throw Failure(description: "--spans must be [[start, end], ...]")
        }
        let total = Double(disk.source.sampleCount) / Double(config.segmentation.sampleRate)
        let spans = pairs.compactMap { pair -> Range<Double>? in
            guard pair.count == 2 else { return nil }
            let start = max(0, min(pair[0], total - 0.05)), end = min(total, max(pair[1], start + 0.05))
            return start..<end
        }
        let vectors = spans.isEmpty ? [] : try await manager.embedSpans(audioSource: disk.source, spans: spans)
        try write(["embeddings": vectors.map(rounded)], to: try require("--out"))
        emit(["ok": true, "spans": vectors.count])

    default:
        throw Failure(description: "usage: speaker-diarize check|diarize|embed --models DIR ...")
    }
}

do {
    try await run()
} catch {
    emit(["ok": false, "error": String(describing: error)])
    exit(1)
}
