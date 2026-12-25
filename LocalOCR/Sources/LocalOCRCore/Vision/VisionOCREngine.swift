import CoreGraphics
import Foundation
import ImageIO
import Vision

public struct VisionLine: Sendable, Equatable {
    public let text: String
    public let confidence: Float
    /// Normalized coordinates in top-left origin [0, 1]
    public let minX: Double
    public let maxX: Double
    public let minY: Double
    public let maxY: Double
    public let isTitle: Bool
    public let languageCodes: [String]

    public var midY: Double { (minY + maxY) * 0.5 }
    public var height: Double { max(0.0, maxY - minY) }
    public var width: Double { max(0.0, maxX - minX) }

    public init(
        text: String,
        confidence: Float,
        minX: Double,
        maxX: Double,
        minY: Double,
        maxY: Double,
        isTitle: Bool = false,
        languageCodes: [String] = []
    ) {
        self.text = text
        self.confidence = confidence
        self.minX = minX
        self.maxX = maxX
        self.minY = minY
        self.maxY = maxY
        self.isTitle = isTitle
        self.languageCodes = languageCodes
    }
}

public struct VisionAnalysisResult: Sendable, Equatable {
    public let text: String
    public let lines: [VisionLine]
    public let tableCount: Int
    public let listCount: Int
    public let paragraphCount: Int
    public let hasTitle: Bool
    public let isVerticalJapanese: Bool
    public let elapsedMs: Int

    public init(
        text: String,
        lines: [VisionLine],
        tableCount: Int,
        listCount: Int,
        paragraphCount: Int,
        hasTitle: Bool,
        isVerticalJapanese: Bool = false,
        elapsedMs: Int
    ) {
        self.text = text
        self.lines = lines
        self.tableCount = tableCount
        self.listCount = listCount
        self.paragraphCount = paragraphCount
        self.hasTitle = hasTitle
        self.isVerticalJapanese = isVerticalJapanese
        self.elapsedMs = elapsedMs
    }
}

public enum VisionOCRError: LocalizedError, Sendable {
    case imageLoadFailed(String)

    public var errorDescription: String? {
        switch self {
        case .imageLoadFailed(let path): L10n.now("无法读取图片: \(path)", "Cannot read the image: \(path)")
        }
    }
}

public struct VisionOCREngine: Sendable {
    private static let defaultLanguages: [Locale.Language] = [
        Locale.Language(identifier: "zh-Hans"),
        Locale.Language(identifier: "zh-Hant"),
        Locale.Language(identifier: "ja-JP"),
        Locale.Language(identifier: "en-US"),
        Locale.Language(identifier: "ko-KR"),
    ]

    public init() {}

    /// Warms up Vision's ANE pipeline (or CPU path) in the background so the first user screenshot is ~130ms.
    public func warmup(cpuOnly: Bool = false) async {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: 64,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
        guard let cgImage = ctx.makeImage() else { return }

        if cpuOnly {
            _ = try? await recognizeWithLegacyVNRequest(cgImage: cgImage, cpuOnly: true)
            return
        }

        var docRequest = RecognizeDocumentsRequest()
        docRequest.textRecognitionOptions.recognitionLanguages = Self.defaultLanguages
        docRequest.textRecognitionOptions.automaticallyDetectLanguage = true
        docRequest.barcodeDetectionOptions.enabled = false
        _ = try? await docRequest.perform(on: cgImage)
    }

    public func recognize(imageURL: URL, cpuOnly: Bool = false, customWords: [String] = []) async throws -> VisionAnalysisResult {
        try await recognize(cgImage: Self.loadImage(imageURL), cpuOnly: cpuOnly, customWords: customWords)
    }

    public func recognize(imageURL: URL, options: VisionRecognitionOptions) async throws -> VisionAnalysisResult {
        try await recognize(cgImage: Self.loadImage(imageURL), options: options)
    }

    /// Fast first pass (`.fast`, no language correction): tens of milliseconds. Used to detect the
    /// domain of a capture so the accurate pass can get domain-adaptive `customWords`.
    public func recognizeFast(imageURL: URL) async throws -> String {
        try await recognizeFast(cgImage: Self.loadImage(imageURL))
    }

