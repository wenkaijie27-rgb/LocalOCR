import Foundation

public struct MLXOCRResult: Sendable, Equatable {
    public var markdown: String
    public var plainText: String
    public let hasComplexLayout: Bool
    public let elapsedSec: Double
    public let regionCount: Int

    public init(
        markdown: String,
        plainText: String,
        hasComplexLayout: Bool,
        elapsedSec: Double,
        regionCount: Int
    ) {
        self.markdown = markdown
        self.plainText = plainText
        self.hasComplexLayout = hasComplexLayout
        self.elapsedSec = elapsedSec
        self.regionCount = regionCount
    }
}

public enum MLXOCRError: LocalizedError, Sendable {
    case unreadableFile(String)
    case httpError(Int, String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let path): L10n.now("无法读取待识别文件: \(path)", "Cannot read the file: \(path)")
        case .httpError(let code, let detail): L10n.now("MLX 服务错误 (\(code)): \(detail)", "MLX service error (\(code)): \(detail)")
        case .decodingError(let detail): L10n.now("解析 MLX 响应失败: \(detail)", "Could not read the MLX response: \(detail)")
        }
    }
}

private struct MLXAPIResponse: Decodable {
    struct PageRegions: Decodable {
        struct Region: Decodable {
            let label: String?
        }
        let regions: [Region]?
    }

    let elapsed_sec: Double?
    let content: String?
    let plain_text: String?
    let markdown: String?
    let has_complex_layout: Bool?
    let regions: [PageRegions]?
}

public struct MLXOCRClient: Sendable {
    public init() {}

    public func recognize(
        fileURL: URL,
        serverBaseURL: URL,
        vlmModel: String = AppSettings.defaultVLMModel,
        layoutModel: String? = AppSettings.defaultLayoutModel,
        termHints: [String] = [],
        skipHeadersFooters: Bool = false
    ) async throws -> MLXOCRResult {
        let hintsParam = termHints.prefix(40).joined(separator: "\n")
        let effectiveLayout = layoutModel?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let mode = effectiveLayout.isEmpty ? "fullpage" : "layout"

        let request: URLRequest
        if serverBaseURL.host == "127.0.0.1" || serverBaseURL.host == "localhost" {
            guard FileManager.default.isReadableFile(atPath: fileURL.path) else {
                throw MLXOCRError.unreadableFile(fileURL.path)
            }
            var components = URLComponents(url: serverBaseURL.appendingPathComponent("ocr_local"), resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "file_path", value: fileURL.path),
                URLQueryItem(name: "mode", value: mode),
                URLQueryItem(name: "format", value: "md"),
                URLQueryItem(name: "model", value: vlmModel),
                URLQueryItem(name: "layout_model", value: effectiveLayout),
            ]
            if skipHeadersFooters {
                components.queryItems?.append(URLQueryItem(name: "skip_headers_footers", value: "true"))
            }
            if !hintsParam.isEmpty {
                components.queryItems?.append(URLQueryItem(name: "hints", value: hintsParam))
            }
            var req = URLRequest(url: components.url!)
            BackendAuth.authorize(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            request = req
        } else {
            guard let fileData = try? Data(contentsOf: fileURL), !fileData.isEmpty else {
                throw MLXOCRError.unreadableFile(fileURL.path)
            }

            var components = URLComponents(url: serverBaseURL.appendingPathComponent("ocr"), resolvingAgainstBaseURL: false)!
            components.queryItems = [
                URLQueryItem(name: "engine", value: "mlx"),
                URLQueryItem(name: "mode", value: mode),
                URLQueryItem(name: "format", value: "md"),
                URLQueryItem(name: "model", value: vlmModel),
                URLQueryItem(name: "layout_model", value: effectiveLayout),
            ]
            if skipHeadersFooters {
                components.queryItems?.append(URLQueryItem(name: "skip_headers_footers", value: "true"))
            }
            if !hintsParam.isEmpty {
                components.queryItems?.append(URLQueryItem(name: "hints", value: hintsParam))
            }

            let boundary = "Boundary-\(UUID().uuidString)"
            var req = URLRequest(url: components.url!)
            BackendAuth.authorize(&req)
            req.httpMethod = "POST"
            req.timeoutInterval = 180
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

            let mimeType = fileURL.pathExtension.lowercased() == "pdf" ? "application/pdf" : "image/png"
            var body = Data()
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileURL.lastPathComponent)\"\r\n".data(using: .utf8)!)
            body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
            body.append(fileData)
            body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            req.httpBody = body
            request = req
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MLXOCRError.httpError(-1, L10n.now("无效 HTTP 响应", "invalid HTTP response"))
        }
        guard (200...299).contains(http.statusCode) else {
            let detail = String(data: data, encoding: .utf8) ?? "Unknown error"
            throw MLXOCRError.httpError(http.statusCode, detail)
        }

        do {
            let decoded = try JSONDecoder().decode(MLXAPIResponse.self, from: data)
            let md = (decoded.markdown ?? decoded.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let plain = (decoded.plain_text ?? md).trimmingCharacters(in: .whitespacesAndNewlines)
            let regionCount = decoded.regions?.reduce(0) { $0 + ($1.regions?.count ?? 0) } ?? 0
            return MLXOCRResult(
                markdown: md,
                plainText: plain,
                hasComplexLayout: decoded.has_complex_layout ?? false,
                elapsedSec: decoded.elapsed_sec ?? 0.0,
                regionCount: regionCount
            )
        } catch {
            throw MLXOCRError.decodingError(error.localizedDescription)
        }
    }
}
