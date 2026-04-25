import Foundation
import Combine
import MeetCopilotCore

/// Persisted user-configurable settings. Non-secret values live in
/// `UserDefaults`; the API key lives in the Keychain via `Keychain`.
@MainActor
final class AppSettings: ObservableObject {
    static let keychainService = "app.meetcopilot.providers"

    static let shared = AppSettings()

    @Published var llmEndpoint: String {
        didSet { defaults.set(llmEndpoint, forKey: Keys.llmEndpoint) }
    }
    @Published var translationModel: String {
        didSet { defaults.set(translationModel, forKey: Keys.translationModel) }
    }
    @Published var summaryModel: String {
        didSet { defaults.set(summaryModel, forKey: Keys.summaryModel) }
    }
    @Published var suggestionModel: String {
        didSet { defaults.set(suggestionModel, forKey: Keys.suggestionModel) }
    }
    @Published var reconstructionModel: String {
        didSet { defaults.set(reconstructionModel, forKey: Keys.reconstructionModel) }
    }

    @Published var captionWindowID: UInt32 {
        didSet { defaults.set(Int(captionWindowID), forKey: Keys.captionWindowID) }
    }

    /// Interval between OCR frames in seconds. Smaller values catch
    /// fast-changing captions; larger values save CPU.
    @Published var captionInterval: Double {
        didSet { defaults.set(captionInterval, forKey: Keys.captionInterval) }
    }

    /// Minimum gap between LLM-driven sentence reconstruction passes,
    /// in seconds. Caption deltas are buffered between ticks so the LLM
    /// gets meaningful chunks to process.
    @Published var reconstructionInterval: Double {
        didSet { defaults.set(reconstructionInterval, forKey: Keys.reconstructionInterval) }
    }

    /// Interval between automatic rolling-summary refreshes, in seconds.
    /// Summary can also be triggered manually via the control panel.
    @Published var summaryInterval: Double {
        didSet { defaults.set(summaryInterval, forKey: Keys.summaryInterval) }
    }

    /// User-specified caption pane region within the captured window,
    /// stored as a normalized rectangle in top-left origin coordinates
    /// (`x`, `y`, `w`, `h` all in `[0, 1]`). `.zero` means "no custom
    /// region — fall back to the bottom-of-window heuristic".
    @Published var captionRegion: CGRect {
        didSet {
            defaults.set(Double(captionRegion.minX), forKey: Keys.captionRegionX)
            defaults.set(Double(captionRegion.minY), forKey: Keys.captionRegionY)
            defaults.set(Double(captionRegion.width), forKey: Keys.captionRegionW)
            defaults.set(Double(captionRegion.height), forKey: Keys.captionRegionH)
        }
    }

    @Published var meetingContext: String {
        didSet { defaults.set(meetingContext, forKey: Keys.meetingContext) }
    }
    @Published var glossary: String {
        didSet { defaults.set(glossary, forKey: Keys.glossary) }
    }
    /// User-editable structure for the rolling summary. Sent verbatim
    /// to the summary LLM so the user can shape what fields appear and
    /// in what language.
    @Published var summaryFormat: String {
        didSet { defaults.set(summaryFormat, forKey: Keys.summaryFormat) }
    }

    private let defaults: UserDefaults
    private let keychain = Keychain(service: AppSettings.keychainService)

    private enum Keys {
        static let llmEndpoint = "llmEndpoint"
        static let translationModel = "translationModel"
        static let summaryModel = "summaryModel"
        static let suggestionModel = "suggestionModel"
        static let reconstructionModel = "reconstructionModel"
        static let captionWindowID = "captionWindowID"
        static let captionFPS = "captionFPS"           // legacy, migrated → captionInterval
        static let captionInterval = "captionInterval"
        static let captionRegionX = "captionRegionX"
        static let captionRegionY = "captionRegionY"
        static let captionRegionW = "captionRegionW"
        static let captionRegionH = "captionRegionH"
        static let reconstructionInterval = "reconstructionInterval"
        static let summaryInterval = "summaryInterval"
        static let meetingContext = "meetingContext"
        static let glossary = "glossary"
        static let summaryFormat = "summaryFormat"
    }

