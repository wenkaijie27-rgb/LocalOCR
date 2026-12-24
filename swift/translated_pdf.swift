import AppKit
import CoreGraphics
import CoreML
import CoreText
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import ImageIO
import PDFKit

struct TranslatedBlockJSON: Decodable {
    let bbox: [Double]        // [y0, x0, y1, x1] normalized 0...1000 top-left origin
    let bubble_bbox: [Double]? // [y0, x0, y1, x1] outer speech bubble contour (0...1000)
    let translated_text: String
    let erase_mode: String?   // "auto" | "fill" | "inpaint" | "patch" | "none"
    let bg_rgb: [Double]?     // [r, g, b] in 0...1
    let fg_rgb: [Double]?     // [r, g, b] in 0...1
    let patch_path: String?
    let is_bubble: Bool?
    let region_type: String?  // "bubble" | "narration" | "sfx"
    let tone: String?         // "normal" | "shout" | "whisper" | "narration" | "sfx"
    let vertical_text: Bool?
    let sfx_mode: String?     // "side_note" | "replace" | "skip"
    let erase_mask: EraseMaskJSON? // letter shapes from the region model (sound effects), when it gives them
}

/// Where the letters are, as the region model drew them: a black-and-white PNG covering `bbox`.
struct EraseMaskJSON: Decodable {
    let bbox: [Double]        // [y0, x0, y1, x1] normalized 0...1000
    let png: String           // base64 PNG, white = letter
}

struct TranslatedPageJSON: Decodable {
    let page: Int
    let blocks: [TranslatedBlockJSON]
}

struct TranslatedDocumentJSON: Decodable {
    let pages: [TranslatedPageJSON]
    let vertical_typesetting: Bool?
}

struct CLIOptions {
    let sourceURL: URL
    let jsonURL: URL
    let outputURL: URL
    let lamaModelURL: URL?
    let inpaintPython: String?
    let inpaintScript: String?
    let compressJPEG: Double?
    let renderPagesDir: URL?
    let computeDevice: String
    let workers: Int
}

func parseCLIOptions() -> CLIOptions? {
    let args = CommandLine.arguments
    guard args.count >= 4 else { return nil }
    var lamaPath: String? = nil
    var inpaintPython: String? = nil
    var inpaintScript: String? = nil
    var compressJPEG: Double? = nil
    var renderPagesPath: String? = nil
    var computeDevice: String = "auto"
    var workers: Int = 1

    var idx = 4
    while idx < args.count {
        let flag = args[idx]
        if flag == "--lama-model", idx + 1 < args.count {
            lamaPath = args[idx + 1]
            idx += 2
        } else if flag == "--inpaint-python", idx + 1 < args.count {
            inpaintPython = args[idx + 1]
            idx += 2
        } else if flag == "--inpaint-script", idx + 1 < args.count {
            inpaintScript = args[idx + 1]
            idx += 2
        } else if flag == "--compress-jpeg", idx + 1 < args.count {
            if let q = Double(args[idx + 1]), q > 0.05 && q <= 1.0 {
                compressJPEG = q
            }
            idx += 2
        } else if flag == "--render-pages-dir", idx + 1 < args.count {
            renderPagesPath = args[idx + 1]
            idx += 2
        } else if flag == "--compute-device", idx + 1 < args.count {
            let val = args[idx + 1].lowercased()
            computeDevice = (val == "cpu") ? "cpu" : "auto"
            idx += 2
        } else if flag == "--workers", idx + 1 < args.count {
            if let w = Int(args[idx + 1]) {
                workers = max(1, min(2, w))
            }
            idx += 2
        } else {
            idx += 1
        }
    }

    return CLIOptions(
        sourceURL: URL(fileURLWithPath: args[1]),
        jsonURL: URL(fileURLWithPath: args[2]),
        outputURL: URL(fileURLWithPath: args[3]),
        lamaModelURL: lamaPath.map { URL(fileURLWithPath: $0) },
        inpaintPython: inpaintPython,
        inpaintScript: inpaintScript,
        compressJPEG: compressJPEG,
        renderPagesDir: renderPagesPath.map { URL(fileURLWithPath: $0, isDirectory: true) },
        computeDevice: computeDevice,
        workers: computeDevice == "cpu" ? 1 : workers
    )
}

func pdfBox(from bbox: [Double], pageRect: CGRect) -> CGRect {
    let y0 = bbox.count > 0 ? max(0.0, min(1000.0, bbox[0])) : 0.0
    let x0 = bbox.count > 1 ? max(0.0, min(1000.0, bbox[1])) : 0.0
    let y1 = bbox.count > 2 ? max(0.0, min(1000.0, bbox[2])) : 1000.0
    let x1 = bbox.count > 3 ? max(0.0, min(1000.0, bbox[3])) : 1000.0

    let left = pageRect.minX + CGFloat(x0 / 1000.0) * pageRect.width
    let right = pageRect.minX + CGFloat(x1 / 1000.0) * pageRect.width
    let topFromBottom = pageRect.maxY - CGFloat(y0 / 1000.0) * pageRect.height
    let bottomFromBottom = pageRect.maxY - CGFloat(y1 / 1000.0) * pageRect.height

    let width = max(14.0, right - left)
    let height = max(12.0, topFromBottom - bottomFromBottom)
    return CGRect(x: left, y: bottomFromBottom, width: width, height: height)
}

func containsCJK(_ text: String) -> Bool {
    for scalar in text.unicodeScalars {
        let v = scalar.value
        if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v)
            || (0x3040...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) {
            return true
        }
    }
    return false
}

func resolvedFont(tone: String?, fontSize: CGFloat) -> CTFont {
    let t = (tone ?? "normal").lowercased()
    let name: String
    switch t {
    case "whisper":
        name = "PingFangSC-Light"
    case "narration":
        name = "PingFangSC-Regular"
    default:
        // Clean high-contrast comic semibold for normal bubbles, shouts, and SFX
        name = "PingFangSC-Semibold"
    }
    return CTFontCreateWithName(name as CFString, fontSize, nil)
}

func makeStyledText(
    _ text: String,
    fontSize: CGFloat,
    fgColor: CGColor,
    centered: Bool,
    vertical: Bool = false,
    tone: String? = nil,
    strokeWidthPercent: Double? = nil,
    strokeColor: CGColor? = nil
) -> CFAttributedString? {
    let font = resolvedFont(tone: tone, fontSize: fontSize)
    var alignment: CTTextAlignment = centered ? .center : .natural
    var lineBreak: CTLineBreakMode = .byWordWrapping
    let paragraphStyle: CTParagraphStyle = withUnsafePointer(to: &alignment) { alignPtr in
        withUnsafePointer(to: &lineBreak) { lbPtr in
            var settings = [
                CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr),
                CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: MemoryLayout<CTLineBreakMode>.size, value: lbPtr),
            ]
            return CTParagraphStyleCreate(&settings, settings.count)
        }
    }

    var attrs: [CFString: Any] = [
        kCTFontAttributeName: font,
        kCTLigatureAttributeName: 0 as CFNumber,
        kCTForegroundColorAttributeName: fgColor,
        kCTParagraphStyleAttributeName: paragraphStyle,
    ]
    if vertical {
        attrs[kCTVerticalFormsAttributeName] = kCFBooleanTrue!
    }
    if let sw = strokeWidthPercent {
        attrs[kCTStrokeWidthAttributeName] = NSNumber(value: sw)
        if let sc = strokeColor {
            attrs[kCTStrokeColorAttributeName] = sc
        }
    }
    return CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)
}

func cgColorFromRGB(_ rgb: [Double]?, defaultVals: (CGFloat, CGFloat, CGFloat)) -> CGColor {
    let r = (rgb?.count ?? 0) >= 3 ? CGFloat(max(0.0, min(1.0, rgb![0]))) : defaultVals.0
    let g = (rgb?.count ?? 0) >= 3 ? CGFloat(max(0.0, min(1.0, rgb![1]))) : defaultVals.1
    let b = (rgb?.count ?? 0) >= 3 ? CGFloat(max(0.0, min(1.0, rgb![2]))) : defaultVals.2
    return CGColor(red: r, green: g, blue: b, alpha: 1.0)
}

// MARK: - Inpainters

/// One inpainting model behind the 擦字补画 role: fills the masked pixels of an RGBA crop.
protocol ImageInpainter: AnyObject {
    func inpaint(cropRGBA: [UInt8], width cw: Int, height ch: Int, mask: [Bool]) -> [UInt8]?
}

/// ONNX inpainting models (LaMa ONNX, MI-GAN) run by `onnx_inpaint.py --serve`, kept alive for the whole render.
final class OnnxServerInpainter: ImageInpainter {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let lock = NSLock()
    private let workDir: URL
    private var buffer = Data()
    private var counter = 0

    init?(python: String, script: String, model: URL, computeDevice: String) {
        workDir = FileManager.default.temporaryDirectory.appendingPathComponent("localocr-inpaint-\(UUID().uuidString)", isDirectory: true)
        do { try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true) } catch { return nil }
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-I", script, "--serve", "--model", model.path, "--compute-device", computeDevice]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        guard let ready = readLine(), (ready["ok"] as? Bool) == true else {
            process.terminate()
            return nil
        }
    }

    deinit {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        try? FileManager.default.removeItem(at: workDir)
    }

    private func readLine() -> [String: Any]? {
        while true {
            if let nl = buffer.firstIndex(of: 0x0A) {
                let line = buffer[buffer.startIndex..<nl]
                buffer.removeSubrange(buffer.startIndex...nl)
                return (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any]
            }
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return nil }
            buffer.append(chunk)
        }
    }

    private static func writePNG(_ rgba: [UInt8], width: Int, height: Int, to url: URL) -> Bool {
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let img = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest)
    }

    func inpaint(cropRGBA: [UInt8], width cw: Int, height ch: Int, mask: [Bool]) -> [UInt8]? {
        guard cw >= 8, ch >= 8, cropRGBA.count == cw * ch * 4, mask.count == cw * ch else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard process.isRunning else { return nil }
        counter += 1
        let img = workDir.appendingPathComponent("\(counter)-img.png")
        let msk = workDir.appendingPathComponent("\(counter)-mask.png")
        let out = workDir.appendingPathComponent("\(counter)-out.png")
        defer { for u in [img, msk, out] { try? FileManager.default.removeItem(at: u) } }
        var maskRGBA = [UInt8](repeating: 0, count: cw * ch * 4)
        for i in 0..<(cw * ch) where mask[i] {
            maskRGBA[i * 4] = 255; maskRGBA[i * 4 + 1] = 255; maskRGBA[i * 4 + 2] = 255
        }
        guard Self.writePNG(cropRGBA, width: cw, height: ch, to: img),
              Self.writePNG(maskRGBA, width: cw, height: ch, to: msk) else { return nil }
        let req: [String: String] = ["image": img.path, "mask": msk.path, "out": out.path]
        guard var line = try? JSONSerialization.data(withJSONObject: req) else { return nil }
        line.append(0x0A)
        input.fileHandleForWriting.write(line)
        guard let reply = readLine(), (reply["ok"] as? Bool) == true,
              let src = CGImageSourceCreateWithURL(out as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        var buf = [UInt8](repeating: 255, count: cw * ch * 4)
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cw, height: ch))
            return true
        }
        return ok ? buf : nil
    }
}

