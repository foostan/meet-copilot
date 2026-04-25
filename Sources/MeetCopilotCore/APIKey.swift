import Foundation

/// A secret credential whose `description` and `debugDescription` never
/// reveal the underlying value. Use `raw` only at the network boundary.
public struct APIKey: Sendable, Hashable, CustomStringConvertible, CustomDebugStringConvertible {
    private let value: String

    public init(_ value: String) {
        self.value = value
    }

    /// The plaintext key. Only call this when constructing an outbound request.
    /// Never log, print, or persist the result.
    public var raw: String { value }

    public var isEmpty: Bool { value.isEmpty }

    public var description: String { "APIKey(<redacted>)" }
    public var debugDescription: String { "APIKey(<redacted>)" }
}

extension APIKey: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(try container.decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}
