import Foundation
import ScreenCaptureKit
import Vision
import CoreVideo
import CoreMedia
import CoreImage
import MeetCopilotCore

public struct CaptionFrame: Sendable {
    public let text: String
    public let timestamp: Date
}

/// Drives a `SCStream` against a single window at low fps, runs Vision
/// text recognition on each frame, and emits the merged caption text.
@available(macOS 13.0, *)
public final class CaptionOCR: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public struct Config: Sendable {
        public let windowID: CGWindowID
        /// Time between OCR frames, in seconds. Bounded to a sensible
        /// range so the user can't accidentally request 0 or absurdly
        /// large values.
        public let intervalSeconds: Double
        public let downsampleWidth: Int
        public let recognitionLanguages: [String]
        public let usesLanguageCorrection: Bool
        /// Caption pane region within the captured image, in
        /// top-left-origin normalized coordinates. `.zero` falls back to
        /// the bottom-of-window heuristic in `CaptionExtractor`.
        public let regionOfInterest: CGRect

        public init(
            windowID: CGWindowID,
            intervalSeconds: Double = 0.5,
            downsampleWidth: Int = 1280,
            recognitionLanguages: [String] = ["en-US"],
            usesLanguageCorrection: Bool = false,
            regionOfInterest: CGRect = .zero
        ) {
            self.windowID = windowID
            self.intervalSeconds = min(max(intervalSeconds, 0.1), 10.0)
            self.downsampleWidth = downsampleWidth
            self.recognitionLanguages = recognitionLanguages
            self.usesLanguageCorrection = usesLanguageCorrection
            self.regionOfInterest = regionOfInterest
        }
    }

    public let frames: AsyncStream<CaptionFrame>
    private let continuation: AsyncStream<CaptionFrame>.Continuation

    private let config: Config
    private let extractor: CaptionExtractor
    private let logger: AppLogger
    private var stream: SCStream?
    private let processingQueue = DispatchQueue(
        label: "app.meetcopilot.caption.ocr",
        qos: .userInitiated
    )
    private var processing = false
    private let ciContext = CIContext(options: nil)

    public init(
        config: Config,
        extractor: CaptionExtractor? = nil,
        logger: AppLogger = AppLogger(subsystem: "app.meetcopilot", category: "caption")
    ) {
        self.config = config
        // If the caller supplied a custom region of interest, the
        // bottom-fraction filter in the extractor would over-restrict
        // the results. Switch to a pass-through extractor in that case.
        if let extractor {
            self.extractor = extractor
        } else if config.regionOfInterest != .zero {
            self.extractor = CaptionExtractor(bottomFraction: 1.0)
        } else {
            self.extractor = CaptionExtractor()
        }
        self.logger = logger

        var cont: AsyncStream<CaptionFrame>.Continuation!
        self.frames = AsyncStream(bufferingPolicy: .bufferingNewest(8)) { c in cont = c }
        self.continuation = cont
        super.init()
    }

    public func start() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(
            false,
            onScreenWindowsOnly: false
        )
        guard let window = content.windows.first(where: { $0.windowID == config.windowID }) else {
            throw NSError(domain: "MeetCopilot.Caption", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "target window no longer available",
            ])
        }

        let filter = SCContentFilter(desktopIndependentWindow: window)

        let scConfig = SCStreamConfiguration()
        scConfig.capturesAudio = false
        // Downsample to keep Vision fast; preserve aspect ratio.
        let scaledWidth = config.downsampleWidth
        let aspect = window.frame.height / max(window.frame.width, 1)
        scConfig.width = scaledWidth
        scConfig.height = max(80, Int(Double(scaledWidth) * aspect))
        scConfig.minimumFrameInterval = CMTime(
            seconds: config.intervalSeconds,
            preferredTimescale: 600
        )
        scConfig.pixelFormat = kCVPixelFormatType_32BGRA
        scConfig.queueDepth = 3
        scConfig.showsCursor = false

        let stream = SCStream(filter: filter, configuration: scConfig, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: processingQueue)
        try await stream.startCapture()
        self.stream = stream
        logger.info("caption OCR started interval=\(config.intervalSeconds)s size=\(scConfig.width)x\(scConfig.height)")
    }

    public func stop() async {
        if let stream = stream {
            try? await stream.stopCapture()
        }
        stream = nil
        continuation.finish()
        logger.info("caption OCR stopped")
    }

    // MARK: - SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid else { return }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        // Drop frames if a previous OCR is still running, rather than
        // backing up. We are only sampling captions, not recording.
        if processing { return }
        processing = true

        runOCR(on: pixelBuffer)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        logger.error("caption SCStream stopped: \(error.localizedDescription)")
        continuation.finish()
    }

    // MARK: - Vision

    private func runOCR(on pixelBuffer: CVPixelBuffer) {
        let request = VNRecognizeTextRequest { [weak self] request, error in
            defer { self?.processing = false }
            guard let self = self else { return }
            if let error = error {
                self.logger.warning("vision error: \(error.localizedDescription)")
                return
            }
            let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
            let merged = self.extractor.extract(from: observations)
            self.continuation.yield(CaptionFrame(text: merged, timestamp: Date()))
        }
        // `.accurate` is required: `.fast` triggers an internal assertion
        // (`__EmptyArrayStorage.objectAtSubscript`) inside TextRecognition
        // on macOS 26.x for some captures. `.accurate` uses a different
        // code path and stays stable.
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = config.usesLanguageCorrection
        request.recognitionLanguages = config.recognitionLanguages
        request.automaticallyDetectsLanguage = false

        // Crop the pixel buffer ourselves rather than relying on
        // `VNRequest.regionOfInterest` — the latter is silently ignored
        // by some Vision codepaths on recent macOS, which manifested as
        // OCR returning the whole window's text even when a region was
        // configured.
        let handler: VNImageRequestHandler
        let roi = config.regionOfInterest
        if roi != .zero,
           let cgImage = makeCroppedCGImage(from: pixelBuffer, roi: roi) {
            handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        } else {
            handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, options: [:])
        }

        do {
            try handler.perform([request])
        } catch {
            processing = false
            logger.warning("vision perform failed: \(error.localizedDescription)")
        }
    }

    /// Crop the captured frame to `roi` (top-left-origin normalized
    /// rect) and produce a CGImage of just that region. Returns `nil`
    /// if the resulting rect is empty or the conversion fails.
    ///
    /// Empirically the OCR pipeline lands ~10% lower than where the
    /// user picks the region in the snapshot — the cause is some
    /// systemic difference between the snapshot path and the SCStream
    /// path that we have not pinned down yet. As a pragmatic fix the
    /// y coordinate is shifted up by `roiYBias` before cropping.
    private func makeCroppedCGImage(from pixelBuffer: CVPixelBuffer, roi: CGRect) -> CGImage? {
        let width = CGFloat(CVPixelBufferGetWidth(pixelBuffer))
        let height = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        guard let fullCG = ciContext.createCGImage(ci, from: ci.extent) else { return nil }

        let adjustedY = max(0, roi.minY - Self.roiYBias)
        let cropRect = CGRect(
            x: floor(roi.minX * width),
            y: floor(adjustedY * height),
            width: ceil(roi.width * width),
            height: ceil(roi.height * height)
        ).integral
        guard cropRect.width >= 4, cropRect.height >= 4 else { return nil }
        return fullCG.cropping(to: cropRect)
    }

    /// Empirical correction applied to the user-selected y coordinate
    /// before cropping. Shifts the OCR window up by 10% of the image
    /// height to compensate for an observed offset between the picker
    /// snapshot and the live SCStream frame.
    private static let roiYBias: CGFloat = 0.1
}