func makeInpainter(_ options: CLIOptions) -> (any ImageInpainter)? {
    guard let url = options.lamaModelURL else { return nil }
    if url.pathExtension.lowercased() == "onnx" {
        guard let py = options.inpaintPython, let script = options.inpaintScript else { return nil }
        return OnnxServerInpainter(python: py, script: script, model: url, computeDevice: options.computeDevice)
    }
    return LaMaCoreMLInpainter(packageURL: url, computeDevice: options.computeDevice)
}

final class LaMaCoreMLInpainter: ImageInpainter {
    private let model: MLModel
    private let imageInputName: String
    private let maskInputName: String
    private let outputName: String
    private let targetW: Int
    private let targetH: Int
    private let imageIsPixelBuffer: Bool
    private let maskIsPixelBuffer: Bool
    private let outputIsPixelBuffer: Bool

    init?(packageURL: URL, computeDevice: String = "auto") {
        guard FileManager.default.fileExists(atPath: packageURL.path) else { return nil }
        do {
            let compiledURL: URL
            if packageURL.pathExtension.lowercased() == "mlmodelc" {
                compiledURL = packageURL
            } else {
                let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
                    ?? FileManager.default.temporaryDirectory
                let cacheDir = caches.appendingPathComponent("LocalOCR/CoreMLCache", isDirectory: true)
                try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                let pathHash = Insecure.SHA1.hash(data: Data(packageURL.path.utf8))
                    .prefix(6)
                    .map { String(format: "%02x", $0) }
                    .joined()
                let cachedCompiled = cacheDir.appendingPathComponent("LaMa_\(pathHash).mlmodelc", isDirectory: true)
                if FileManager.default.fileExists(atPath: cachedCompiled.path) {
                    compiledURL = cachedCompiled
                } else {
                    let tempMaterialized = try Self.materializeMLPackage(at: packageURL)
                    defer { try? FileManager.default.removeItem(at: tempMaterialized) }
                    let tempCompiled = try MLModel.compileModel(at: tempMaterialized)
                    try? FileManager.default.removeItem(at: cachedCompiled)
                    try FileManager.default.moveItem(at: tempCompiled, to: cachedCompiled)
                    compiledURL = cachedCompiled
                }
            }

            let config = MLModelConfiguration()
            config.computeUnits = (computeDevice == "cpu") ? .cpuOnly : .all
            let loaded = try MLModel(contentsOf: compiledURL, configuration: config)
            self.model = loaded

            let inputs = loaded.modelDescription.inputDescriptionsByName
            let outputs = loaded.modelDescription.outputDescriptionsByName

            var imgName: String?
            var mskName: String?
            var imgPB = true
            var mskPB = true
            var w = 800
            var h = 800

            for (name, desc) in inputs {
                let lower = name.lowercased()
                if lower.contains("mask") {
                    mskName = name
                    if desc.type == .image, let c = desc.imageConstraint {
                        mskPB = true
                        w = c.pixelsWide
                        h = c.pixelsHigh
                    } else if desc.type == .multiArray {
                        mskPB = false
                    }
                } else {
                    imgName = name
                    if desc.type == .image, let c = desc.imageConstraint {
                        imgPB = true
                        w = c.pixelsWide
                        h = c.pixelsHigh
                    } else if desc.type == .multiArray, let mc = desc.multiArrayConstraint {
                        imgPB = false
                        if mc.shape.count >= 4 {
                            h = mc.shape[2].intValue
                            w = mc.shape[3].intValue
                        }
                    }
                }
            }

            guard let resolvedImg = imgName, let resolvedMsk = mskName,
                  let (resolvedOut, outDesc) = outputs.first else {
                return nil
            }

            self.imageInputName = resolvedImg
            self.maskInputName = resolvedMsk
            self.outputName = resolvedOut
            self.targetW = max(128, w)
            self.targetH = max(128, h)
            self.imageIsPixelBuffer = imgPB
            self.maskIsPixelBuffer = mskPB
            self.outputIsPixelBuffer = (outDesc.type == .image)
        } catch {
            fputs("Warning: Failed to initialize LaMa CoreML model: \(error.localizedDescription)\n", stderr)
            return nil
        }
    }

