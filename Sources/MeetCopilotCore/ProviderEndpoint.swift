import Foundation

/// A user-configurable provider endpoint. Used by both LLM and ASR
/// providers so the same Keychain account scheme is shared.
public struct ProviderEndpoint: Sendable, Hashable, Codable {
    public let url: URL
    public let keychainAccount: String
    public let model: String
    public let extraHeaders: [String: String]

    public init(
        url: URL,
        keychainAccount: String,
        model: String,
        extraHeaders: [String: String] = [:]
    ) {
        self.url = url
        self.keychainAccount = keychainAccount
        self.model = model
        self.extraHeaders = extraHeaders
    }
}

/// Reject obviously-unsafe endpoints. The user can configure any host they
/// want (LiteLLM, in-house proxy, etc.), but plaintext HTTP and loopback
/// shortcuts that bypass TLS should not be allowed silently.
public enum EndpointValidation {
    public enum Failure: LocalizedError, Sendable, Equatable {
        case insecureScheme(String)
        case missingHost

        public var errorDescription: String? {
            switch self {
            case .insecureScheme(let scheme):
                return "endpoint scheme '\(scheme)' is not allowed (only https/wss)"
            case .missingHost:
                return "endpoint URL has no host"
            }
        }
    }

    public static func validate(_ url: URL) throws {
        guard let scheme = url.scheme?.lowercased() else {
            throw Failure.insecureScheme("<none>")
        }
        guard scheme == "https" || scheme == "wss" else {
            throw Failure.insecureScheme(scheme)
        }
        guard let host = url.host, !host.isEmpty else {
            throw Failure.missingHost
        }
    }
}
