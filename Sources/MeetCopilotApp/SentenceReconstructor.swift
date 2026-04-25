import Foundation
import MeetCopilotCore
import MeetCopilotLLM

/// Snapshot-driven block reconstruction.
///
/// Each tick the LLM is given:
///   * Recent finalized blocks as history (English text of each).
///   * The latest full caption-pane snapshot.
/// The LLM:
///   * Treats the NEW content (not already in history) as a single
///     continuous block.
///   * Repairs OCR breakage (typos, spacing, casing).
///   * Returns the cleaned block AND its Japanese translation, in one
///     JSON response.
public actor SentenceReconstructor {
    public struct Block: Sendable, Hashable, Identifiable {
        public let id: UUID
        public let english: String
        public let japanese: String
        public let createdAt: Date
        public init(
            id: UUID = UUID(),
            english: String,
            japanese: String,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.english = english
            self.japanese = japanese
            self.createdAt = createdAt
        }
    }

    public struct Config: Sendable {
        public let model: String
        public let glossary: String?
        public let meetingContext: String?
        public let historyCount: Int

        public init(
            model: String,
            glossary: String? = nil,
            meetingContext: String? = nil,
            historyCount: Int = 6
        ) {
            self.model = model
            self.glossary = glossary
            self.meetingContext = meetingContext
            self.historyCount = historyCount
        }
    }

    private let provider: LLMProvider
    private var config: Config
    private let logger = AppLogger(subsystem: "app.meetcopilot", category: "reconstructor")

    private var latestSnapshot: String = ""
    private var lastProcessedSnapshot: String = ""
    private var history: [Block] = []
    private var isRunning = false

    public init(provider: LLMProvider, config: Config) {
        self.provider = provider
        self.config = config
    }

    public func updateConfig(_ new: Config) {
        self.config = new
    }

    public func feed(snapshot: String) {
        let trimmed = snapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        latestSnapshot = trimmed
    }

    /// Run one reconstruction pass if the snapshot has changed since
    /// the last pass.
    public func tick() async -> [Block] {
        guard !latestSnapshot.isEmpty, !isRunning else { return [] }
        if latestSnapshot == lastProcessedSnapshot { return [] }
        return await runReconstruction()
    }

    /// Force a pass even if the snapshot hasn't changed (used at end
    /// of session).
    public func flush() async -> [Block] {
        guard !latestSnapshot.isEmpty else { return [] }
        return await runReconstruction()
    }

    public var snapshotLength: Int { latestSnapshot.count }

    // MARK: -

    private func runReconstruction() async -> [Block] {
        guard !isRunning else { return [] }
        isRunning = true
        defer { isRunning = false }

        let snapshot = latestSnapshot
        lastProcessedSnapshot = snapshot
        let recentTexts = Array(history.suffix(config.historyCount).map(\.english))

        var messages = PromptTemplates.sentenceReconstruction(
            history: recentTexts,
            snapshot: snapshot,
            glossary: config.glossary,
            meetingContext: config.meetingContext
        )
        messages.append(.assistant("{"))

        let req = ChatRequest(
            model: config.model,
            messages: messages,
            maxTokens: 1500,
            temperature: 0.0,
            stream: false
        )

        let parsed: (en: String, ja: String)
        do {
            let raw = try await provider.complete(req)
            parsed = Self.parse("{" + raw)
        } catch {
            logger.warning("reconstruction failed: \(error.localizedDescription)")
            return []
        }

        let en = parsed.en.trimmingCharacters(in: .whitespacesAndNewlines)
        let ja = parsed.ja.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !en.isEmpty || !ja.isEmpty else { return [] }

        let block = Block(english: en, japanese: ja)
        history.append(block)
        let cap = config.historyCount * 4
        if history.count > cap {
            history.removeFirst(history.count - cap)
        }
        return [block]
    }

    private static func parse(_ raw: String) -> (en: String, ja: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
        guard let firstBrace = stripped.firstIndex(of: "{"),
              let lastBrace = stripped.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return ("", "")
        }
        let jsonStr = String(stripped[firstBrace...lastBrace])
        guard let data = jsonStr.data(using: .utf8) else { return ("", "") }
        struct Wrapper: Decodable {
            let english: String?
            let japanese: String?
        }
        do {
            let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
            return (decoded.english ?? "", decoded.japanese ?? "")
        } catch {
            return ("", "")
        }
    }
}