    private static func materializeMLPackage(at sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory
            .appendingPathComponent("localocr_mlpkg_\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(sourceURL.lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: tmpRoot, withIntermediateDirectories: true)

        guard let enumerator = fm.enumerator(
            at: sourceURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return tmpRoot
        }
        let baseComps = sourceURL.standardizedFileURL.pathComponents.count
        for case let itemURL as URL in enumerator {
            let relComps = Array(itemURL.standardizedFileURL.pathComponents.dropFirst(baseComps))
            guard !relComps.isEmpty else { continue }
            var destURL = tmpRoot
            for comp in relComps {
                destURL.appendPathComponent(comp)
            }
            let resolved = itemURL.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
                try fm.createDirectory(at: destURL, withIntermediateDirectories: true)
            } else if fm.fileExists(atPath: resolved.path) {
                try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: destURL.path) {
                    try fm.removeItem(at: destURL)
                }
                try fm.copyItem(at: resolved, to: destURL)
            }
        }
        return tmpRoot
    }

    func inpaint(cropRGBA: [UInt8], width cw: Int, height ch: Int, mask: [Bool]) -> [UInt8]? {
        guard cw >= 8, ch >= 8, cropRGBA.count == cw * ch * 4, mask.count == cw * ch else { return nil }
        guard let srcCG = makeCGImage(rgba: cropRGBA, width: cw, height: ch) else { return nil }

        var maskRGBA = [UInt8](repeating: 0, count: cw * ch * 4)
        for i in 0..<(cw * ch) {
            let v: UInt8 = mask[i] ? 255 : 0
            let p = i * 4
            maskRGBA[p] = v
            maskRGBA[p + 1] = v
            maskRGBA[p + 2] = v
            maskRGBA[p + 3] = 255
        }
        guard let maskCG = makeCGImage(rgba: maskRGBA, width: cw, height: ch) else { return nil }

        do {
            var providerDict: [String: Any] = [:]
            if imageIsPixelBuffer {
                guard let pb = makeBGRAPixelBuffer(from: srcCG, width: targetW, height: targetH) else { return nil }
                providerDict[imageInputName] = MLFeatureValue(pixelBuffer: pb)
            } else {
                guard let arr = try? makeImageMultiArray(from: srcCG, width: targetW, height: targetH) else { return nil }
                providerDict[imageInputName] = MLFeatureValue(multiArray: arr)
            }

            if maskIsPixelBuffer {
                guard let pb = makeMaskPixelBuffer(from: maskCG, width: targetW, height: targetH) else { return nil }
                providerDict[maskInputName] = MLFeatureValue(pixelBuffer: pb)
            } else {
                guard let arr = try? makeMaskMultiArray(from: maskCG, width: targetW, height: targetH) else { return nil }
                providerDict[maskInputName] = MLFeatureValue(multiArray: arr)
            }

            let inputProvider = try MLDictionaryFeatureProvider(dictionary: providerDict)
            let outProvider = try model.prediction(from: inputProvider)
            guard let outVal = outProvider.featureValue(for: outputName) else { return nil }

            let predictedCG: CGImage?
            if outputIsPixelBuffer, let pb = outVal.imageBufferValue {
                predictedCG = cgImage(fromBGRAPixelBuffer: pb)
            } else if let arr = outVal.multiArrayValue {
                predictedCG = cgImage(fromMultiArray: arr, width: targetW, height: targetH)
            } else {
                predictedCG = nil
            }
            guard let outCG = predictedCG else { return nil }
            guard let resizedPred = extractRGBA(from: outCG, width: cw, height: ch) else { return nil }

            // Composite ONLY inside the dilated text mask so outer comic artwork stays 100% crisp
            var blended = cropRGBA
            for i in 0..<(cw * ch) {
                if !mask[i] { continue }
                let p = i * 4
                blended[p] = resizedPred[p]
                blended[p + 1] = resizedPred[p + 1]
                blended[p + 2] = resizedPred[p + 2]
                blended[p + 3] = 255
            }
            return blended
        } catch {
            return nil
        }
    }

    private func makeCGImage(rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(rgba) as CFData
        let cs = CGColorSpaceCreateDeviceRGB()
        return CGDataProvider(data: data).flatMap { provider in
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        }
    }

    private func extractRGBA(from cgImage: CGImage, width: Int, height: Int) -> [UInt8]? {
        var buf = [UInt8](repeating: 255, count: width * height * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(
                data: ptr.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? buf : nil
    }

    private func makeBGRAPixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: kCFBooleanTrue!,
            kCVPixelBufferCGBitmapContextCompatibilityKey: kCFBooleanTrue!,
        ]
        var pb: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    private func makeMaskPixelBuffer(from image: CGImage, width: Int, height: Int) -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: kCFBooleanTrue!,
            kCVPixelBufferCGBitmapContextCompatibilityKey: kCFBooleanTrue!,
        ]
        var pb: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_OneComponent8, attrs as CFDictionary, &pb) == kCVReturnSuccess,
              let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return buffer
    }

    private func makeImageMultiArray(from image: CGImage, width: Int, height: Int) throws -> MLMultiArray? {
        guard let rgba = extractRGBA(from: image, width: width, height: height) else { return nil }
        let arr = try MLMultiArray(shape: [1, 3, NSNumber(value: height), NSNumber(value: width)], dataType: .float32)
        let ptr = arr.dataPointer.assumingMemoryBound(to: Float32.self)
        let plane = width * height
        for i in 0..<plane {
            let p = i * 4
            ptr[i] = Float32(rgba[p]) / 255.0
            ptr[plane + i] = Float32(rgba[p + 1]) / 255.0
            ptr[2 * plane + i] = Float32(rgba[p + 2]) / 255.0
        }
        return arr
    }

    private func makeMaskMultiArray(from image: CGImage, width: Int, height: Int) throws -> MLMultiArray? {
        guard let rgba = extractRGBA(from: image, width: width, height: height) else { return nil }
        let arr = try MLMultiArray(shape: [1, 1, NSNumber(value: height), NSNumber(value: width)], dataType: .float32)
        let ptr = arr.dataPointer.assumingMemoryBound(to: Float32.self)
        for i in 0..<(width * height) {
            ptr[i] = rgba[i * 4] > 127 ? 1.0 : 0.0
        }
        return arr
    }

    private func cgImage(fromBGRAPixelBuffer pb: CVPixelBuffer) -> CGImage? {
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bpr = CVPixelBufferGetBytesPerRow(pb)
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let len = bpr * h
        let data = Data(bytes: base, count: len) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(
            width: w,
            height: h,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bpr,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func cgImage(fromMultiArray arr: MLMultiArray, width: Int, height: Int) -> CGImage? {
        let ptr = arr.dataPointer.assumingMemoryBound(to: Float32.self)
        let plane = width * height
        var rgba = [UInt8](repeating: 255, count: plane * 4)
        var maxVal: Float32 = 1.0
        for i in 0..<min(plane, 512) {
            if ptr[i] > 2.0 { maxVal = 255.0; break }
        }
        let scale: Float32 = maxVal > 2.0 ? 1.0 : 255.0
        for i in 0..<plane {
            let p = i * 4
            rgba[p] = UInt8(max(0, min(255, Int((ptr[i] * scale).rounded()))))
            rgba[p + 1] = UInt8(max(0, min(255, Int((ptr[plane + i] * scale).rounded()))))
            rgba[p + 2] = UInt8(max(0, min(255, Int((ptr[2 * plane + i] * scale).rounded()))))
            rgba[p + 3] = 255
        }
        return makeCGImage(rgba: rgba, width: width, height: height)
    }
}

// MARK: - In-Memory Page Analysis & Erasure

struct AnalyzedBlockAppearance {
    let eraseMode: String // "fill" | "patch"
    let bgRGB: [Double]
    let fgRGB: [Double]
    let patchImage: CGImage?
    let patchBoxOverride: [Double]?
}

struct BitmapCanvas {
    let width: Int
    let height: Int
    let bytes: [UInt8] // RGBA8, top-left row-major

    static func render(pdfPage: PDFPage, maxSide: CGFloat = 1400.0) -> BitmapCanvas? {
        let bounds = pdfPage.bounds(for: .mediaBox)
        let longest = max(bounds.width, bounds.height)
        guard longest > 1 else { return nil }
        let scale = min(2.5, max(0.5, maxSide / longest))
        let w = max(8, Int((bounds.width * scale).rounded()))
        let h = max(8, Int((bounds.height * scale).rounded()))
        var buf = [UInt8](repeating: 255, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(
                data: ptr.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -bounds.origin.x, y: -bounds.origin.y)
            pdfPage.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()
            return true
        }
        return ok ? BitmapCanvas(width: w, height: h, bytes: buf) : nil
    }

    static func render(cgImage: CGImage, maxSide: CGFloat = 1400.0) -> BitmapCanvas? {
        let origW = CGFloat(cgImage.width)
        let origH = CGFloat(cgImage.height)
        let longest = max(origW, origH)
        guard longest > 1 else { return nil }
        let scale = longest > maxSide ? (maxSide / longest) : 1.0
        let w = max(8, Int((origW * scale).rounded()))
        let h = max(8, Int((origH * scale).rounded()))
        var buf = [UInt8](repeating: 255, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let ok: Bool = buf.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(
                data: ptr.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? BitmapCanvas(width: w, height: h, bytes: buf) : nil
    }

    /// Pixel bounds of a [y0, x0, y1, x1] box in 0...1000 page units.
    func pixelBox(_ b: [Double]) -> (x0: Int, y0: Int, x1: Int, y1: Int) {
        let y0 = b.count > 0 ? max(0.0, min(1000.0, b[0])) : 0.0
        let x0 = b.count > 1 ? max(0.0, min(1000.0, b[1])) : 0.0
        let y1 = b.count > 2 ? max(0.0, min(1000.0, b[2])) : 1000.0
        let x1 = b.count > 3 ? max(0.0, min(1000.0, b[3])) : 1000.0
        let px0 = max(0, min(width - 1, Int((x0 / 1000.0 * Double(width)).rounded(.down))))
        let py0 = max(0, min(height - 1, Int((y0 / 1000.0 * Double(height)).rounded(.down))))
        let px1 = max(px0 + 1, min(width, Int((x1 / 1000.0 * Double(width)).rounded(.up))))
        let py1 = max(py0 + 1, min(height, Int((y1 / 1000.0 * Double(height)).rounded(.up))))
        return (px0, py0, px1, py1)
    }

    /// Erases the letters inside `textBox` and nothing else.
    ///
    /// Ink is found by its difference from the colour right around the text. A piece of ink counts as a
    /// letter only when it stays inside the text box: the bubble outline, its tail, panel borders and
    /// artwork all leave the box, so they are kept whatever the bubble's shape. The letters are then filled
    /// from their surroundings: smoothly on a flat or graded fill (white, gray, tinted, gradient bubbles), by
    /// the selected inpaint model on screentone or artwork, or, with no model, by copying nearby texture.
    /// Only the erased pixels are drawn back, so the page around them is untouched.
    /// Pixels of a region model's letter mask, placed on this canvas: its pixel box and one flag per pixel.
    func letterMaskPixels(_ m: EraseMaskJSON) -> (box: (x0: Int, y0: Int, x1: Int, y1: Int), on: [Bool])? {
        guard m.bbox.count == 4, let data = Data(base64Encoded: m.png),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let b = pixelBox(m.bbox)
        let w = b.x1 - b.x0, h = b.y1 - b.y0
        guard w >= 2, h >= 2 else { return nil }
        var gray = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = gray.withUnsafeMutableBytes { ptr in
            guard let ctx = CGContext(data: ptr.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        let on: [Bool] = gray.map { $0 >= 128 }
        guard on.contains(true) else { return nil }
        return (box: b, on: on)
    }

    func eraseText(textBox: [Double], bubbleBox: [Double]?, isSoundEffect: Bool, inpainter: (any ImageInpainter)?,
                   letterMask: EraseMaskJSON? = nil) -> AnalyzedBlockAppearance {
        var t = pixelBox(textBox)
        // Letter shapes from the region model: the erase follows them (outline, fill and all) instead of
        // guessing letters from ink, which fails where lettering touches the artwork.
        var model: (box: (x0: Int, y0: Int, x1: Int, y1: Int), on: [Bool])? = nil
        if let lm = letterMask { model = letterMaskPixels(lm) }
        if let mb = model?.box {
            t = (min(t.x0, mb.x0), min(t.y0, mb.y0), max(t.x1, mb.x1), max(t.y1, mb.y1))
        }
        var bubbleIsTextBox = false
        if let bb = bubbleBox, bb.count == 4 {
            let b = pixelBox(bb)
            let tArea = Double((t.x1 - t.x0) * (t.y1 - t.y0))
            let bArea = Double(max(1, (b.x1 - b.x0) * (b.y1 - b.y0)))
            // A "text box" that is really the whole bubble (text read from a crop): use the bubble's middle,
            // so its outline is outside the box.
            // Some region models give a "bubble" box that is only the text area: then the text box already
            // covers it and is kept as it is (letters at its ends must not be cut off). A real bubble is larger.
            let ix = (b.x1 - b.x0) * 13 / 100
            let iy = (b.y1 - b.y0) * 13 / 100
            let middle = (b.x0 + ix, b.y0 + iy, max(b.x0 + ix + 1, b.x1 - ix), max(b.y0 + iy + 1, b.y1 - iy))
            let inter = max(0, min(t.x1, b.x1) - max(t.x0, b.x0)) * max(0, min(t.y1, b.y1) - max(t.y0, b.y0))
            if tArea >= 0.8 * bArea && Double(inter) >= 0.8 * bArea && tArea <= 1.5 * bArea {
                // Text box and bubble box are the same box. Its outline, if it has one, is kept by the
                // outline rule below.
                bubbleIsTextBox = true
            } else if t.x0 < b.x1 && b.x0 < t.x1 && t.y0 < b.y1 && b.y0 < t.y1 {
                // Letters OCR missed are still inside the bubble: take its middle too.
                t = (min(t.x0, middle.0), min(t.y0, middle.1), max(t.x1, middle.2), max(t.y1, middle.3))
            }
        }
        let tw = t.x1 - t.x0
        let th = t.y1 - t.y0
        let none = AnalyzedBlockAppearance(eraseMode: "none", bgRGB: [1, 1, 1], fgRGB: [0.08, 0.08, 0.10], patchImage: nil, patchBoxOverride: nil)
        guard tw >= 3, th >= 3 else { return none }

        let pad = max(10, min(40, min(tw, th) * 35 / 100)) + (isSoundEffect ? 12 : 0)
        let rx0 = max(0, t.x0 - pad), ry0 = max(0, t.y0 - pad)
        let rx1 = min(width, t.x1 + pad), ry1 = min(height, t.y1 + pad)
        let cw = rx1 - rx0, ch = ry1 - ry0
        guard cw >= 8, ch >= 8 else { return none }
        let n = cw * ch

        var rr = [Double](repeating: 0, count: n)
        var gg = [Double](repeating: 0, count: n)
        var bbv = [Double](repeating: 0, count: n)
        var lum = [Double](repeating: 0, count: n)
        for y in 0..<ch {
            for x in 0..<cw {
                let s = ((ry0 + y) * width + rx0 + x) * 4
                let i = y * cw + x
                rr[i] = Double(bytes[s]); gg[i] = Double(bytes[s + 1]); bbv[i] = Double(bytes[s + 2])
                lum[i] = 0.299 * rr[i] + 0.587 * gg[i] + 0.114 * bbv[i]
            }
        }
        // Text box (and an allowance for glyph overhang) in crop coordinates. Sound effects get more: OCR
        // boxes rotated, slanted lettering tightly and miss its thick outer edge.
        let e = isSoundEffect ? max(3, min(18, min(tw, th) / 5)) : 3
        let tx0 = t.x0 - rx0 - e, ty0 = t.y0 - ry0 - e, tx1 = t.x1 - rx0 + e, ty1 = t.y1 - ry0 + e
        @inline(__always) func inText(_ x: Int, _ y: Int) -> Bool { x >= tx0 && x < tx1 && y >= ty0 && y < ty1 }

        // Colour around the text: a ring 4-10 px outside the text box (clear of glyph edges and light outlines).
        var ringL: [Double] = [], ringR: [Double] = [], ringG: [Double] = [], ringB: [Double] = []
        for y in 0..<ch {
            for x in 0..<cw {
                let dx = max(tx0 - x, x - (tx1 - 1), 0)
                let dy = max(ty0 - y, y - (ty1 - 1), 0)
                let d = max(dx, dy)
                if d >= 4 && d <= 10 {
                    let i = y * cw + x
                    ringL.append(lum[i]); ringR.append(rr[i]); ringG.append(gg[i]); ringB.append(bbv[i])
                }
            }
        }
        guard ringL.count >= 8 else { return none }
        func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        var bgL = median(ringL)
        var bgRGB = [median(ringR) / 255.0, median(ringG) / 255.0, median(ringB) / 255.0]
        // Texture = fine detail (dots, hatching), not a slow change like a gradient: measured as how far
        // pixels in the ring are from a 7x7 average.
        let blurred = boxBlur(lum, cw: cw, ch: ch, r: 3)
        var detail = 0.0, detailN = 0
        for y in 0..<ch {
            for x in 0..<cw {
                let d = max(max(tx0 - x, x - (tx1 - 1), 0), max(ty0 - y, y - (ty1 - 1), 0))
                if d >= 4 && d <= 10 { detail += abs(lum[y * cw + x] - blurred[y * cw + x]); detailN += 1 }
            }
        }
        var textured = detailN > 0 && detail / Double(detailN) > 9.0
        do {
            // Speech and captions sit on their own flat fill (a box or bubble, black boxes included): when most
            // of the text box is one flat colour, that colour is the fill, whatever is around the box.
            // Sound effects too when the colour also surrounds them on a flat (untextured) area, as lettering on
            // black next to a panel edge; bold lettering that fills its own box, or the paper between screentone
            // dots, is not taken for the fill.
            var hist = [Int](repeating: 0, count: 256)
            var inner: [Int] = []
            // When the box is the whole bubble, its corners lie outside a round bubble (on art or tone): look
            // at its middle, where the fill is.
            let ix = bubbleIsTextBox ? tw * 13 / 100 : 0, iy = bubbleIsTextBox ? th * 13 / 100 : 0
            for y in max(0, ty0 + e + iy)..<min(ch, ty1 - e - iy) {
                for x in max(0, tx0 + e + ix)..<min(cw, tx1 - e - ix) {
                    let i = y * cw + x
                    hist[Int(lum[i])] += 1
                    inner.append(i)
                }
            }
            if inner.count >= 16 {
                var bestV = 0, bestC = -1
                for v in 0..<256 {
                    var c = 0
                    for u in max(0, v - 8)...min(255, v + 8) { c += hist[u] }
                    if c > bestC { bestC = c; bestV = v }
                }
                let ringShare = Double(ringL.filter { abs($0 - Double(bestV)) <= 8 }.count) / Double(ringL.count)
                if Double(bestC) >= 0.45 * Double(inner.count) && (!isSoundEffect || (ringShare >= 0.35 && !textured)) {
                    let near = inner.filter { abs(lum[$0] - Double(bestV)) <= 8 }
                    bgL = Double(bestV)
                    bgRGB = [median(near.map { rr[$0] }) / 255.0, median(near.map { gg[$0] }) / 255.0, median(near.map { bbv[$0] }) / 255.0]
                    textured = false
                }
            }
        }

        var mask = [Bool](repeating: false, count: n)
        var keep = [Bool](repeating: false, count: n) // ink that is not text: outline, tail, art
        if let model = model {
            // The model's mask, slightly grown over anti-aliased and rim pixels (it is drawn at about a quarter
            // of the page's resolution).
            for y in 0..<ch {
                for x in 0..<cw {
                    let px = rx0 + x - model.box.x0, py = ry0 + y - model.box.y0
                    if px >= 0, py >= 0, px < model.box.x1 - model.box.x0, py < model.box.y1 - model.box.y0,
                       model.on[py * (model.box.x1 - model.box.x0) + px] { mask[y * cw + x] = true }
                }
            }
            // The model draws the letter's body; a light or dark rim around it (outlined lettering) differs from
            // the surroundings too. Grow over such pixels a short way, so the fill does not take its colour
            // from the rim.
            let ringMid = median(ringL)
            var front: [Int] = []
            for i in 0..<n where mask[i] { front.append(i) }
            for _ in 0..<max(3, min(width, height) / 150) {
                var next: [Int] = []
                for cur in front {
                    let cy = cur / cw, cx = cur % cw
                    for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                        let nx = cx + dx, ny = cy + dy
                        if nx < 0 || ny < 0 || nx >= cw || ny >= ch { continue }
                        let ni = ny * cw + nx
                        if !mask[ni] && abs(lum[ni] - ringMid) > 48 { mask[ni] = true; next.append(ni) }
                    }
                }
                if next.isEmpty { break }
                front = next
            }
            mask = dilate(mask, cw: cw, ch: ch, r: max(2, min(width, height) / 400))
            for y in 0..<ch { for x in 0..<cw where x == 0 || y == 0 || x == cw - 1 || y == ch - 1 { mask[y * cw + x] = false } }
            guard mask.contains(true) else { return none }
            textured = true // letters on artwork: fill from the picture, not with one colour
        } else {
        // On screentone or hatching, look at a blurred copy: the tone becomes an even gray and only shapes
        // bigger than its dots (letters, their light edges, panel borders) stand out.
        var seen = lum
        if textured {
            seen = blurred
            var ringB: [Double] = []
            for y in 0..<ch {
                for x in 0..<cw {
                    let d = max(max(tx0 - x, x - (tx1 - 1), 0), max(ty0 - y, y - (ty1 - 1), 0))
                    if d >= 4 && d <= 10 { ringB.append(seen[y * cw + x]) }
                }
            }
            bgL = median(ringB)
        }
        // Ink: clearly different from the surrounding colour, darker or lighter.
        let delta = textured ? 38.0 : 48.0
        // 1 = darker, 2 = lighter; pieces only join ink of the same kind, so a white letter edge on dark tone
        // stays apart from the tone itself.
        var ink = [UInt8](repeating: 0, count: n)
        for i in 0..<n {
            if seen[i] < bgL - delta { ink[i] = 1 } else if seen[i] > bgL + delta { ink[i] = 2 }
        }

        // Connected pieces of ink; a letter stays inside the text box and does not reach the crop edge.
        var label = [Int32](repeating: -1, count: n)
        var isLetter: [Bool] = []
        var pieceArea: [Int] = []
        var pieceDim: [Int] = []
        var pieceOutside: [Bool] = [] // lies wholly outside the text box: part of the background texture
        var pieceJoinedIn: [Int] = [] // pixels in the text box of a piece that is mostly there but leaves it
        var stack: [Int] = []
        for start in 0..<n where ink[start] != 0 && label[start] < 0 {
            let kind = ink[start]
            let id = Int32(isLetter.count)
            var count = 0, inside = 0
            var touches = false
            var mnx = cw, mny = ch, mxx = 0, mxy = 0
            label[start] = id
            stack.append(start)
            while let cur = stack.popLast() {
                let cy = cur / cw, cx = cur % cw
                count += 1
                if inText(cx, cy) { inside += 1 }
                if cx == 0 || cy == 0 || cx == cw - 1 || cy == ch - 1 { touches = true }
                mnx = min(mnx, cx); mxx = max(mxx, cx); mny = min(mny, cy); mxy = max(mxy, cy)
                for dy in -1...1 {
                    let ny = cy + dy
                    if ny < 0 || ny >= ch { continue }
                    for dx in -1...1 {
                        let nx = cx + dx
                        if nx < 0 || nx >= cw { continue }
                        let ni = ny * cw + nx
                        if ink[ni] == kind && label[ni] < 0 {
                            label[ni] = id
                            stack.append(ni)
                        }
                    }
                }
            }
            let spansCrop = (mxx - mnx) >= cw * 9 / 10 && (mxy - mny) >= ch * 9 / 10
            // A solid shape filling most of the text box is the box the text sits on, not a letter.
            let boxW = tx1 - tx0 - 2 * e, boxH = ty1 - ty0 - 2 * e
            let fillsBox = (mxx - mnx) >= boxW * 8 / 10 && (mxy - mny) >= boxH * 8 / 10 && count >= boxW * boxH * 45 / 100
            // A thin ring around most of the text box is a bubble or caption outline, not a letter.
            let pw = mxx - mnx + 1, ph = mxy - mny + 1
            let ring = pw >= boxW * 85 / 100 && ph >= boxH * 85 / 100 && count * 5 < pw * ph
            isLetter.append(!touches && !spansCrop && !fillsBox && !ring && Double(inside) >= 0.85 * Double(count))
            pieceArea.append(count)
            pieceDim.append(max(mxx - mnx, mxy - mny) + 1)
            pieceOutside.append(inside == 0 && !touches)
            // Lettering run into the art or a line: much of the piece is in the text box, but it leaves it.
            let joined = !spansCrop && !fillsBox && !ring && (touches || Double(inside) < 0.85 * Double(count))
                && Double(inside) >= 0.4 * Double(count)
            pieceJoinedIn.append(joined ? inside : 0)
        }
        // On screentone the dots (or the light gaps between them) are ink too. Measure them outside the
        // text box and keep only pieces clearly bigger than a dot.
        if textured {
            var areas: [Int] = [], dims: [Int] = []
            for k in 0..<pieceArea.count where pieceOutside[k] { areas.append(pieceArea[k]); dims.append(pieceDim[k]) }
            if areas.count >= 5 {
                areas.sort(); dims.sort()
                let dotArea = areas[areas.count * 9 / 10]
                let dotDim = dims[dims.count * 9 / 10]
                for k in 0..<isLetter.count where isLetter[k] {
                    if pieceArea[k] <= dotArea * 5 / 2 && pieceDim[k] <= dotDim * 2 { isLetter[k] = false }
                }
            }
        }
        var any = false
        for i in 0..<n where label[i] >= 0 {
            let k = Int(label[i])
            if isLetter[k] { mask[i] = true; any = true } else if !(textured && pieceArea[k] <= 400 && pieceDim[k] <= 24) { keep[i] = true }
        }
        guard any else { return none }
        // A sound effect whose strokes mostly join the artwork cannot be erased cleanly from ink alone: more of
        // its box is lettering run into the art than free-standing letters. Half-erased letters under a translation read worse
        // than the original, so leave it whole; the caller puts the translation beside it.
        if isSoundEffect {
            var letterIn = 0
            for y in 0..<ch { for x in 0..<cw where inText(x, y) && mask[y * cw + x] { letterIn += 1 } }
            var joinedIn = 0
            for k in 0..<isLetter.count where !isLetter[k] { joinedIn += pieceJoinedIn[k] }
            if ProcessInfo.processInfo.environment["LOCALOCR_ERASE_DEBUG"] != nil {
                FileHandle.standardError.write("sfx erase \(textBox.map { Int($0) }): letters \(letterIn) joined \(joinedIn)\n".data(using: .utf8)!)
            }
            if joinedIn > letterIn { return none }
        }

        // Outlined lettering (dark letters with a light rim, as sound effects and titles on art often are, or
        // the reverse): when most of the letters' edge runs along ink of the other kind, that rim belongs to
        // the letters. Only the rim within a stroke-width of them is taken, not the art it joins. Speech and
        // captions sit on their own fill and have no such rim.
        if !textured && isSoundEffect {
            var kinds = [0, 0, 0]
            for i in 0..<n where mask[i] { kinds[Int(ink[i])] += 1 }
            let other: UInt8 = kinds[1] >= kinds[2] ? 2 : 1
            let otherInk = dilate(ink.map { $0 == other }, cw: cw, ch: ch, r: 2)
            var edge = 0, rim = 0
            for y in 1..<(ch - 1) {
                for x in 1..<(cw - 1) {
                    let i = y * cw + x
                    guard mask[i], !(mask[i - 1] && mask[i + 1] && mask[i - cw] && mask[i + cw]) else { continue }
                    edge += 1
                    if otherInk[i] { rim += 1 }
                }
            }
            if edge >= 40 && rim * 10 >= edge * 6 {
                var dims: [Int] = []
                for k in 0..<isLetter.count where isLetter[k] && pieceArea[k] > 20 { dims.append(pieceDim[k]) }
                dims.sort()
                let r = max(3, min(14, (dims.isEmpty ? 15 : dims[dims.count / 2]) / 3))
                let near = dilate(mask, cw: cw, ch: ch, r: r)
                for y in 0..<ch {
                    for x in 0..<cw {
                        let i = y * cw + x
                        if near[i] && ink[i] == other && inText(x, y) { mask[i] = true; keep[i] = false }
                    }
                }
            }
        }

        // Holes enclosed by letters (counters, outline-only letters) belong to the text too.
        var outside = [Bool](repeating: false, count: n)
        stack.removeAll(keepingCapacity: true)
        for y in 0..<ch {
            for x in 0..<cw where (x == 0 || y == 0 || x == cw - 1 || y == ch - 1) {
                let i = y * cw + x
                if !mask[i] && !outside[i] { outside[i] = true; stack.append(i) }
            }
        }
        while let cur = stack.popLast() {
            let cy = cur / cw, cx = cur % cw
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = cx + dx, ny = cy + dy
                if nx < 0 || ny < 0 || nx >= cw || ny >= ch { continue }
                let ni = ny * cw + nx
                if !mask[ni] && !outside[ni] { outside[ni] = true; stack.append(ni) }
            }
        }
        for y in 0..<ch {
            for x in 0..<cw {
                let i = y * cw + x
                if !outside[i] && !mask[i] && !keep[i] && inText(x, y) { mask[i] = true }
            }
        }

        // Grow the mask over anti-aliased edges (2 px), and on tone or art over the light edge many sound
        // effects and captions have (up to 5 px of pixels lighter than the surroundings' dark tone).
        let keepNear = dilate(keep, cw: cw, ch: ch, r: 1)
        var grown = dilate(mask, cw: cw, ch: ch, r: 2)
        // Light edges: on tone, pixels as light as its paper; elsewhere pixels clearly lighter than the fill.
        let light = textured ? min(250.0, bgL + 60.0) : min(250.0, bgL + 12.0)
        if bgL < 250.0 {
            let halo = dilate(mask, cw: cw, ch: ch, r: 5)
            for i in 0..<n where halo[i] && lum[i] >= light { grown[i] = true }
        }
        grown = dilate(grown, cw: cw, ch: ch, r: 1)
        for y in 0..<ch {
            for x in 0..<cw {
                let i = y * cw + x
                if keepNear[i] || x == 0 || y == 0 || x == cw - 1 || y == ch - 1 { grown[i] = false }
            }
        }
        mask = grown

        }
        let fgRGB: [Double] = bgL > 0.45 * 255 ? [0.08, 0.08, 0.10] : [0.98, 0.98, 0.99]
        var outR = rr, outG = gg, outB = bbv
        var filled = false
        if textured, let model = inpainter {
            // Inpaint model with context around the text; only the masked pixels are used.
            let side = min(max(max(cw, ch) + 32, max(tw, th) * 2, 180), max(width, height))
            let cxm = (rx0 + rx1) / 2, cym = (ry0 + ry1) / 2
            let lx0 = max(0, min(width - side, cxm - side / 2))
            let ly0 = max(0, min(height - side, cym - side / 2))
            let lw = min(width, lx0 + side) - lx0
            let lh = min(height, ly0 + side) - ly0
            if lw >= 32, lh >= 32, lx0 <= rx0, ly0 <= ry0, lx0 + lw >= rx1, ly0 + lh >= ry1 {
                var crop = [UInt8](repeating: 255, count: lw * lh * 4)
                var cmask = [Bool](repeating: false, count: lw * lh)
                for y in 0..<lh {
                    for x in 0..<lw {
                        let s = ((ly0 + y) * width + lx0 + x) * 4
                        let d = (y * lw + x) * 4
                        crop[d] = bytes[s]; crop[d + 1] = bytes[s + 1]; crop[d + 2] = bytes[s + 2]; crop[d + 3] = 255
                        let gx = lx0 + x - rx0, gy = ly0 + y - ry0
                        if gx >= 0, gy >= 0, gx < cw, gy < ch, mask[gy * cw + gx] { cmask[y * lw + x] = true }
                    }
                }
                if let res = model.inpaint(cropRGBA: crop, width: lw, height: lh, mask: cmask), res.count == lw * lh * 4 {
                    for y in 0..<ch {
                        for x in 0..<cw where mask[y * cw + x] {
                            let d = ((ry0 + y - ly0) * lw + (rx0 + x - lx0)) * 4
                            let i = y * cw + x
                            outR[i] = Double(res[d]); outG[i] = Double(res[d + 1]); outB[i] = Double(res[d + 2])
                        }
                    }
                    filled = true
                }
            }
        }
        if !filled && textured {
            filled = copyTexture(mask: mask, keep: keep, ox: rx0, oy: ry0, cw: cw, ch: ch, r: &outR, g: &outG, b: &outB)
        }
        if !filled {
            harmonicFill(mask: mask, cw: cw, ch: ch, start: bgRGB.map { $0 * 255.0 }, r: &outR, g: &outG, b: &outB)
        }

        // Only the erased pixels are opaque; everything else in the patch is transparent.
        var rgba = [UInt8](repeating: 0, count: n * 4)
        for i in 0..<n where mask[i] {
            let p = i * 4
            rgba[p] = UInt8(max(0, min(255, Int(outR[i].rounded()))))
            rgba[p + 1] = UInt8(max(0, min(255, Int(outG[i].rounded()))))
            rgba[p + 2] = UInt8(max(0, min(255, Int(outB[i].rounded()))))
            rgba[p + 3] = 255
        }
        guard let img = Self.makeCGImageFromRGBA(rgba, width: cw, height: ch) else { return none }
        let normBox = [
            Double(ry0) / Double(height) * 1000.0,
            Double(rx0) / Double(width) * 1000.0,
            Double(ry1) / Double(height) * 1000.0,
            Double(rx1) / Double(width) * 1000.0,
        ]
        return AnalyzedBlockAppearance(eraseMode: "patch", bgRGB: bgRGB, fgRGB: fgRGB, patchImage: img, patchBoxOverride: normBox)
    }

    func dilate(_ m: [Bool], cw: Int, ch: Int, r: Int) -> [Bool] {
        guard r > 0 else { return m }
        // Separable square dilation: rows, then columns.
        var tmp = [Bool](repeating: false, count: m.count)
        for y in 0..<ch {
            var last = -10_000
            for x in 0..<cw { if m[y * cw + x] { last = x }; if x - last <= r { tmp[y * cw + x] = true } }
            last = 10_000
            for x in stride(from: cw - 1, through: 0, by: -1) { if m[y * cw + x] { last = x }; if last - x <= r { tmp[y * cw + x] = true } }
        }
        var out = [Bool](repeating: false, count: m.count)
        for x in 0..<cw {
            var last = -10_000
            for y in 0..<ch { if tmp[y * cw + x] { last = y }; if y - last <= r { out[y * cw + x] = true } }
            last = 10_000
            for y in stride(from: ch - 1, through: 0, by: -1) { if tmp[y * cw + x] { last = y }; if last - y <= r { out[y * cw + x] = true } }
        }
        return out
    }

    /// Smooth fill from the surrounding pixels (Laplace equation, over-relaxed Gauss-Seidel): reproduces flat,
    /// tinted and graded fills without seams.
    func harmonicFill(mask: [Bool], cw: Int, ch: Int, start: [Double], r: inout [Double], g: inout [Double], b: inout [Double]) {
        var idx: [Int] = []
        for i in 0..<mask.count where mask[i] {
            idx.append(i)
            r[i] = start[0]; g[i] = start[1]; b[i] = start[2]
        }
        guard !idx.isEmpty else { return }
        let w = 1.85
        for _ in 0..<120 {
            for i in idx {
                let nr = 0.25 * (r[i - 1] + r[i + 1] + r[i - cw] + r[i + cw])
                let ng = 0.25 * (g[i - 1] + g[i + 1] + g[i - cw] + g[i + cw])
                let nb = 0.25 * (b[i - 1] + b[i + 1] + b[i - cw] + b[i + cw])
                r[i] += w * (nr - r[i]); g[i] += w * (ng - g[i]); b[i] += w * (nb - b[i])
            }
        }
    }

    func boxBlur(_ v: [Double], cw: Int, ch: Int, r: Int) -> [Double] {
        var tmp = [Double](repeating: 0, count: v.count)
        for y in 0..<ch {
            var acc = 0.0, cnt = 0
            for x in -r..<min(cw, r) where x >= 0 { acc += v[y * cw + x]; cnt += 1 }
            for x in 0..<cw {
                let add = x + r, sub = x - r - 1
                if add < cw { acc += v[y * cw + add]; cnt += 1 }
                if sub >= 0 { acc -= v[y * cw + sub]; cnt -= 1 }
                tmp[y * cw + x] = acc / Double(max(1, cnt))
            }
        }
        var out = [Double](repeating: 0, count: v.count)
        for x in 0..<cw {
            var acc = 0.0, cnt = 0
            for y in -r..<min(ch, r) where y >= 0 { acc += tmp[y * cw + x]; cnt += 1 }
            for y in 0..<ch {
                let add = y + r, sub = y - r - 1
                if add < ch { acc += tmp[add * cw + x]; cnt += 1 }
                if sub >= 0 { acc -= tmp[sub * cw + x]; cnt -= 1 }
                out[y * cw + x] = acc / Double(max(1, cnt))
            }
        }
        return out
    }

    /// Fill each erased piece with pixels copied from a nearby spot of the page with the same texture
    /// (screentone, hatching), choosing the offset whose surroundings match best, so the dots line up.
    /// Used when no inpaint model is selected. `ox`, `oy`: where the crop sits on the page.
    func copyTexture(mask: [Bool], keep: [Bool], ox: Int, oy: Int, cw: Int, ch: Int, r: inout [Double], g: inout [Double], b: inout [Double]) -> Bool {
        let n = mask.count
        @inline(__always) func pageLum(_ x: Int, _ y: Int) -> Double {
            let s = (y * width + x) * 4
            return 0.299 * Double(bytes[s]) + 0.587 * Double(bytes[s + 1]) + 0.114 * Double(bytes[s + 2])
        }
        var comp = [Int32](repeating: -1, count: n)
        var pieces: [[Int]] = []
        var stack: [Int] = []
        for s in 0..<n where mask[s] && comp[s] < 0 {
            let id = Int32(pieces.count)
            var px: [Int] = []
            comp[s] = id
            stack.append(s)
            while let cur = stack.popLast() {
                px.append(cur)
                let cy = cur / cw, cx = cur % cw
                for dy in -1...1 {
                    for dx in -1...1 {
                        let nx = cx + dx, ny = cy + dy
                        if nx < 0 || ny < 0 || nx >= cw || ny >= ch { continue }
                        let ni = ny * cw + nx
                        if mask[ni] && comp[ni] < 0 { comp[ni] = id; stack.append(ni) }
                    }
                }
            }
            pieces.append(px)
        }
        var all = true
        for px in pieces {
            var mnx = cw, mny = ch, mxx = 0, mxy = 0
            for i in px { mnx = min(mnx, i % cw); mxx = max(mxx, i % cw); mny = min(mny, i / cw); mxy = max(mxy, i / cw) }
            // Pixels 2 px outside the piece, to compare against (at most 300).
            var edge: [(Int, Int)] = []
            for i in px {
                let cy = i / cw, cx = i % cw
                for (dx, dy) in [(2, 0), (-2, 0), (0, 2), (0, -2)] {
                    let nx = cx + dx, ny = cy + dy
                    if nx < 0 || ny < 0 || nx >= cw || ny >= ch { continue }
                    let ni = ny * cw + nx
                    if !mask[ni] && !keep[ni] { edge.append((nx + ox, ny + oy)) }
                }
            }
            if edge.count > 300 { edge = stride(from: 0, to: edge.count, by: edge.count / 300 + 1).map { edge[$0] } }
            let edgeLum = edge.map { pageLum($0.0, $0.1) }
            let reach = max(mxx - mnx, mxy - mny) + 24
            let step = reach > 90 ? 2 : 1
            var best: (Int, Int)? = nil
            var bestCost = Double.infinity
            for dy in stride(from: -reach, through: reach, by: step) {
                for dx in stride(from: -reach, through: reach, by: step) where abs(dx) + abs(dy) >= 3 {
                    if ox + mnx + dx < 0 || oy + mny + dy < 0 || ox + mxx + dx >= width || oy + mxy + dy >= height { continue }
                    var ok = true
                    for i in px {
                        let sx = i % cw + dx, sy = i / cw + dy
                        if sx >= 0 && sy >= 0 && sx < cw && sy < ch {
                            let j = sy * cw + sx
                            if mask[j] || keep[j] { ok = false; break }
                        }
                    }
                    if !ok { continue }
                    var cost = 0.0
                    for (k, e) in edge.enumerated() {
                        let x = e.0 + dx, y = e.1 + dy
                        if x < 0 || y < 0 || x >= width || y >= height { cost += 65_025; continue }
                        let d = edgeLum[k] - pageLum(x, y)
                        cost += d * d
                        if cost >= bestCost { break }
                    }
                    if cost < bestCost { bestCost = cost; best = (dx, dy) }
                }
            }
            guard let (dx, dy) = best else { all = false; continue }
            for i in px {
                let x = ox + i % cw + dx, y = oy + i / cw + dy
                let s = (y * width + x) * 4
                r[i] = Double(bytes[s]); g[i] = Double(bytes[s + 1]); b[i] = Double(bytes[s + 2])
            }
        }
        return all
    }

    static func makeCGImageFromRGBA(_ rgba: [UInt8], width: Int, height: Int) -> CGImage? {
        let data = Data(rgba) as CFData
        let cs = CGColorSpaceCreateDeviceRGB()
        return CGDataProvider(data: data).flatMap { provider in
            CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: cs,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
            )
        }
    }
}

// MARK: - Block Typesetting & Drawing

struct PreparedTextDraw {
    let block: TranslatedBlockJSON
    let textRect: CGRect
    let fgColor: CGColor
    let isBubble: Bool
    let isVertical: Bool
    let isSideNoteSFX: Bool
    let isHaloSFX: Bool
}

func computeInscribedBubbleRect(rawRect: CGRect, bubbleBox: [Double]?, pageRect: CGRect) -> CGRect {
    guard let bb = bubbleBox, bb.count == 4 else {
        return rawRect
    }
    let outer = pdfBox(from: bb, pageRect: pageRect)
    let safeOuter = outer.insetBy(dx: outer.width * 0.10, dy: outer.height * 0.08)
    let inter = safeOuter.intersection(rawRect.insetBy(dx: -outer.width * 0.10, dy: -outer.height * 0.10))
    if !inter.isNull && inter.width >= 16 && inter.height >= 14 {
        return inter
    }
    return safeOuter.width >= 16 && safeOuter.height >= 14 ? safeOuter : rawRect
}

func computeSideNoteRect(sfxRect: CGRect, pageRect: CGRect) -> CGRect {
    let noteW = max(56.0, min(115.0, max(sfxRect.width * 0.85, 72.0)))
    let noteH = max(24.0, min(68.0, max(sfxRect.height * 0.48, 28.0)))
    let margin: CGFloat = 4.0

    // Prefer right side of SFX; if near right edge, put left; else below
    var x = sfxRect.maxX + 4.0
    var y = sfxRect.midY - noteH * 0.5
    if x + noteW > pageRect.maxX - margin {
        x = sfxRect.minX - noteW - 4.0
    }
    if x < pageRect.minX + margin {
        x = min(pageRect.maxX - noteW - margin, max(pageRect.minX + margin, sfxRect.midX - noteW * 0.5))
        y = max(pageRect.minY + margin, sfxRect.minY - noteH - 2.0)
    }
    y = min(pageRect.maxY - noteH - margin, max(pageRect.minY + margin, y))
    return CGRect(x: x, y: y, width: noteW, height: noteH)
}

func prepareAndDrawErasures(
    _ blocks: [TranslatedBlockJSON],
    pageRect: CGRect,
    verticalEnabled: Bool,
    lamaInpainter: (any ImageInpainter)?,
    in ctx: CGContext,
    canvasProvider: () -> BitmapCanvas?
) -> [PreparedTextDraw] {
    var cachedCanvas: BitmapCanvas?? = nil
    func getCanvas() -> BitmapCanvas? {
        if let existing = cachedCanvas { return existing }
        let rendered = canvasProvider()
        cachedCanvas = .some(rendered)
        return rendered
    }

    var textDraws: [PreparedTextDraw] = []

    for block in blocks {
        let translated = block.translated_text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translated.isEmpty else { continue }

        let rawRect = pdfBox(from: block.bbox, pageRect: pageRect)
        let padX: CGFloat = min(4.0, rawRect.width * 0.05)
        let padY: CGFloat = min(3.0, rawRect.height * 0.05)
        let eraseRect = rawRect.insetBy(dx: -padX, dy: -padY).intersection(pageRect)
        guard eraseRect.width > 4, eraseRect.height > 4 else { continue }

        let regionType = (block.region_type ?? "").lowercased()
        let sfxMode = (block.sfx_mode ?? "side_note").lowercased()
        let isSFX = regionType == "sfx" || (block.tone ?? "").lowercased() == "sfx"
        let isSideNoteSFX = isSFX && (sfxMode == "side_note" || block.erase_mode == "none")

        if isSFX && sfxMode == "skip" {
            continue
        }

        if isSideNoteSFX {
            // Preserve original hand-drawn SFX! No erasure — queue halo side-note.
            let noteRect = computeSideNoteRect(sfxRect: rawRect, pageRect: pageRect)
            textDraws.append(PreparedTextDraw(
                block: block,
                textRect: noteRect,
                fgColor: CGColor(red: 0.10, green: 0.10, blue: 0.14, alpha: 1.0),
                isBubble: false,
                isVertical: false,
                isSideNoteSFX: true,
                isHaloSFX: true
            ))
            continue
        }

        let mode: String
        let bgRGB: [Double]?
        let fgRGB: [Double]?
        var patchCGImage: CGImage? = nil
        var patchBoxRect = eraseRect

        let isBubble = (block.is_bubble ?? false) || regionType == "bubble"

        if (block.erase_mode == nil || block.erase_mode == "auto" || block.erase_mode == "inpaint" || block.bg_rgb == nil),
           let canvas = getCanvas() {
            let analyzed = canvas.eraseText(
                textBox: block.bbox,
                bubbleBox: isBubble ? block.bubble_bbox : nil,
                isSoundEffect: isSFX,
                inpainter: lamaInpainter,
                letterMask: block.erase_mask
            )
            if isSFX && analyzed.eraseMode == "none" {
                // Nothing could be erased cleanly: keep the original lettering and put the translation beside it.
                textDraws.append(PreparedTextDraw(
                    block: block,
                    textRect: computeSideNoteRect(sfxRect: rawRect, pageRect: pageRect),
                    fgColor: CGColor(red: 0.10, green: 0.10, blue: 0.14, alpha: 1.0),
                    isBubble: false,
                    isVertical: false,
                    isSideNoteSFX: true,
                    isHaloSFX: true
                ))
                continue
            }
            mode = analyzed.eraseMode
            bgRGB = analyzed.bgRGB
            fgRGB = analyzed.fgRGB
            patchCGImage = analyzed.patchImage
            if let overrideBox = analyzed.patchBoxOverride {
                patchBoxRect = pdfBox(from: overrideBox, pageRect: pageRect)
            }
        } else {
            mode = block.erase_mode ?? "fill"
            bgRGB = block.bg_rgb
            fgRGB = block.fg_rgb
            if mode == "patch",
               let patchPath = block.patch_path,
               let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: patchPath) as CFURL, nil) {
                patchCGImage = CGImageSourceCreateImageAtIndex(src, 0, nil)
            }
        }

        // Erase background onto current ctx (pixel-accurate patch needs zero rounded-corner clipping)
        if mode == "patch", let patchImg = patchCGImage {
            ctx.saveGState()
            ctx.draw(patchImg, in: patchBoxRect)
            ctx.restoreGState()
        } else if mode != "none" {
            let bgColor = cgColorFromRGB(bgRGB, defaultVals: (1.0, 1.0, 1.0))
            ctx.saveGState()
            ctx.setFillColor(bgColor)
            let radius = min(6.0, min(eraseRect.width, eraseRect.height) * 0.16)
            let fillPath = CGPath(roundedRect: eraseRect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(fillPath)
            ctx.fillPath()
            ctx.restoreGState()
        }

        let safeRect: CGRect
        if isBubble {
            safeRect = computeInscribedBubbleRect(rawRect: rawRect, bubbleBox: block.bubble_bbox, pageRect: pageRect)
                .insetBy(dx: 1.5, dy: 1.5)
        } else {
            safeRect = eraseRect.insetBy(dx: 1.5, dy: 1.5)
        }
        guard safeRect.width > 4, safeRect.height > 4 else { continue }

        let aspect = safeRect.height / max(1.0, safeRect.width)
        let shouldVertical: Bool
        if let v = block.vertical_text {
            shouldVertical = v && containsCJK(translated)
        } else {
            shouldVertical = verticalEnabled && isBubble && aspect >= 1.85 && safeRect.width < 115.0 && containsCJK(translated)
        }

        var fgColor = cgColorFromRGB(fgRGB, defaultVals: (0.08, 0.08, 0.10))
        if (block.tone ?? "").lowercased() == "whisper" {
            fgColor = CGColor(red: 0.16, green: 0.17, blue: 0.21, alpha: 1.0)
        }

        textDraws.append(PreparedTextDraw(
            block: block,
            textRect: safeRect,
            fgColor: fgColor,
            isBubble: isBubble,
            isVertical: shouldVertical,
            isSideNoteSFX: false,
            isHaloSFX: isSFX && sfxMode == "replace"
        ))
    }

    return textDraws
}

func drawPreparedTexts(_ items: [PreparedTextDraw], pageRect: CGRect, in ctx: CGContext) {
    for item in items {
        let translated = item.block.translated_text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !translated.isEmpty else { continue }
        let textRect = item.textRect
        guard textRect.width > 4, textRect.height > 4 else { continue }

        let tone = item.block.tone
        let isShout = (tone ?? "").lowercased() == "shout"

        if item.isVertical {
            // Native right-to-left vertical CoreText typesetting
            let minSize: CGFloat = 6.0
            let maxSize: CGFloat = min(isShout ? 26.0 : 21.0, max(9.0, textRect.width * 0.55))
            var low = minSize
            var high = maxSize
            var bestSize = minSize
            let frameAttrs: [CFString: Any] = [
                kCTFrameProgressionAttributeName: NSNumber(value: CTFrameProgression.rightToLeft.rawValue),
            ]
            let framePath = CGPath(rect: textRect, transform: nil)

            for _ in 0..<8 {
                let mid = (low + high) * 0.5
                guard let attr = makeStyledText(
                    translated, fontSize: mid, fgColor: item.fgColor,
                    centered: true, vertical: true, tone: tone
                ) else { break }
                let fs = CTFramesetterCreateWithAttributedString(attr)
                let frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), framePath, frameAttrs as CFDictionary)
                let visibleLen = CTFrameGetVisibleStringRange(frame).length
                if visibleLen >= CFAttributedStringGetLength(attr) {
                    bestSize = mid
                    low = mid
                } else {
                    high = mid
                }
            }

            guard let finalAttr = makeStyledText(
                translated, fontSize: bestSize, fgColor: item.fgColor,
                centered: true, vertical: true, tone: tone
            ) else { continue }
            let fs = CTFramesetterCreateWithAttributedString(finalAttr)
            let frame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), framePath, frameAttrs as CFDictionary)

            ctx.saveGState()
            ctx.clip(to: textRect)
            ctx.textMatrix = .identity
            CTFrameDraw(frame, ctx)
            ctx.restoreGState()
            continue
        }

        // Horizontal (wrapped, centered for bubbles, strict clip inside textRect — never bleed outside bubble)
        let minSize: CGFloat = item.isSideNoteSFX ? 6.0 : 4.5
        let maxSize: CGFloat = item.isSideNoteSFX
            ? 12.5
            : min(isShout ? 26.0 : 21.0, max(7.5, textRect.height * 0.44))

        var low = minSize
        var high = maxSize
        var bestSize = minSize
        for _ in 0..<9 {
            let mid = (low + high) * 0.5
            guard let attr = makeStyledText(
                translated, fontSize: mid, fgColor: item.fgColor,
                centered: item.isBubble || item.isSideNoteSFX, vertical: false, tone: tone
            ) else { break }
            let fs = CTFramesetterCreateWithAttributedString(attr)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                fs, CFRangeMake(0, 0), nil,
                CGSize(width: textRect.width, height: CGFloat.greatestFiniteMagnitude), nil
            )
            if suggested.height <= textRect.height * 0.96 && suggested.width <= textRect.width * 1.00 {
                bestSize = mid
                low = mid
            } else {
                high = mid
            }
        }

        guard let fillAttr = makeStyledText(
            translated, fontSize: bestSize, fgColor: item.fgColor,
            centered: item.isBubble || item.isSideNoteSFX, vertical: false, tone: tone
        ) else { continue }
        let fs = CTFramesetterCreateWithAttributedString(fillAttr)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
            fs, CFRangeMake(0, 0), nil,
            CGSize(width: textRect.width, height: CGFloat.greatestFiniteMagnitude), nil
        )

        var drawRect = textRect
        if suggested.height < textRect.height {
            let vInset = (textRect.height - suggested.height) * 0.5
            drawRect = CGRect(x: textRect.minX, y: textRect.minY + vInset, width: textRect.width, height: min(textRect.height, suggested.height + 2.0))
        }

        let framePath = CGPath(rect: drawRect, transform: nil)
        if item.isHaloSFX,
           let haloAttr = makeStyledText(
               translated,
               fontSize: bestSize,
               fgColor: item.fgColor,
               centered: item.isBubble || item.isSideNoteSFX,
               vertical: false,
               tone: "sfx",
               strokeWidthPercent: 9.0,
               strokeColor: CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96)
           ) {
            let haloFS = CTFramesetterCreateWithAttributedString(haloAttr)
            let haloFrame = CTFramesetterCreateFrame(haloFS, CFRangeMake(0, 0), framePath, nil)
            ctx.saveGState()
            ctx.clip(to: textRect)
            ctx.textMatrix = .identity
            CTFrameDraw(haloFrame, ctx)
            ctx.restoreGState()
        }

        let fillFrame = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), framePath, nil)
        ctx.saveGState()
        ctx.clip(to: textRect)
        ctx.textMatrix = .identity
        CTFrameDraw(fillFrame, ctx)
        ctx.restoreGState()
    }
}