    static let defaultSummaryFormat: String = """
    ## 議題
    ## 決定事項
    ## アクションアイテム
    ## 未解決の質問
    """

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Migrate any previous OpenAI endpoint to Anthropic.
        let storedLLM = defaults.string(forKey: Keys.llmEndpoint)
        let normalizedLLM: String
        if let storedLLM,
           storedLLM.hasPrefix("https://"),
           storedLLM.contains("/v1/messages") {
            normalizedLLM = storedLLM
        } else {
            normalizedLLM = "https://api.anthropic.com/v1/messages"
        }
        self.llmEndpoint = normalizedLLM
        // Haiku 4.5 ships only as a date-pinned identifier — the alias
        // form is rejected. Sonnet/Opus accept the short alias.
        let migrate: (String?) -> String? = { stored in
            guard let stored else { return nil }
            return stored == "claude-haiku-4-5" ? "claude-haiku-4-5-20251001" : stored
        }
        self.translationModel = migrate(defaults.string(forKey: Keys.translationModel)) ?? "claude-haiku-4-5-20251001"
        self.summaryModel = migrate(defaults.string(forKey: Keys.summaryModel)) ?? "claude-sonnet-4-6"
        self.suggestionModel = migrate(defaults.string(forKey: Keys.suggestionModel)) ?? "claude-sonnet-4-6"
        self.reconstructionModel = migrate(defaults.string(forKey: Keys.reconstructionModel)) ?? "claude-haiku-4-5-20251001"
        self.meetingContext = defaults.string(forKey: Keys.meetingContext) ?? ""
        self.glossary = defaults.string(forKey: Keys.glossary) ?? ""
        let storedFormat = defaults.string(forKey: Keys.summaryFormat) ?? ""
        self.summaryFormat = storedFormat.isEmpty
            ? AppSettings.defaultSummaryFormat
            : storedFormat

        let storedWindow = defaults.integer(forKey: Keys.captionWindowID)
        self.captionWindowID = storedWindow > 0 ? UInt32(storedWindow) : 0
        // Prefer the new interval setting; fall back to migrating an
        // older captionFPS value if one is present in UserDefaults.
        let storedInterval = defaults.double(forKey: Keys.captionInterval)
        if storedInterval > 0 {
            self.captionInterval = storedInterval
        } else {
            let storedFPS = defaults.integer(forKey: Keys.captionFPS)
            self.captionInterval = storedFPS > 0 ? 1.0 / Double(storedFPS) : 0.5
        }

        let rx = defaults.double(forKey: Keys.captionRegionX)
        let ry = defaults.double(forKey: Keys.captionRegionY)
        let rw = defaults.double(forKey: Keys.captionRegionW)
        let rh = defaults.double(forKey: Keys.captionRegionH)
        self.captionRegion = CGRect(x: rx, y: ry, width: rw, height: rh)

        let storedRecon = defaults.double(forKey: Keys.reconstructionInterval)
        self.reconstructionInterval = storedRecon > 0 ? storedRecon : 6.0
        let storedSum = defaults.double(forKey: Keys.summaryInterval)
        self.summaryInterval = storedSum > 0 ? storedSum : 60.0
    }

    // MARK: - Keychain-backed secrets

    enum SecretAccount: String {
        case llm = "llm_api_key"
    }

    func setSecret(_ key: APIKey, for account: SecretAccount) throws {
        if key.isEmpty {
            try keychain.delete(account: account.rawValue)
        } else {
            try keychain.set(key, account: account.rawValue)
        }
        objectWillChange.send()
    }

    func secret(for account: SecretAccount) -> APIKey? {
        try? keychain.get(account: account.rawValue)
    }

    func hasSecret(for account: SecretAccount) -> Bool {
        secret(for: account)?.isEmpty == false
    }
}
