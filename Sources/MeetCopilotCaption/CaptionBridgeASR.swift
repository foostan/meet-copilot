import Foundation
import CoreGraphics
import MeetCopilotCore
import MeetCopilotASR

/// `CaptionProvider` that produces caption deltas by OCR-ing the captions
/// rendered inside a target window (e.g. Google Meet captions).
@available(macOS 13.0, *)
public struct CaptionBridgeProvider: CaptionProvider {
    public let windowID: CGWindowID
    public let intervalSeconds: Double
    public let recognitionLanguages: [String]
    public let stableTimeout: TimeInterval
    public let regionOfInterest: CGRect
    public let logger: AppLogger

    public init(
        windowID: CGWindowID,
        intervalSeconds: Double = 0.5,
        recognitionLanguages: [String] = ["en-US"],
        stableTimeout: TimeInterval = 0.6,
        regionOfInterest: CGRect = .zero,
        logger: AppLogger = AppLogger(subsystem: "app.meetcopilot", category: "caption")
    ) {
        self.windowID = windowID
        self.intervalSeconds = intervalSeconds
        self.recognitionLanguages = recognitionLanguages
        self.stableTimeout = stableTimeout
        self.regionOfInterest = regionOfInterest
        self.logger = logger
    }

    public func connect() async throws -> CaptionSession {
        let ocr = CaptionOCR(
            config: CaptionOCR.Config(
                windowID: windowID,
                intervalSeconds: intervalSeconds,
                recognitionLanguages: recognitionLanguages,
                regionOfInterest: regionOfInterest
            ),
            logger: logger
        )
        let session = CaptionBridgeSession(
            ocr: ocr,
            stableTimeout: stableTimeout,
            logger: logger
        )
        try await session.start()
        return session
    }
}

@available(macOS 13.0, *)
final class CaptionBridgeSession: CaptionSession, @unchecked Sendable {
    let events: AsyncThrowingStream<CaptionEvent, Error>
    private let continuation: AsyncThrowingStream<CaptionEvent, Error>.Continuation

    private let ocr: CaptionOCR
    private var deduplicator: CaptionDeduplicator
    private let logger: AppLogger
    private var consumer: Task<Void, Never>?

    init(ocr: CaptionOCR, stableTimeout: TimeInterval, logger: AppLogger) {
        self.ocr = ocr
        self.deduplicator = CaptionDeduplicator(stableTimeout: stableTimeout)
        self.logger = logger

        var cont: AsyncThrowingStream<CaptionEvent, Error>.Continuation!
        self.events = AsyncThrowingStream { c in cont = c }
        self.continuation = cont
    }

    func start() async throws {
        try await ocr.start()
        consumer = Task { [weak self] in
            await self?.consume()
        }
    }

    func finish() async {
        consumer?.cancel()
        await ocr.stop()
        continuation.finish()
    }

    private func consume() async {
        for await frame in ocr.frames {
            let output = deduplicator.feed(frame.text, now: frame.timestamp)
            if case .snapshot(let full, let diff) = output {
                yield(full: full, diff: diff, capturedAt: frame.timestamp)
            }
        }
        continuation.finish()
    }

    private func yield(full: String, diff: String, capturedAt: Date) {
        let delta = CaptionDelta(
            channel: .system,
            fullText: full,
            diffText: diff,
            capturedAt: capturedAt
        )
        continuation.yield(.delta(delta))
    }
}