// MARK: - JPEG Compression & Page Snapshot Helpers

func encodeJPEGImage(_ cgImage: CGImage, quality: Double) -> CGImage? {
    let mutableData = CFDataCreateMutable(kCFAllocatorDefault, 0)!
    guard let dest = CGImageDestinationCreateWithData(mutableData, "public.jpeg" as CFString, 1, nil) else {
        return nil
    }
    let opts = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
    CGImageDestinationAddImage(dest, cgImage, opts)
    guard CGImageDestinationFinalize(dest),
          let provider = CGDataProvider(data: mutableData) else {
        return nil
    }
    return CGImage(
        jpegDataProviderSource: provider,
        decode: nil,
        shouldInterpolate: true,
        intent: .defaultIntent
    )
}

func writeJPEGFile(_ cgImage: CGImage, to url: URL, quality: Double = 0.88) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
        throw NSError(domain: "translated-pdf", code: 8, userInfo: [NSLocalizedDescriptionKey: "无法写出 JPEG: \(url.path)"])
    }
    let opts = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
    CGImageDestinationAddImage(dest, cgImage, opts)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "translated-pdf", code: 9, userInfo: [NSLocalizedDescriptionKey: "JPEG 编码失败: \(url.path)"])
    }
}

func renderCompositeBitmap(
    box: CGRect,
    maxSide: CGFloat,
    drawBackground: (CGContext) -> Void,
    blocks: [TranslatedBlockJSON],
    verticalEnabled: Bool,
    lamaInpainter: (any ImageInpainter)?,
    canvasProvider: () -> BitmapCanvas?,
    includeText: Bool
) -> (image: CGImage, texts: [PreparedTextDraw])? {
    let longest = max(box.width, box.height)
    guard longest > 1 else { return nil }
    let scale = min(2.4, max(0.8, maxSide / longest))
    let w = max(16, Int((box.width * scale).rounded()))
    let h = max(16, Int((box.height * scale).rounded()))
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let bctx = CGContext(
        data: nil,
        width: w,
        height: h,
        bitsPerComponent: 8,
        bytesPerRow: w * 4,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }

    bctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    bctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    bctx.saveGState()
    bctx.scaleBy(x: scale, y: scale)
    bctx.translateBy(x: -box.origin.x, y: -box.origin.y)
    drawBackground(bctx)
    let texts = prepareAndDrawErasures(
        blocks,
        pageRect: box,
        verticalEnabled: verticalEnabled,
        lamaInpainter: lamaInpainter,
        in: bctx,
        canvasProvider: canvasProvider
    )
    if includeText {
        drawPreparedTexts(texts, pageRect: box, in: bctx)
    }
    bctx.restoreGState()

    guard let img = bctx.makeImage() else { return nil }
    return (img, texts)
}

