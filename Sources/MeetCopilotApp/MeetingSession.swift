import Foundation
import MeetCopilotCore
import MeetCopilotASR
import MeetCopilotLLM

/// One captured caption diff. Each diff is a short fragment of text
/// that just appeared in the Meet caption pane since the previous
/// capture.
public struct DeltaLine: Identifiable, Sendable, Hashable {
    public let id: UUID
    public let text: String
    public let capturedAt: Date

    public init(id: UUID = UUID(), text: String, capturedAt: Date = Date()) {
        self.id = id
        self.text = text
        self.capturedAt = capturedAt
    }
}

/// One reconstructed-and-translated sentence.
public struct SentenceLine: Identifiable, Sendable, Hashable {
    public let id: UUID
    public var englishText: String
    public var japaneseText: String
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        englishText: String,
        japaneseText: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.englishText = englishText
        self.japaneseText = japaneseText
        self.createdAt = createdAt
    }
}

public struct ResponseSuggestion: Identifiable, Sendable, Hashable, Codable {
    public let id: UUID
    public let en: String
    public let ja: String
    public init(id: UUID = UUID(), en: String, ja: String) {
        self.id = id
        self.en = en
        self.ja = ja
    }
}

public enum SessionStatus: Sendable, Equatable {
    case idle
    case starting
    case running
    case stopping
    case failed(String)
}

