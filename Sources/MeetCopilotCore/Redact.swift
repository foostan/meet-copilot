import Foundation

/// Best-effort redaction of values that look like secrets (API keys, bearer
/// tokens, long random strings) from arbitrary strings before they are
/// written to logs. This is a safety net, not a primary defense — the
/// primary defense is to never pass secrets into log strings in the first
/// place.
public enum Redact {
    private static let patterns: [NSRegularExpression] = {
        let raw = [
            // Anthropic
            #"sk-ant-[A-Za-z0-9_\-]{20,}"#,
            // OpenAI
            #"sk-[A-Za-z0-9]{20,}"#,
            // Generic bearer tokens
            #"(?i)bearer\s+[A-Za-z0-9._\-]{20,}"#,
            // Long base64-ish blobs
            #"[A-Za-z0-9+/]{40,}={0,2}"#,
        ]
        return raw.compactMap { try? NSRegularExpression(pattern: $0) }
    }()

    public static func scrub(_ input: String) -> String {
        var output = input
        let placeholder = "<redacted>"
        for regex in patterns {
            let range = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(
                in: output,
                range: range,
                withTemplate: placeholder
            )
        }
        return output
    }
}
