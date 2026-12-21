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

    func analyzeAndClean(
        bbox: [Double],
        forceInpaint: Bool = false,
        isBubble: Bool = false,
        lamaInpainter: (any ImageInpainter)? = nil
    ) -> AnalyzedBlockAppearance {
        let y0 = bbox.count > 0 ? max(0.0, min(1000.0, bbox[0])) : 0.0
        let x0 = bbox.count > 1 ? max(0.0, min(1000.0, bbox[1])) : 0.0
        let y1 = bbox.count > 2 ? max(0.0, min(1000.0, bbox[2])) : 1000.0
        let x1 = bbox.count > 3 ? max(0.0, min(1000.0, bbox[3])) : 1000.0

        let px0 = max(0, min(width - 2, Int((x0 / 1000.0 * Double(width)).rounded())))
        let py0 = max(0, min(height - 2, Int((y0 / 1000.0 * Double(height)).rounded())))
        let px1 = max(px0 + 2, min(width, Int((x1 / 1000.0 * Double(width)).rounded())))
        let py1 = max(py0 + 2, min(height, Int((y1 / 1000.0 * Double(height)).rounded())))

        let pad = 6
        let rx0 = max(0, px0 - pad)
        let ry0 = max(0, py0 - pad)
        let rx1 = min(width, px1 + pad)
        let ry1 = min(height, py1 + pad)
        let cw = rx1 - rx0
        let ch = ry1 - ry0
        guard cw >= 4, ch >= 4 else {
            return AnalyzedBlockAppearance(eraseMode: "fill", bgRGB: [1, 1, 1], fgRGB: [0.08, 0.08, 0.10], patchImage: nil, patchBoxOverride: nil)
        }

        let count = cw * ch
        var cropR = [Double](repeating: 0, count: count)
        var cropG = [Double](repeating: 0, count: count)
        var cropB = [Double](repeating: 0, count: count)
        var pxLums = [Double]()
        pxLums.reserveCapacity(count)
        var brightR: [UInt8] = []
        var brightG: [UInt8] = []
        var brightB: [UInt8] = []
        brightR.reserveCapacity(count)
        brightG.reserveCapacity(count)
        brightB.reserveCapacity(count)

        let useInteriorSample = isBubble && cw >= 10 && ch >= 10
        let ix0 = useInteriorSample ? (cw / 5) : 0
        let ix1 = useInteriorSample ? (cw * 4 / 5) : cw
        let iy0 = useInteriorSample ? (ch / 5) : 0
        let iy1 = useInteriorSample ? (ch * 4 / 5) : ch

        var fullBrightR: [UInt8] = []
        var fullBrightG: [UInt8] = []
        var fullBrightB: [UInt8] = []
        fullBrightR.reserveCapacity(count)
        fullBrightG.reserveCapacity(count)
        fullBrightB.reserveCapacity(count)

        for y in 0..<ch {
            let srcRow = (ry0 + y) * width
            let dstRow = y * cw
            let inInteriorY = (y >= iy0 && y < iy1)
            for x in 0..<cw {
                let sIdx = (srcRow + rx0 + x) * 4
                let r = bytes[sIdx]
                let g = bytes[sIdx + 1]
                let b = bytes[sIdx + 2]
                let dIdx = dstRow + x
                cropR[dIdx] = Double(r)
                cropG[dIdx] = Double(g)
                cropB[dIdx] = Double(b)
                let lumPx = (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) / 255.0
                pxLums.append(lumPx)
                fullBrightR.append(r)
                fullBrightG.append(g)
                fullBrightB.append(b)
                if inInteriorY && x >= ix0 && x < ix1 {
                    brightR.append(r)
                    brightG.append(g)
                    brightB.append(b)
                }
            }
        }
        if brightR.count < 16 {
            brightR = fullBrightR
            brightG = fullBrightG
            brightB = fullBrightB
        }

        let sampleCount = brightR.count
        var sortedR = brightR.sorted()
        var sortedG = brightG.sorted()
        var sortedB = brightB.sorted()
        let p85Idx = min(sampleCount - 1, Int(Double(sampleCount) * 0.85))
        let medR = Double(sortedR[p85Idx])
        let medG = Double(sortedG[p85Idx])
        let medB = Double(sortedB[p85Idx])
        sortedR.removeAll(); sortedG.removeAll(); sortedB.removeAll()
        fullBrightR.removeAll(); fullBrightG.removeAll(); fullBrightB.removeAll()

        let bgR = medR / 255.0
        let bgG = medG / 255.0
        let bgB = medB / 255.0
        let lum = 0.299 * bgR + 0.587 * bgG + 0.114 * bgB
        let fgRGB: [Double] = lum > 0.45 ? [0.08, 0.08, 0.10] : [0.98, 0.98, 0.99]

        // Measure non-ink background variance (ignoring dark letters/borders & oval corner margins for bubbles)
        var nonInkLums: [Double] = []
        nonInkLums.reserveCapacity(sampleCount)
        if useInteriorSample {
            for y in iy0..<iy1 {
                let row = y * cw
                for x in ix0..<ix1 {
                    let lp = pxLums[row + x]
                    if lp >= lum - 0.16 {
                        nonInkLums.append(lp * 255.0)
                    }
                }
            }
        }
        if nonInkLums.count < 8 {
            nonInkLums.removeAll(keepingCapacity: true)
            for lp in pxLums where lp >= lum - 0.16 {
                nonInkLums.append(lp * 255.0)
            }
        }
        let nonInkStd: Double
        if nonInkLums.count >= 8 {
            let meanL = nonInkLums.reduce(0.0, +) / Double(nonInkLums.count)
            let varL = nonInkLums.reduce(0.0) { $0 + ($1 - meanL) * ($1 - meanL) } / Double(nonInkLums.count)
            nonInkStd = sqrt(varL)
        } else {
            nonInkStd = 35.0
        }

        // Border-connected ink BFS (strict dark outline threshold so faint JPEG halos don't bridge text to borders)
        var isDarkInk = [Bool](repeating: false, count: count)
        var isSolidDarkBorder = [Bool](repeating: false, count: count)
        let borderLumCutoff = min(0.55, lum - 0.30)
        for i in 0..<count {
            let dr = cropR[i] - medR
            let dg = cropG[i] - medG
            let db = cropB[i] - medB
            if (dr * dr + dg * dg + db * db > 1024.0) || (pxLums[i] < lum - 0.15) {
                isDarkInk[i] = true
            }
            if pxLums[i] < borderLumCutoff {
                isSolidDarkBorder[i] = true
            }
        }

        var protectedBorder = [Bool](repeating: false, count: count)
        var queue = [Int]()
        queue.reserveCapacity(cw * 4 + ch * 4)
        for y in 0..<ch {
            for x in 0..<cw {
                if x >= 2 && x < cw - 2 && y >= 2 && y < ch - 2 { continue }
                let idx = y * cw + x
                if isSolidDarkBorder[idx] && !protectedBorder[idx] {
                    protectedBorder[idx] = true
                    queue.append(idx)
                }
            }
        }
        var qHead = 0
        while qHead < queue.count {
            let cur = queue[qHead]
            qHead += 1
            let cy = cur / cw
            let cx = cur % cw
            for dy in -1...1 {
                let ny = cy + dy
                if ny < 0 || ny >= ch { continue }
                for dx in -1...1 {
                    let nx = cx + dx
                    if nx < 0 || nx >= cw { continue }
                    let nIdx = ny * cw + nx
                    if isSolidDarkBorder[nIdx] && !protectedBorder[nIdx] {
                        protectedBorder[nIdx] = true
                        queue.append(nIdx)
                    }
                }
            }
        }

        var interiorInk = [Bool](repeating: false, count: count)
        var anyInteriorInk = false
        for y in 2..<(ch - 2) {
            for x in 2..<(cw - 2) {
                let idx = y * cw + x
                if isDarkInk[idx] && !protectedBorder[idx] {
                    interiorInk[idx] = true
                    anyInteriorInk = true
                }
            }
        }

        let normPatchBox = [
            Double(ry0) / Double(height) * 1000.0,
            Double(rx0) / Double(width) * 1000.0,
            Double(ry1) / Double(height) * 1000.0,
            Double(rx1) / Double(width) * 1000.0,
        ]

        // Case A: Uniform / bright paper or speech bubble -> border-protected pixel-accurate stroke erasure
        // Preserves paper grain, shading, and curved black bubble borders with ZERO visible white sticker!
        if !forceInpaint && lum > 0.60 && nonInkStd < 20.0 {
            var outBytes = [UInt8](repeating: 255, count: count * 4)
            for i in 0..<count {
                let p = i * 4
                outBytes[p] = UInt8(max(0, min(255, Int(cropR[i].rounded()))))
                outBytes[p + 1] = UInt8(max(0, min(255, Int(cropG[i].rounded()))))
                outBytes[p + 2] = UInt8(max(0, min(255, Int(cropB[i].rounded()))))
                outBytes[p + 3] = 255
            }
            if anyInteriorInk {
                var coreMask = [Bool](repeating: false, count: count)
                var featherMask = [Bool](repeating: false, count: count)
                for y in 2..<(ch - 2) {
                    for x in 2..<(cw - 2) {
                        let c = y * cw + x
                        if protectedBorder[c] { continue }
                        if interiorInk[c] {
                            coreMask[c] = true
                            continue
                        }
                        var minDist2 = 99
                        for dy in -3...3 where (y + dy) >= 2 && (y + dy) < (ch - 2) {
                            for dx in -3...3 where (x + dx) >= 2 && (x + dx) < (cw - 2) {
                                if interiorInk[(y + dy) * cw + (x + dx)] {
                                    let d2 = dx * dx + dy * dy
                                    if d2 < minDist2 { minDist2 = d2 }
                                }
                            }
                        }
                        if minDist2 <= 5 {
                            coreMask[c] = true
                        } else if minDist2 <= 9 {
                            featherMask[c] = true
                        }
                    }
                }
                for i in 0..<count {
                    let p = i * 4
                    if coreMask[i] {
                        outBytes[p] = UInt8(max(0, min(255, Int(medR.rounded()))))
                        outBytes[p + 1] = UInt8(max(0, min(255, Int(medG.rounded()))))
                        outBytes[p + 2] = UInt8(max(0, min(255, Int(medB.rounded()))))
                    } else if featherMask[i] {
                        let blend = 0.60
                        outBytes[p] = UInt8(max(0, min(255, Int((cropR[i] * (1.0 - blend) + medR * blend).rounded()))))
                        outBytes[p + 1] = UInt8(max(0, min(255, Int((cropG[i] * (1.0 - blend) + medG * blend).rounded()))))
                        outBytes[p + 2] = UInt8(max(0, min(255, Int((cropB[i] * (1.0 - blend) + medB * blend).rounded()))))
                    }
                }
            }
            if let patchImg = Self.makeCGImageFromRGBA(outBytes, width: cw, height: ch) {
                return AnalyzedBlockAppearance(
                    eraseMode: "patch",
                    bgRGB: [bgR, bgG, bgB],
                    fgRGB: fgRGB,
                    patchImage: patchImg,
                    patchBoxOverride: normPatchBox
                )
            }
            return AnalyzedBlockAppearance(eraseMode: "fill", bgRGB: [bgR, bgG, bgB], fgRGB: fgRGB, patchImage: nil, patchBoxOverride: nil)
        }

        // Case B: Textured / screentone / dark artwork -> CoreML LaMa GPU/ANE with expanded context crop
        if let lama = lamaInpainter {
            let boxW = px1 - px0
            let boxH = py1 - py0
            let side = max(min(max(max(boxW, boxH) * 2, 180), max(width, height)), 64)
            let cx = (px0 + px1) / 2
            let cy = (py0 + py1) / 2
            let lx0 = max(0, min(width - side, cx - side / 2))
            let ly0 = max(0, min(height - side, cy - side / 2))
            let lx1 = min(width, lx0 + side)
            let ly1 = min(height, ly0 + side)
            let lw = lx1 - lx0
            let lh = ly1 - ly0
            if lw >= 32, lh >= 32 {
                var lamaRGBA = [UInt8](repeating: 255, count: lw * lh * 4)
                var rawLamaMask = [Bool](repeating: false, count: lw * lh)
                var anyMask = false
                for y in 0..<lh {
                    let gy = ly0 + y
                    for x in 0..<lw {
                        let gx = lx0 + x
                        let sIdx = (gy * width + gx) * 4
                        let dIdx = (y * lw + x) * 4
                        let r = bytes[sIdx]
                        let g = bytes[sIdx + 1]
                        let b = bytes[sIdx + 2]
                        lamaRGBA[dIdx] = r
                        lamaRGBA[dIdx + 1] = g
                        lamaRGBA[dIdx + 2] = b
                        lamaRGBA[dIdx + 3] = 255
                        if gx >= rx0 && gx < rx1 && gy >= ry0 && gy < ry1 {
                            let localIdx = (gy - ry0) * cw + (gx - rx0)
                            if interiorInk[localIdx] {
                                rawLamaMask[y * lw + x] = true
                                anyMask = true
                            }
                        }
                    }
                }
                if !anyMask {
                    for gy in py0..<py1 {
                        for gx in px0..<px1 {
                            rawLamaMask[(gy - ly0) * lw + (gx - lx0)] = true
                        }
                    }
                }
                // 3px dilation inside context crop (never crossing protectedBorder)
                var dilatedMask = [Bool](repeating: false, count: lw * lh)
                for y in 1..<(lh - 1) {
                    let gy = ly0 + y
                    for x in 1..<(lw - 1) {
                        let gx = lx0 + x
                        if gx >= rx0 && gx < rx1 && gy >= ry0 && gy < ry1 {
                            if protectedBorder[(gy - ry0) * cw + (gx - rx0)] { continue }
                        }
                        var hit = rawLamaMask[y * lw + x]
                        if !hit {
                            outerLama: for dy in -2...2 where (y + dy) >= 0 && (y + dy) < lh {
                                for dx in -2...2 where (x + dx) >= 0 && (x + dx) < lw {
                                    if rawLamaMask[(y + dy) * lw + (x + dx)] {
                                        hit = true
                                        break outerLama
                                    }
                                }
                            }
                        }
                        dilatedMask[y * lw + x] = hit
                    }
                }
                if let inpainted = lama.inpaint(cropRGBA: lamaRGBA, width: lw, height: lh, mask: dilatedMask),
                   let patchCG = Self.makeCGImageFromRGBA(inpainted, width: lw, height: lh) {
                    let normBox = [
                        Double(ly0) / Double(height) * 1000.0,
                        Double(lx0) / Double(width) * 1000.0,
                        Double(ly1) / Double(height) * 1000.0,
                        Double(lx1) / Double(width) * 1000.0,
                    ]
                    return AnalyzedBlockAppearance(
                        eraseMode: "patch",
                        bgRGB: [bgR, bgG, bgB],
                        fgRGB: fgRGB,
                        patchImage: patchCG,
                        patchBoxOverride: normBox
                    )
                }
            }
        }

        // Fast fallback: in-memory Gauss-Seidel harmonic inpainting restricted to non-border interior ink
        var mask = [Bool](repeating: false, count: count)
        var fallbackAny = false
        for y in 2..<(ch - 2) {
            for x in 2..<(cw - 2) {
                let c = y * cw + x
                if protectedBorder[c] { continue }
                var hit = interiorInk[c]
                if !hit {
                    outer: for dy in -2...2 where (y + dy) >= 2 && (y + dy) < (ch - 2) {
                        for dx in -2...2 where (x + dx) >= 2 && (x + dx) < (cw - 2) {
                            if interiorInk[(y + dy) * cw + (x + dx)] {
                                hit = true
                                break outer
                            }
                        }
                    }
                }
                if hit {
                    mask[c] = true
                    fallbackAny = true
                    cropR[c] = medR
                    cropG[c] = medG
                    cropB[c] = medB
                }
            }
        }
        if !fallbackAny {
            for y in 2..<(ch - 2) {
                for x in 2..<(cw - 2) {
                    let c = y * cw + x
                    if protectedBorder[c] { continue }
                    mask[c] = true
                    cropR[c] = medR
                    cropG[c] = medG
                    cropB[c] = medB
                }
            }
        }

        for iter in 0..<16 {
            let ySeq = (iter % 2 == 0) ? Array(1..<(ch - 1)) : Array((1..<(ch - 1)).reversed())
            let xSeq = (iter % 2 == 0) ? Array(1..<(cw - 1)) : Array((1..<(cw - 1)).reversed())
            for y in ySeq {
                let row = y * cw
                for x in xSeq {
                    let idx = row + x
                    if !mask[idx] { continue }
                    cropR[idx] = 0.25 * (cropR[idx - cw] + cropR[idx + cw] + cropR[idx - 1] + cropR[idx + 1])
                    cropG[idx] = 0.25 * (cropG[idx - cw] + cropG[idx + cw] + cropG[idx - 1] + cropG[idx + 1])
                    cropB[idx] = 0.25 * (cropB[idx - cw] + cropB[idx + cw] + cropB[idx - 1] + cropB[idx + 1])
                }
            }
        }

        var outBytes = [UInt8](repeating: 255, count: count * 4)
        for i in 0..<count {
            let p = i * 4
            outBytes[p] = UInt8(max(0, min(255, Int(cropR[i].rounded()))))
            outBytes[p + 1] = UInt8(max(0, min(255, Int(cropG[i].rounded()))))
            outBytes[p + 2] = UInt8(max(0, min(255, Int(cropB[i].rounded()))))
            outBytes[p + 3] = 255
        }
        let patchImg = Self.makeCGImageFromRGBA(outBytes, width: cw, height: ch)
        return AnalyzedBlockAppearance(
            eraseMode: patchImg != nil ? "patch" : "fill",
            bgRGB: [bgR, bgG, bgB],
            fgRGB: fgRGB,
            patchImage: patchImg,
            patchBoxOverride: nil
        )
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

        let forceInpaint = (block.erase_mode == "inpaint") || (isSFX && sfxMode == "replace")
        let mode: String
        let bgRGB: [Double]?
        let fgRGB: [Double]?
        var patchCGImage: CGImage? = nil
        var patchBoxRect = eraseRect

        let isBubble = (block.is_bubble ?? false) || regionType == "bubble"
        let eraseTargetBox = (isBubble && (block.bubble_bbox?.count == 4)) ? block.bubble_bbox! : block.bbox
        let eraseTargetRect = pdfBox(from: eraseTargetBox, pageRect: pageRect).insetBy(dx: -padX, dy: -padY).intersection(pageRect)
        if !eraseTargetRect.isNull {
            patchBoxRect = eraseTargetRect
        }

        if (block.erase_mode == nil || block.erase_mode == "auto" || block.erase_mode == "inpaint" || block.bg_rgb == nil),
           let canvas = getCanvas() {
            let analyzed = canvas.analyzeAndClean(
                bbox: eraseTargetBox,
                forceInpaint: forceInpaint,
                isBubble: isBubble,
                lamaInpainter: lamaInpainter
            )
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
