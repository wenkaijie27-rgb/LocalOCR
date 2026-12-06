import Foundation
import Observation

private struct DownloadEvent: Decodable {
    let event: String
    let repo_id: String?
    let completed: Int?
    let total: Int?
    let percent: Double?
    let downloaded_mb: Double?
    let total_mb: Double?
    let file: String?
    let message: String?
}

@MainActor
@Observable
public final class ModelDownloadManager {
    public private(set) var isDownloading = false
    public private(set) var activeRepoID: String?
    public private(set) var statusMessage: String = ""
    public private(set) var progress: Double?
    public private(set) var lastError: String?

    private var activeProcess: Process?
    private var downloadTask: Task<Void, Never>?

    public init() {}

    public func download(
        repoIDs: [String],
        ocrBasePath: String,
        useMirror: Bool,
        allowPatternsByRepo: [String: [String]] = [:],
        onComplete: @escaping @MainActor () -> Void
    ) {
        let cleaned = repoIDs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty, !isDownloading else { return }

        isDownloading = true
        lastError = nil
        progress = 0
        statusMessage = "准备下载 \(cleaned.count) 个模型…"

        downloadTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.isDownloading = false
                self.activeRepoID = nil
                self.activeProcess = nil
            }

            let baseURL = URL(fileURLWithPath: (ocrBasePath as NSString).expandingTildeInPath, isDirectory: true)
            let pythonURL = baseURL.appendingPathComponent(".venv/bin/python")
            let scriptURL = baseURL.appendingPathComponent("download_model.py")
            let modelsDir = baseURL.appendingPathComponent("models").path

            guard FileManager.default.isExecutableFile(atPath: pythonURL.path),
                  FileManager.default.fileExists(atPath: scriptURL.path) else {
                self.lastError = "未找到 Python 环境或 download_model.py"
                self.statusMessage = self.lastError ?? ""
                return
            }

            for (index, repoID) in cleaned.enumerated() {
                if Task.isCancelled { break }
                self.activeRepoID = repoID
                self.statusMessage = "(\(index + 1)/\(cleaned.count)) 正在连接 \(repoID)…"
                let patterns = allowPatternsByRepo[repoID]
                    ?? ModelCatalog.recommendedItems.first(where: { $0.id == repoID })?.allowPatterns
                    ?? []
                let ok = await self.runSingleDownload(
                    pythonURL: pythonURL,
                    scriptURL: scriptURL,
                    repoID: repoID,
                    modelsDir: modelsDir,
                    useMirror: useMirror,
                    allowPatterns: patterns,
                    repoIndex: index,
                    repoTotal: cleaned.count
                )
                if !ok {
                    return
                }
            }

            if !Task.isCancelled {
                self.progress = 1.0
                self.statusMessage = "模型下载完成 ✓"
                onComplete()
            }
        }
    }

    public func cancel() {
        downloadTask?.cancel()
        if let proc = activeProcess, proc.isRunning {
            proc.terminate()
        }
        activeProcess = nil
        isDownloading = false
        activeRepoID = nil
        statusMessage = "已取消下载"
    }

    private func runSingleDownload(
        pythonURL: URL,
        scriptURL: URL,
        repoID: String,
        modelsDir: String,
        useMirror: Bool,
        allowPatterns: [String],
        repoIndex: Int,
        repoTotal: Int
    ) async -> Bool {
        var args = [scriptURL.path, repoID, "--models-dir", modelsDir]
        if useMirror {
            args.append("--mirror")
        }
        for pat in allowPatterns where !pat.isEmpty {
            args.append("--allow-pattern")
            args.append(pat)
        }

        let proc = Process()
        proc.executableURL = pythonURL
        proc.arguments = args
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        activeProcess = proc

        do {
            try proc.run()
        } catch {
            lastError = "启动下载失败: \(error.localizedDescription)"
            statusMessage = lastError ?? ""
            return false
        }

        let handle = pipe.fileHandleForReading
        let exitStatus: Int32 = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { [weak self] in
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    buffer.append(chunk)
                    while let nl = buffer.firstIndex(of: 0x0A) {
                        let lineData = buffer.subdata(in: buffer.startIndex..<nl)
                        buffer.removeSubrange(buffer.startIndex...nl)
                        if let event = try? JSONDecoder().decode(DownloadEvent.self, from: lineData) {
                            Task { @MainActor [weak self] in
                                self?.handleDownloadEvent(event, repoIndex: repoIndex, repoTotal: repoTotal)
                            }
                        }
                    }
                }
                proc.waitUntilExit()
                continuation.resume(returning: proc.terminationStatus)
            }
        }

        if exitStatus != 0 {
            if lastError == nil {
                lastError = "下载 \(repoID) 失败 (exit \(exitStatus))"
                statusMessage = lastError ?? ""
            }
            return false
        }
        return true
    }

    private func handleDownloadEvent(_ event: DownloadEvent, repoIndex: Int, repoTotal: Int) {
        switch event.event {
        case "start":
            statusMessage = "(\(repoIndex + 1)/\(repoTotal)) 获取文件清单: \(event.repo_id ?? "")"
        case "progress":
            let done = Double(event.completed ?? 0)
            let total = Double(max(1, event.total ?? 1))
            let repoFrac = min(1.0, max(0.0, event.percent ?? (done / total)))
            progress = min(1.0, max(0.0, (Double(repoIndex) + repoFrac) / Double(max(1, repoTotal))))
            let fileName = event.file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? ""
            if let dl = event.downloaded_mb, let tot = event.total_mb, tot > 0 {
                statusMessage = String(format: "(%d/%d) 下载 %@ (%.1f / %.1f MB)", repoIndex + 1, repoTotal, fileName, dl, tot)
            } else {
                statusMessage = "(\(repoIndex + 1)/\(repoTotal)) 下载 \(fileName) (\(Int(done))/\(Int(total)))"
            }
        case "done":
            progress = min(1.0, Double(repoIndex + 1) / Double(max(1, repoTotal)))
        case "error":
            lastError = event.message ?? "下载出错"
            statusMessage = lastError ?? ""
        default:
            break
        }
    }
}