    public func recognizeFast(cgImage: CGImage) async throws -> String {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .fast
        request.usesLanguageCorrection = false
        request.recognitionLanguages = Self.defaultLanguages
        let observations = try await request.perform(on: cgImage)
        return observations.map(\.transcript).joined(separator: "\n")
    }

    private static func loadImage(_ imageURL: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(imageURL as CFURL, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw VisionOCRError.imageLoadFailed(imageURL.path)
        }
        return cgImage
    }

    /// - Parameter customWords: domain-lexicon terms (Vision `customWords`, effective with language correction).
    public func recognize(cgImage: CGImage, cpuOnly: Bool = false, customWords: [String] = []) async throws -> VisionAnalysisResult {
        try await recognize(
            cgImage: cgImage,
            options: VisionRecognitionOptions(cpuOnly: cpuOnly, customWords: customWords)
        )
    }

    public func recognize(cgImage: CGImage, options: VisionRecognitionOptions) async throws -> VisionAnalysisResult {
        let clock = ContinuousClock()
        let start = clock.now

        if options.cpuOnly {
            let lines = try await recognizeWithLegacyVNRequest(cgImage: cgImage, options: options)
            let (assembled, isVerticalJP) = VerticalTextLayout.assembleReadingOrder(lines)
            let elapsed = Self.elapsedMilliseconds(since: start, clock: clock)
            return VisionAnalysisResult(
                text: assembled,
                lines: lines,
                tableCount: 0,
                listCount: 0,
                paragraphCount: assembled.isEmpty ? 0 : 1,
                hasTitle: false,
                isVerticalJapanese: isVerticalJP,
                elapsedMs: elapsed
            )
        }

        if options.recognitionLevel == .accurate {
            var docRequest = RecognizeDocumentsRequest()
            docRequest.textRecognitionOptions.recognitionLanguages = Self.defaultLanguages
            docRequest.textRecognitionOptions.automaticallyDetectLanguage = true
            docRequest.textRecognitionOptions.useLanguageCorrection = options.usesLanguageCorrection
            docRequest.textRecognitionOptions.customWords = options.customWords
            docRequest.barcodeDetectionOptions.enabled = false

            let docObservations = try await docRequest.perform(on: cgImage)
            if let doc = docObservations.first?.document {
                let transcript = doc.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                let mappedLines = doc.text.lines
                    .map(Self.mapObservation)
                    .filter { options.minimumTextHeight <= 0 || $0.height >= options.minimumTextHeight }
                if !transcript.isEmpty || !mappedLines.isEmpty {
                    let (orderedText, isVerticalJP) = VerticalTextLayout.assembleReadingOrder(mappedLines)
                    let finalText = (options.minimumTextHeight > 0 || isVerticalJP || transcript.isEmpty) ? orderedText : transcript
                    let elapsed = Self.elapsedMilliseconds(since: start, clock: clock)
                    return VisionAnalysisResult(
                        text: finalText,
                        lines: mappedLines,
                        tableCount: doc.tables.count,
                        listCount: doc.lists.count,
                        paragraphCount: doc.paragraphs.count,
                        hasTitle: doc.title != nil,
                        isVerticalJapanese: isVerticalJP,
                        elapsedMs: elapsed
                    )
                }
            }
        }

        // Fast mode or fallback to RecognizeTextRequest for sparse or stylized UI/single-line captures
        var textRequest = RecognizeTextRequest()
        textRequest.recognitionLevel = options.recognitionLevel == .fast ? .fast : .accurate
        textRequest.usesLanguageCorrection = options.usesLanguageCorrection
        textRequest.recognitionLanguages = Self.defaultLanguages
        textRequest.customWords = options.customWords

        let textObservations = try await textRequest.perform(on: cgImage)
        let lines = textObservations
            .map(Self.mapObservation)
            .filter { options.minimumTextHeight <= 0 || $0.height >= options.minimumTextHeight }
        let (assembled, isVerticalJP) = VerticalTextLayout.assembleReadingOrder(lines)
        let elapsed = Self.elapsedMilliseconds(since: start, clock: clock)

        return VisionAnalysisResult(
            text: assembled,
            lines: lines,
            tableCount: 0,
            listCount: 0,
            paragraphCount: assembled.isEmpty ? 0 : 1,
            hasTitle: false,
            isVerticalJapanese: isVerticalJP,
            elapsedMs: elapsed
        )
    }

