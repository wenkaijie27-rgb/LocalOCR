import CoreGraphics
import Foundation
import ImageIO

public struct CapturedImage: Sendable, Equatable {
    public let fileURL: URL
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// Optional in-memory crop captured directly from ScreenCaptureKit to skip PNG disk decode.
    public let cgImage: CGImage?

    public init(fileURL: URL, pixelWidth: Int, pixelHeight: Int, cgImage: CGImage? = nil) {
        self.fileURL = fileURL
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.cgImage = cgImage
    }

    public static func == (lhs: CapturedImage, rhs: CapturedImage) -> Bool {
        lhs.fileURL == rhs.fileURL
            && lhs.pixelWidth == rhs.pixelWidth
            && lhs.pixelHeight == rhs.pixelHeight
    }
}

public protocol ScreenCaptureProviding: Sendable {
    func captureInteractive() async throws -> CapturedImage?
    func captureInteractive(excludeOwnApp: Bool) async throws -> CapturedImage?
}

public extension ScreenCaptureProviding {
    func captureInteractive(excludeOwnApp: Bool) async throws -> CapturedImage? {
        try await captureInteractive()
    }
}

public enum ScreenCaptureError: LocalizedError, Sendable {
    case launchFailed(String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let msg): L10n.now("启动截屏失败: \(msg)", "Could not start the capture: \(msg)")
        }
    }
}

/// Captures an interactive region/window screenshot using macOS native `screencapture -i -x`.
/// Using the system tool avoids TCC Screen Recording permission resets on ad-hoc re-builds.
public struct SystemScreenCaptureProvider: ScreenCaptureProviding {
    public init() {}

    public func captureInteractive() async throws -> CapturedImage? {
        let capturesDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LocalOCR/captures", isDirectory: true)
        try FileManager.default.createDirectory(at: capturesDir, withIntermediateDirectories: true)

        let outURL = capturesDir.appendingPathComponent("\(UUID().uuidString).png")

        let exitCode: Int32 = try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                proc.arguments = ["-i", "-x", outURL.path]
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    continuation.resume(returning: proc.terminationStatus)
                } catch {
                    continuation.resume(throwing: ScreenCaptureError.launchFailed(error.localizedDescription))
                }
            }
        }

        let fm = FileManager.default
        guard exitCode == 0,
              fm.fileExists(atPath: outURL.path),
              let attrs = try? fm.attributesOfItem(atPath: outURL.path),
              let size = attrs[.size] as? NSNumber,
              size.intValue > 0 else {
            try? fm.removeItem(at: outURL)
            return nil
        }

        let dims = Self.readImagePixelDimensions(at: outURL)
        return CapturedImage(fileURL: outURL, pixelWidth: dims.width, pixelHeight: dims.height)
    }

    public static func readImagePixelDimensions(at url: URL) -> (width: Int, height: Int) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return (w, h)
    }
}
