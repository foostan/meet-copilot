import Foundation

/// Where the captured text came from. Currently only caption-OCR is
/// supported (`.system`), but the channel is preserved so a future
/// audio-source could co-exist.
public enum AudioChannel: String, Sendable, Codable {
    case system
}

/// One observation from the capture pipeline. Carries both the full
/// caption-pane text and the portion that's new since the previous
/// observation. Reconstruction operates on `fullText`; the diff column
/// in the UI shows `diffText`.
public struct CaptionDelta: Sendable, Hashable {
    public let channel: AudioChannel
    public let fullText: String
    public let diffText: String
    public let capturedAt: Date

    public init(
        channel: AudioChannel = .system,
        fullText: String,
        diffText: String,
        capturedAt: Date = Date()
    ) {
        self.channel = channel
        self.fullText = fullText
        self.diffText = diffText
        self.capturedAt = capturedAt
    }
}

public enum CaptionEvent: Sendable {
    case delta(CaptionDelta)
    case error(String)
}

public enum ASRError: LocalizedError, Sendable {
    case transport(String)
    case decoding(String)

    public var errorDescription: String? {
        switch self {
        case .transport(let detail): return "transport error: \(detail)"
        case .decoding(let detail): return "response decode failed: \(detail)"
        }
    }
}

/// A capture session that emits caption deltas. There is no audio input
/// path; the session captures on its own (currently via screen OCR).
public protocol CaptionSession: AnyObject, Sendable {
    var events: AsyncThrowingStream<CaptionEvent, Error> { get }
    func finish() async
}

public protocol CaptionProvider: Sendable {
    func connect() async throws -> CaptionSession
}