    private func recognizeWithLegacyVNRequest(cgImage: CGImage, cpuOnly: Bool, customWords: [String] = []) async throws -> [VisionLine] {
        try await recognizeWithLegacyVNRequest(
            cgImage: cgImage,
            options: VisionRecognitionOptions(cpuOnly: cpuOnly, customWords: customWords)
        )
    }

    private func recognizeWithLegacyVNRequest(cgImage: CGImage, options: VisionRecognitionOptions) async throws -> [VisionLine] {
        try await Task.detached(priority: .userInitiated) {
            var capturedLines: [VisionLine] = []
            var capturedError: Error?
            let request = VNRecognizeTextRequest { req, err in
                if let err {
                    capturedError = err
                    return
                }
                guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
                for obs in observations {
                    guard let top = obs.topCandidates(1).first else { continue }
                    let box = obs.boundingBox
                    let minY = max(0.0, 1.0 - Double(box.maxY))
                    let maxY = max(minY, 1.0 - Double(box.minY))
                    capturedLines.append(VisionLine(
                        text: top.string,
                        confidence: top.confidence,
                        minX: Double(box.minX),
                        maxX: Double(box.maxX),
                        minY: minY,
                        maxY: maxY,
                        isTitle: false,
                        languageCodes: []
                    ))
                }
            }
            request.recognitionLevel = options.recognitionLevel == .fast ? .fast : .accurate
            request.usesLanguageCorrection = options.usesLanguageCorrection
            request.automaticallyDetectsLanguage = true
            request.usesCPUOnly = options.cpuOnly
            request.customWords = options.customWords
            if options.minimumTextHeight > 0 {
                request.minimumTextHeight = Float(options.minimumTextHeight)
            }
            request.recognitionLanguages = ["zh-Hans", "zh-Hant", "ja-JP", "en-US", "ko-KR"]

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            if let capturedError {
                throw capturedError
            }
            return capturedLines
        }.value
    }

    private static func mapObservation(_ obs: RecognizedTextObservation) -> VisionLine {
        let flipped = obs.boundingBox.verticallyFlipped().cgRect
        let langs = obs.recognitionLanguages.map(\.maximalIdentifier)
        return VisionLine(
            text: obs.transcript,
            confidence: obs.confidence,
            minX: Double(flipped.minX),
            maxX: Double(flipped.maxX),
            minY: Double(flipped.minY),
            maxY: Double(flipped.maxY),
            isTitle: obs.isTitle,
            languageCodes: langs
        )
    }

    private static func assembleNaturalReadingOrder(_ lines: [VisionLine]) -> String {
        guard !lines.isEmpty else { return "" }
        let sortedByY = lines.sorted { $0.midY < $1.midY }
        var rows: [[VisionLine]] = []
        for item in sortedByY {
            if var lastRow = rows.last, let anchor = lastRow.first {
                let threshold = max(0.005, min(anchor.height, item.height) * 0.55)
                if abs(anchor.midY - item.midY) <= threshold {
                    lastRow.append(item)
                    rows[rows.count - 1] = lastRow
                    continue
                }
            }
            rows.append([item])
        }
        return rows
            .map { row in
                row.sorted { $0.minX < $1.minX }
                    .map(\.text)
                    .joined(separator: " ")
            }
            .joined(separator: "\n")
    }

    private static func elapsedMilliseconds(since start: ContinuousClock.Instant, clock: ContinuousClock) -> Int {
        let dur = clock.now - start
        let ms = Double(dur.components.seconds) * 1000.0 + Double(dur.components.attoseconds) / 1e15
        return max(1, Int(ms.rounded()))
    }
}
