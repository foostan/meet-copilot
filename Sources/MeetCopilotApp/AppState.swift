import Foundation
import Combine
import CoreGraphics
import MeetCopilotCore
import MeetCopilotASR
import MeetCopilotLLM
import MeetCopilotCaption

@MainActor
final class AppState: ObservableObject {
    @Published var deltas: [DeltaLine] = []
    @Published var sentences: [SentenceLine] = []
    @Published var summary: String = ""
    @Published var suggestions: [ResponseSuggestion] = []
    @Published var status: SessionStatus = .idle
    @Published var statusMessage: String = ""

    private var session: MeetingSession?
    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
    }

    var canStart: Bool {
        guard status == .idle else { return false }
        guard settings.hasSecret(for: .llm) else { return false }
        return settings.captionWindowID > 0
    }

    func start() async {
        guard status == .idle else { return }
        guard settings.hasSecret(for: .llm) else {
            statusMessage = "LLM API キーが未設定です（設定タブから入力してください）"
            return
        }
        guard let llmURL = URL(string: settings.llmEndpoint) else {
            statusMessage = "LLM エンドポイント URL が不正です"
            return
        }
        do {
            try EndpointValidation.validate(llmURL)
        } catch {
            statusMessage = "LLM エンドポイント不正: \(error.localizedDescription)"
            return
        }
        guard let llmKey = settings.secret(for: .llm) else {
            statusMessage = "Keychain から LLM API キーを取得できません"
            return
        }
        guard settings.captionWindowID > 0 else {
            statusMessage = "Meet ウィンドウが選択されていません（設定タブから選択してください）"
            return
        }

        let llmEndpoint = ProviderEndpoint(
            url: llmURL,
            keychainAccount: AppSettings.SecretAccount.llm.rawValue,
            model: ""
        )
        let llmProvider = AnthropicLLM(endpoint: llmEndpoint, apiKey: llmKey)

        let captionProvider = CaptionBridgeProvider(
            windowID: CGWindowID(settings.captionWindowID),
            intervalSeconds: settings.captionInterval,
            regionOfInterest: settings.captionRegion
        )

        let config = MeetingSession.Config(
            captionProvider: captionProvider,
            translation: llmProvider,
            summary: llmProvider,
            suggestion: llmProvider,
            reconstruction: llmProvider,
            translationModel: settings.translationModel,
            summaryModel: settings.summaryModel,
            suggestionModel: settings.suggestionModel,
            reconstructionModel: settings.reconstructionModel,
            glossary: settings.glossary.isEmpty ? nil : settings.glossary,
            meetingContext: settings.meetingContext.isEmpty ? nil : settings.meetingContext,
            reconstructionInterval: settings.reconstructionInterval,
            summaryInterval: settings.summaryInterval,
            summaryFormat: settings.summaryFormat.isEmpty
                ? AppSettings.defaultSummaryFormat
                : settings.summaryFormat
        )

        let callbacks = MeetingSession.Callbacks(
            onDeltaAppended: { [weak self] line in
                Task { @MainActor in self?.deltas.append(line) }
            },
            onSentenceUpsert: { [weak self] line in
                Task { @MainActor in self?.upsertSentence(line) }
            },
            onSummary: { [weak self] text in
                Task { @MainActor in self?.summary = text }
            },
            onSuggestions: { [weak self] suggestions in
                Task { @MainActor in self?.suggestions = suggestions }
            },
            onStatus: { [weak self] status in
                Task { @MainActor in
                    self?.status = status
                    self?.statusMessage = Self.message(for: status)
                }
            },
            onBackgroundError: { [weak self] message in
                Task { @MainActor in self?.statusMessage = message }
            }
        )

        let session = MeetingSession(config: config, callbacks: callbacks)
        self.session = session
        deltas.removeAll()
        sentences.removeAll()
        suggestions.removeAll()
        summary = ""
        statusMessage = "開始中…"
        await session.start()
    }

    func stop() async {
        guard let session = session else { return }
        statusMessage = "停止中…"
        await session.stop()
        self.session = nil
    }

    func requestSummary() async {
        guard let session = session else { return }
        await session.requestSummary()
    }

    private func upsertSentence(_ line: SentenceLine) {
        if let idx = sentences.firstIndex(where: { $0.id == line.id }) {
            sentences[idx] = line
        } else {
            sentences.append(line)
        }
    }

    private static func message(for status: SessionStatus) -> String {
        switch status {
        case .idle: return "停止中"
        case .starting: return "開始中…"
        case .running: return "録音中"
        case .stopping: return "停止中…"
        case .failed(let msg): return "エラー: \(msg)"
        }
    }
}