func buildTranslatedPDF(options: CLIOptions) throws {
    let sourceURL = options.sourceURL
    let jsonURL = options.jsonURL
    let outputURL = options.outputURL

    let jsonData = try Data(contentsOf: jsonURL)
    let docJSON = try JSONDecoder().decode(TranslatedDocumentJSON.self, from: jsonData)
    let verticalEnabled = docJSON.vertical_typesetting ?? true
    let lamaInpainter = makeInpainter(options)
    let ext = sourceURL.pathExtension.lowercased()

    let fm = FileManager.default
    try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if let pagesDir = options.renderPagesDir {
        try fm.createDirectory(at: pagesDir, withIntermediateDirectories: true)
    }

    let tmpOut = outputURL.deletingLastPathComponent()
        .appendingPathComponent(".localocr_\(UUID().uuidString).tmp")
    defer { try? fm.removeItem(at: tmpOut) }

    var pagesByNumber: [Int: [TranslatedBlockJSON]] = [:]
    for p in docJSON.pages {
        pagesByNumber[p.page] = p.blocks
    }

    if ext == "pdf" {
        guard let pdfDoc = PDFDocument(url: sourceURL), pdfDoc.pageCount > 0 else {
            throw NSError(domain: "translated-pdf", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开源 PDF: \(sourceURL.path)"])
        }
        var mediaBox = pdfDoc.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(tmpOut as CFURL, mediaBox: &mediaBox, nil) else {
            let errStr = String(cString: strerror(errno))
            let nameBytes = outputURL.lastPathComponent.utf8.count
            throw NSError(domain: "translated-pdf", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法创建输出 PDF 上下文 (errno=\(errno): \(errStr), outBytes=\(nameBytes))"])
        }

        if options.workers >= 2, options.computeDevice != "cpu", let jpegQuality = options.compressJPEG, pdfDoc.pageCount >= 4 {
            // An ONNX server is shared (it serialises requests); a CoreML model gets one instance per worker.
            let workerInpainters: [(any ImageInpainter)?] = [
                lamaInpainter,
                lamaInpainter is OnnxServerInpainter ? lamaInpainter : makeInpainter(options),
            ]
            struct ChunkJob {
                let pageIdx: Int
                let box: CGRect
                let bgImage: CGImage
                let blocks: [TranslatedBlockJSON]
            }
            struct ChunkResult {
                let jpegBG: CGImage?
                let texts: [PreparedTextDraw]
                let flatJPEG: CGImage?
            }

            let chunkSize = 4
            let workerQueue = DispatchQueue(label: "localocr.translated_pdf.workers", qos: .userInitiated, attributes: .concurrent)

            for chunkStart in stride(from: 0, to: pdfDoc.pageCount, by: chunkSize) {
                let chunkEnd = min(pdfDoc.pageCount, chunkStart + chunkSize)
                var jobs: [ChunkJob?] = [ChunkJob?](repeating: nil, count: chunkEnd - chunkStart)
                for offset in 0..<(chunkEnd - chunkStart) {
                    autoreleasepool {
                        let pageIdx = chunkStart + offset
                        guard let page = pdfDoc.page(at: pageIdx) else { return }
                        let box = page.bounds(for: .mediaBox)
                        let longest = max(box.width, box.height)
                        guard longest > 1 else { return }
                        let scale = min(2.4, max(0.8, 1650.0 / longest))
                        let w = max(16, Int((box.width * scale).rounded()))
                        let h = max(16, Int((box.height * scale).rounded()))
                        let cs = CGColorSpaceCreateDeviceRGB()
                        guard let bctx = CGContext(
                            data: nil,
                            width: w,
                            height: h,
                            bitsPerComponent: 8,
                            bytesPerRow: w * 4,
                            space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                        ) else { return }
                        bctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
                        bctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                        bctx.saveGState()
                        bctx.scaleBy(x: scale, y: scale)
                        bctx.translateBy(x: -box.origin.x, y: -box.origin.y)
                        page.draw(with: .mediaBox, to: bctx)
                        bctx.restoreGState()
                        guard let bgCG = bctx.makeImage() else { return }
                        let blocks = pagesByNumber[pageIdx + 1] ?? []
                        jobs[offset] = ChunkJob(pageIdx: pageIdx, box: box, bgImage: bgCG, blocks: blocks)
                    }
                }

                let resultsLock = NSLock()
                var results = [ChunkResult?](repeating: nil, count: jobs.count)
                let group = DispatchGroup()
                let nextIdxLock = NSLock()
                var nextOffset = 0

                for wIdx in 0..<2 {
                    group.enter()
                    let workerLaMa = workerInpainters[wIdx]
                    workerQueue.async {
                        defer { group.leave() }
                        while true {
                            nextIdxLock.lock()
                            let myOffset = nextOffset
                            if myOffset < jobs.count {
                                nextOffset += 1
                            }
                            nextIdxLock.unlock()
                            if myOffset >= jobs.count { break }
                            guard let job = jobs[myOffset] else { continue }
                            autoreleasepool {
                                if let comp = renderCompositeBitmap(
                                    box: job.box,
                                    maxSide: 1650.0,
                                    drawBackground: { bctx in bctx.draw(job.bgImage, in: job.box) },
                                    blocks: job.blocks,
                                    verticalEnabled: verticalEnabled,
                                    lamaInpainter: workerLaMa,
                                    canvasProvider: { BitmapCanvas.render(cgImage: job.bgImage) },
                                    includeText: false
                                ),
                                   let jpegBG = encodeJPEGImage(comp.image, quality: jpegQuality) {
                                    var flatImg: CGImage? = nil
                                    if options.renderPagesDir != nil,
                                       let flat = renderCompositeBitmap(
                                           box: job.box,
                                           maxSide: 1800.0,
                                           drawBackground: { bctx in bctx.draw(job.bgImage, in: job.box) },
                                           blocks: job.blocks,
                                           verticalEnabled: verticalEnabled,
                                           lamaInpainter: workerLaMa,
                                           canvasProvider: { BitmapCanvas.render(cgImage: job.bgImage) },
                                           includeText: true
                                       ) {
                                        flatImg = flat.image
                                    }
                                    resultsLock.lock()
                                    results[myOffset] = ChunkResult(jpegBG: jpegBG, texts: comp.texts, flatJPEG: flatImg)
                                    resultsLock.unlock()
                                }
                            }
                        }
                    }
                }
                group.wait()

                for offset in 0..<jobs.count {
                    try autoreleasepool {
                        guard let job = jobs[offset] else { return }
                        var box = job.box
                        let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
                        ctx.beginPDFPage(pageInfo as CFDictionary)
                        if let res = results[offset], let jpegBG = res.jpegBG {
                            ctx.draw(jpegBG, in: box)
                            drawPreparedTexts(res.texts, pageRect: box, in: ctx)
                        } else {
                            ctx.draw(job.bgImage, in: box)
                        }
                        ctx.endPDFPage()

                        if let pagesDir = options.renderPagesDir, let flat = results[offset]?.flatJPEG {
                            let jpgURL = pagesDir.appendingPathComponent(String(format: "page_%04d.jpg", job.pageIdx + 1))
                            try writeJPEGFile(flat, to: jpgURL, quality: 0.88)
                        }
                    }
                }
            }
        } else {
            for pageIdx in 0..<pdfDoc.pageCount {
            try autoreleasepool {
                guard let page = pdfDoc.page(at: pageIdx) else { return }
                var box = page.bounds(for: .mediaBox)
                let blocks = pagesByNumber[pageIdx + 1] ?? []
                let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
                ctx.beginPDFPage(pageInfo as CFDictionary)

                if let jpegQuality = options.compressJPEG {
                    // Render background + erasures offscreen -> compress once as JPEG /DCTDecode stream -> overlay vector CoreText
                    if let comp = renderCompositeBitmap(
                        box: box,
                        maxSide: 1650.0,
                        drawBackground: { bctx in page.draw(with: .mediaBox, to: bctx) },
                        blocks: blocks,
                        verticalEnabled: verticalEnabled,
                        lamaInpainter: lamaInpainter,
                        canvasProvider: { BitmapCanvas.render(pdfPage: page) },
                        includeText: false
                    ),
                       let jpegCG = encodeJPEGImage(comp.image, quality: jpegQuality) {
                        ctx.draw(jpegCG, in: box)
                        drawPreparedTexts(comp.texts, pageRect: box, in: ctx)
                    } else {
                        ctx.saveGState()
                        page.draw(with: .mediaBox, to: ctx)
                        ctx.restoreGState()
                        let texts = prepareAndDrawErasures(
                            blocks, pageRect: box, verticalEnabled: verticalEnabled,
                            lamaInpainter: lamaInpainter, in: ctx
                        ) { BitmapCanvas.render(pdfPage: page) }
                        drawPreparedTexts(texts, pageRect: box, in: ctx)
                    }
                } else {
                    ctx.saveGState()
                    page.draw(with: .mediaBox, to: ctx)
                    ctx.restoreGState()
                    if !blocks.isEmpty {
                        let texts = prepareAndDrawErasures(
                            blocks, pageRect: box, verticalEnabled: verticalEnabled,
                            lamaInpainter: lamaInpainter, in: ctx
                        ) { BitmapCanvas.render(pdfPage: page) }
                        drawPreparedTexts(texts, pageRect: box, in: ctx)
                    }
                }
                ctx.endPDFPage()

                if let pagesDir = options.renderPagesDir,
                   let flat = renderCompositeBitmap(
                       box: box,
                       maxSide: 1800.0,
                       drawBackground: { bctx in page.draw(with: .mediaBox, to: bctx) },
                       blocks: blocks,
                       verticalEnabled: verticalEnabled,
                       lamaInpainter: lamaInpainter,
                       canvasProvider: { BitmapCanvas.render(pdfPage: page) },
                       includeText: true
                   ) {
                    let jpgURL = pagesDir.appendingPathComponent(String(format: "page_%04d.jpg", pageIdx + 1))
                    try writeJPEGFile(flat.image, to: jpgURL, quality: 0.88)
                }
            }
        }
        }
        ctx.closePDF()
    } else {
        guard let imgSrc = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(imgSrc, 0, nil) else {
            throw NSError(domain: "translated-pdf", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法读取源图片: \(sourceURL.path)"])
        }

        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        let scale: CGFloat = w > 1200 ? 0.5 : 1.0
        var box = CGRect(x: 0, y: 0, width: max(1, w * scale), height: max(1, h * scale))
        guard let ctx = CGContext(tmpOut as CFURL, mediaBox: &box, nil) else {
            let errStr = String(cString: strerror(errno))
            let nameBytes = outputURL.lastPathComponent.utf8.count
            throw NSError(domain: "translated-pdf", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法创建图片 PDF 上下文 (errno=\(errno): \(errStr), outBytes=\(nameBytes))"])
        }

        let blocks = pagesByNumber[1] ?? docJSON.pages.first?.blocks ?? []
        let pageInfo: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)]
        ctx.beginPDFPage(pageInfo as CFDictionary)

        if let jpegQuality = options.compressJPEG,
           let comp = renderCompositeBitmap(
               box: box,
               maxSide: 1650.0,
               drawBackground: { bctx in bctx.draw(cgImage, in: box) },
               blocks: blocks,
               verticalEnabled: verticalEnabled,
               lamaInpainter: lamaInpainter,
               canvasProvider: { BitmapCanvas.render(cgImage: cgImage) },
               includeText: false
           ),
           let jpegCG = encodeJPEGImage(comp.image, quality: jpegQuality) {
            ctx.draw(jpegCG, in: box)
            drawPreparedTexts(comp.texts, pageRect: box, in: ctx)
        } else {
            ctx.draw(cgImage, in: box)
            let texts = prepareAndDrawErasures(
                blocks, pageRect: box, verticalEnabled: verticalEnabled,
                lamaInpainter: lamaInpainter, in: ctx
            ) { BitmapCanvas.render(cgImage: cgImage) }
            drawPreparedTexts(texts, pageRect: box, in: ctx)
        }
        ctx.endPDFPage()
        ctx.closePDF()

        if let pagesDir = options.renderPagesDir,
           let flat = renderCompositeBitmap(
               box: box,
               maxSide: 1800.0,
               drawBackground: { bctx in bctx.draw(cgImage, in: box) },
               blocks: blocks,
               verticalEnabled: verticalEnabled,
               lamaInpainter: lamaInpainter,
               canvasProvider: { BitmapCanvas.render(cgImage: cgImage) },
               includeText: true
           ) {
            let jpgURL = pagesDir.appendingPathComponent("page_0001.jpg")
            try writeJPEGFile(flat.image, to: jpgURL, quality: 0.88)
        }
    }

    if fm.fileExists(atPath: outputURL.path) {
        try fm.removeItem(at: outputURL)
    }
    try fm.moveItem(at: tmpOut, to: outputURL)
}

guard let opts = parseCLIOptions() else {
    fputs("Usage: translated-pdf <source_pdf_or_image> <translation_layout_json> <output_pdf_path> [--lama-model <path> [--inpaint-python <python> --inpaint-script <onnx_inpaint.py>]] [--compress-jpeg <q>] [--render-pages-dir <dir>] [--compute-device <auto|cpu>] [--workers <1|2>]\n", stderr)
    exit(1)
}

do {
    try buildTranslatedPDF(options: opts)
} catch {
    fputs("Error: \(error.localizedDescription)\n", stderr)
    exit(2)
}
