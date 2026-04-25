import Foundation
#if canImport(OSLog)
import OSLog
#endif

/// A thin logger that:
///   * routes through `os.Logger` on Apple platforms,
///   * marks all interpolated values as private by default so they are
///     redacted in Console.app and sysdiagnose,
///   * additionally runs the formatted message through `Redact.scrub` as
///     a defense-in-depth pass for any values that slipped in as
///     `public` (e.g. via direct `String` concatenation).
public struct AppLogger: Sendable {
    public let subsystem: String
    public let category: String

    #if canImport(OSLog)
    private let backing: Logger
    #endif

    public init(subsystem: String, category: String) {
        self.subsystem = subsystem
        self.category = category
        #if canImport(OSLog)
        self.backing = Logger(subsystem: subsystem, category: category)
        #endif
    }

    public func debug(_ message: @autoclosure () -> String) {
        log(.debug, message())
    }

    public func info(_ message: @autoclosure () -> String) {
        log(.info, message())
    }

    public func warning(_ message: @autoclosure () -> String) {
        log(.warning, message())
    }

    public func error(_ message: @autoclosure () -> String) {
        log(.error, message())
    }

    public enum Level: Sendable {
        case debug, info, warning, error
    }

    private func log(_ level: Level, _ raw: String) {
        let safe = Redact.scrub(raw)
        #if canImport(OSLog)
        switch level {
        case .debug:   backing.debug("\(safe, privacy: .private)")
        case .info:    backing.info("\(safe, privacy: .private)")
        case .warning: backing.warning("\(safe, privacy: .private)")
        case .error:   backing.error("\(safe, privacy: .private)")
        }
        #else
        // Fallback for Linux / non-Apple: stderr only, never stdout.
        FileHandle.standardError.write(Data("[\(category)] \(safe)\n".utf8))
        #endif
    }
}