public actor MeetingSession {
    public struct Callbacks: Sendable {
        public var onDeltaAppended: @Sendable (DeltaLine) -> Void
        public var onSentenceUpsert: @Sendable (SentenceLine) -> Void
        public var onSummary: @Sendable (String) -> Void
        public var onSuggestions: @Sendable ([ResponseSuggestion]) -> Void
        public var onStatus: @Sendable (SessionStatus) -> Void
        public var onBackgroundError: @Sendable (String) -> Void

        public init(
            onDeltaAppended: @escaping @Sendable (DeltaLine) -> Void,
            onSentenceUpsert: @escaping @Sendable (SentenceLine) -> Void,
            onSummary: @escaping @Sendable (String) -> Void,
            onSuggestions: @escaping @Sendable ([ResponseSuggestion]) -> Void,
            onStatus: @escaping @Sendable (SessionStatus) -> Void,
            onBackgroundError: @escaping @Sendable (String) -> Void = { _ in }
        ) {
            self.onDeltaAppended = onDeltaAppended
            self.onSentenceUpsert = onSentenceUpsert
            self.onSummary = onSummary
            self.onSuggestions = onSuggestions
            self.onStatus = onStatus
            self.onBackgroundError = onBackgroundError
        }
    }

    public struct Config: Sendable {
        public let captionProvider: CaptionProvider
        public let translation: LLMProvider
        public let summary: LLMProvider
        public let suggestion: LLMProvider
        public let reconstruction: LLMProvider
        public let translationModel: String
        public let summaryModel: String
        public let suggestionModel: String
        public let reconstructionModel: String
        public let glossary: String?
        public let meetingContext: String?
        public let reconstructionInterval: TimeInterval
        public let summaryInterval: TimeInterval
        public let summaryFormat: String

        public init(
            captionProvider: CaptionProvider,
            translation: LLMProvider,
            summary: LLMProvider,
            suggestion: LLMProvider,
            reconstruction: LLMProvider,
            translationModel: String,
            summaryModel: String,
            suggestionModel: String,
            reconstructionModel: String,
            glossary: String?,
            meetingContext: String?,
            reconstructionInterval: TimeInterval,
            summaryInterval: TimeInterval,
            summaryFormat: String
        ) {
            self.captionProvider = captionProvider
            self.translation = translation
            self.summary = summary
            self.suggestion = suggestion
            self.reconstruction = reconstruction
            self.translationModel = translationModel
            self.summaryModel = summaryModel
            self.suggestionModel = suggestionModel
            self.reconstructionModel = reconstructionModel
            self.glossary = glossary
            self.meetingContext = meetingContext
            self.reconstructionInterval = reconstructionInterval
            self.summaryInterval = summaryInterval
            self.summaryFormat = summaryFormat
        }
    }

    private let config: Config
    private let callbacks: Callbacks
    private let logger = AppLogger(subsystem: "app.meetcopilot", category: "session")

    private var captionSession: CaptionSession?
    private var status: SessionStatus = .idle

    private var sentences: [SentenceLine] = []
    private var lastSummarizedSentenceCount: Int = 0
    private var currentSummary: String = ""

    private let reconstructor: SentenceReconstructor
    private var reconstructionTimer: Task<Void, Never>?
    private var summaryTimer: Task<Void, Never>?
    private var summaryInFlight = false

    public init(config: Config, callbacks: Callbacks) {
        self.config = config
        self.callbacks = callbacks
        self.reconstructor = SentenceReconstructor(
            provider: config.reconstruction,
            config: SentenceReconstructor.Config(
                model: config.reconstructionModel,
                glossary: config.glossary,
                meetingContext: config.meetingContext
            )
        )
    }

    public func start() async {
        guard status == .idle else { return }
        setStatus(.starting)
        do {
            let session = try await config.captionProvider.connect()
            self.captionSession = session
            Task { await self.pumpCaption(session: session) }
            startReconstructionTimer()
            startSummaryTimer()
            setStatus(.running)
        } catch {
            logger.error("session start failed: \(error.localizedDescription)")
            await teardown()
            setStatus(.failed(error.localizedDescription))
        }
    }

    public func stop() async {
        guard status == .running || status == .starting else { return }
        setStatus(.stopping)
        await teardown()
        // Final flush so any unfinalized snapshot gets emitted.
        let final = await reconstructor.flush()
        for block in final {
            emitBlock(block)
        }
        setStatus(.idle)
    }

    /// Manually trigger a rolling-summary refresh. Returns when the
    /// LLM round-trip is complete (success or failure).
    public func requestSummary() async {
        await runSummary(force: true)
    }

    private func teardown() async {
        reconstructionTimer?.cancel()
        summaryTimer?.cancel()
        reconstructionTimer = nil
        summaryTimer = nil
        await captionSession?.finish()
        captionSession = nil
    }

    private func setStatus(_ s: SessionStatus) {
        status = s
        callbacks.onStatus(s)
    }

    // MARK: - Pumps

    private func pumpCaption(session: CaptionSession) async {
        do {
            for try await event in session.events {
                switch event {
                case .delta(let delta):
                    await handleDelta(delta)
                case .error(let msg):
                    logger.warning("caption error: \(msg)")
                    callbacks.onBackgroundError("キャプション: \(msg)")
                }
            }
        } catch {
            logger.warning("caption stream ended: \(error.localizedDescription)")
        }
    }

    private func handleDelta(_ delta: CaptionDelta) async {
        let line = DeltaLine(text: delta.diffText, capturedAt: delta.capturedAt)
        callbacks.onDeltaAppended(line)
        await reconstructor.feed(snapshot: delta.fullText)
    }

    // MARK: - Reconstruction timer

    private func startReconstructionTimer() {
        reconstructionTimer?.cancel()
        let interval = config.reconstructionInterval
        reconstructionTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(1.0, interval) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                guard let self = self else { return }
                await self.reconstructionTick()
            }
        }
    }

    private func reconstructionTick() async {
        let new = await reconstructor.tick()
        for block in new {
            emitBlock(block)
        }
    }

    private func emitBlock(_ b: SentenceReconstructor.Block) {
        let line = SentenceLine(
            englishText: b.english,
            japaneseText: b.japanese,
            createdAt: b.createdAt
        )
        sentences.append(line)
        callbacks.onSentenceUpsert(line)
    }

    // MARK: - Rolling summary

    private func startSummaryTimer() {
        summaryTimer?.cancel()
        let interval = config.summaryInterval
        summaryTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(max(5.0, interval) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                guard let self = self else { return }
                await self.runSummary(force: false)
            }
        }
    }

    private func runSummary(force: Bool) async {
        guard !summaryInFlight else { return }
        if !force, sentences.count <= lastSummarizedSentenceCount {
            return
        }
        guard !sentences.isEmpty else { return }
        summaryInFlight = true
        defer { summaryInFlight = false }

        let snapshotCount = sentences.count
        let recent = snapshotRecentSentences(maxLines: 80)
        let messages = PromptTemplates.rollingSummary(
            transcript: recent,
            previousSummary: currentSummary.isEmpty ? nil : currentSummary,
            format: config.summaryFormat
        )
        let req = ChatRequest(
            model: config.summaryModel,
            messages: messages,
            maxTokens: 600,
            temperature: 0.3
        )
        do {
            let summary = try await config.summary.complete(req)
            let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                currentSummary = trimmed
                lastSummarizedSentenceCount = snapshotCount
                callbacks.onSummary(trimmed)
                // Suggestions are now derived from the summary instead
                // of triggering on every reconstructed sentence.
                Task { [weak self] in await self?.generateSuggestions() }
            }
        } catch {
            logger.warning("summary failed: \(error.localizedDescription)")
            callbacks.onBackgroundError("要約失敗: \(error.localizedDescription)")
        }
    }

    // MARK: - Response suggestions

    private func generateSuggestions() async {
        guard !currentSummary.isEmpty else { return }
        let recent = snapshotRecentSentences(maxLines: 12)
        let messages = PromptTemplates.responseSuggestions(
            recentTurns: recent,
            summary: currentSummary,
            meetingContext: config.meetingContext
        )
        let req = ChatRequest(
            model: config.suggestionModel,
            messages: messages,
            maxTokens: 500,
            temperature: 0.5
        )
        do {
            let raw = try await config.suggestion.complete(req)
            let parsed = Self.parseSuggestions(from: raw)
            callbacks.onSuggestions(parsed)
        } catch {
            logger.warning("suggestions failed: \(error.localizedDescription)")
            callbacks.onBackgroundError("提案生成失敗: \(error.localizedDescription)")
        }
    }

    private func snapshotRecentSentences(maxLines: Int) -> String {
        sentences.suffix(maxLines).map { $0.englishText }.joined(separator: "\n")
    }

    private static func parseSuggestions(from raw: String) -> [ResponseSuggestion] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
        guard let firstBrace = stripped.firstIndex(of: "{"),
              let lastBrace = stripped.lastIndex(of: "}"),
              firstBrace <= lastBrace else {
            return []
        }
        let jsonStr = String(stripped[firstBrace...lastBrace])
        guard let data = jsonStr.data(using: .utf8) else { return [] }
        struct Wrapper: Decodable {
            struct Item: Decodable { let en: String; let ja: String }
            let suggestions: [Item]
        }
        do {
            let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
            return decoded.suggestions.map { ResponseSuggestion(en: $0.en, ja: $0.ja) }
        } catch {
            return []
        }
    }
}
