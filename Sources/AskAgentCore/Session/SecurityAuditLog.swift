internal import AemiIO
internal import AemiJSON
public import Foundation

/// Bounded, secret-free, JSON-Lines security event log for enterprise SIEM export (R-OPS-1 / Sprint 3).
/// Lives under `$XDG_STATE_HOME/ask/security-audit.jsonl` (mode `0600`, auto-rotated at 1 MiB to `.1.jsonl`), inside the
/// state directory Seatbelt already denies write access to for sandboxed child commands.
/// Never records prompt bodies, command arguments, API keys, OAuth tokens, or file contents.
public final class SecurityAuditLog: Sendable {
    public struct Event: Codable, Equatable, Sendable {
        public let timestamp: String
        public let kind: String
        public let outcome: String
        public let attributes: [String: String]

        public init(timestamp: String, kind: String, outcome: String, attributes: [String: String] = [:]) {
            self.timestamp = timestamp
            self.kind = kind
            self.outcome = outcome
            self.attributes = attributes
        }
    }

    public static let maximumFileBytes = RotatingLineLog.defaultMaximumFileBytes
    public static let maximumAttributeLength = RotatingLineLog.defaultMaximumFieldLength

    public let fileURL: URL
    private let log: RotatingLineLog

    public init(fileURL: URL) {
        self.fileURL = fileURL
        self.log = RotatingLineLog(path: fileURL.path, maximumFileBytes: Self.maximumFileBytes)
    }

    /// Default audit log path under `stateRoot` (`~/.local/state/ask/security-audit.jsonl`).
    public static func defaultLog(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory()
    ) -> SecurityAuditLog {
        let root = SessionDirectory.stateRoot(environment: environment, home: home)
        return SecurityAuditLog(
            fileURL: URL(fileURLWithPath: root, isDirectory: true).appending(path: "security-audit.jsonl")
        )
    }

    /// Appends one sanitized single-line JSONL event (`0600`), rotating when `maximumFileBytes` is reached.
    public func record(
        kind: String,
        outcome: String,
        attributes: [String: String] = [:],
        at timestamp: Date = Date()
    ) {
        let iso = ISO8601DateFormatter().string(from: timestamp)
        let bounded = attributes.mapValues { RotatingLineLog.sanitize($0, maximumLength: Self.maximumAttributeLength) }
        let event = Event(
            timestamp: iso,
            kind: RotatingLineLog.sanitize(kind, maximumLength: Self.maximumAttributeLength),
            outcome: RotatingLineLog.sanitize(outcome, maximumLength: Self.maximumAttributeLength),
            attributes: bounded
        )
        guard let bytes = try? AemiJSON.JSONEncoder().encodeToBytes(event) else { return }
        log.appendLine(bytes)
    }

    /// Reads all valid entries currently stored in `fileURL` (for SIEM export or inspection).
    public func readEvents() -> [Event] {
        let decoder = AemiJSON.JSONDecoder()
        return log.readLines().compactMap { try? decoder.decode(Event.self, from: $0) }
    }
}
