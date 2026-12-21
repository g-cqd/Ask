// @dl:disable near-clone -- declarative manifest schema and error descriptions
internal import Foundation

/// Declarative manifest (`extension.json`) placed inside `~/.config/ask/extensions/<id>/` describing an
/// out-of-process Ask extension executable, its requested scopes, hook points, and typed settings schema.
public struct AskExtensionManifest: Codable, Equatable, Sendable {
    public static let currentProtocolVersion: UInt16 = 1
    public static let maxSettings = 32
    public static let maxTitleLength = 120
    public static let maxSummaryLength = 400
    public static let maxTimeoutMs = 30_000

    public enum SettingKind: String, Codable, Equatable, Sendable {
        case boolean
        case integer
        case text
        case choice
    }

    public struct SettingField: Codable, Equatable, Sendable {
        public var key: String
        public var title: String
        public var kind: SettingKind
        public var defaultValue: String
        public var choices: [String]
        public var help: String

        public init(
            key: String,
            title: String,
            kind: SettingKind,
            defaultValue: String,
            choices: [String] = [],
            help: String = ""
        ) {
            self.key = key
            self.title = title
            self.kind = kind
            self.defaultValue = defaultValue
            self.choices = choices
            self.help = help
        }
    }

    public struct ValidationError: Error, Equatable, Sendable, CustomStringConvertible {
        public let message: String
        public var description: String { message }

        public init(_ message: String) {
            self.message = message
        }

        public static func unsupportedProtocolVersion(_ version: UInt16) -> Self {
            Self("Unsupported extension protocol version \(version)")
        }
        public static func invalidIdentifier(_ id: String) -> Self { Self("Invalid extension identifier '\(id)'") }
        public static func invalidExecutable(_ path: String) -> Self {
            Self("Invalid relative executable path '\(path)'")
        }
        public static var emptyDisplayName: Self { Self("Extension displayName must not be empty") }
        public static func fieldTooLong(field: String, max: Int) -> Self {
            Self("Field '\(field)' exceeds max length \(max)")
        }
        public static func tooManySettings(_ max: Int) -> Self { Self("Extension declares more than \(max) settings") }
        public static func duplicateSettingKey(_ key: String) -> Self { Self("Duplicate setting key '\(key)'") }
        public static func invalidChoiceSetting(_ key: String) -> Self {
            Self("Choice setting '\(key)' must declare non-empty choices")
        }
    }

    public var protocolVersion: UInt16
    public var id: String
    public var displayName: String
    public var summary: String
    public var version: String
    /// Relative path inside the extension folder (no leading `/`, no `..`).
    public var executable: String
    public var requestedScopes: [AskExtensionScope]
    public var settings: [SettingField]
    public var timeoutMs: Int
    /// `"open"` (default) or `"closed"` when a hook times out or exits unexpectedly.
    public var failureMode: String

    public init(
        protocolVersion: UInt16 = AskExtensionManifest.currentProtocolVersion,
        id: String,
        displayName: String,
        summary: String,
        version: String,
        executable: String,
        requestedScopes: [AskExtensionScope] = [.settingsOwn, .sessionObserve],
        settings: [SettingField] = [],
        timeoutMs: Int = 5_000,
        failureMode: String = "open"
    ) {
        self.protocolVersion = protocolVersion
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.version = version
        self.executable = executable
        self.requestedScopes = requestedScopes
        self.settings = settings
        self.timeoutMs = timeoutMs
        self.failureMode = failureMode
    }
}

extension AskExtensionManifest {
    public static func isValidSlug(_ value: String) -> Bool {
        guard !value.isEmpty, value.count <= maxTitleLength, !value.hasPrefix("-"), !value.hasPrefix("."),
            !value.contains("..")
        else { return false }
        return value.unicodeScalars.allSatisfy { s in
            (s >= "a" && s <= "z") || (s >= "A" && s <= "Z") || (s >= "0" && s <= "9")
                || s == "." || s == "_" || s == "-"
        }
    }

    public static func isSafeRelativeExecutable(_ value: String) -> Bool {
        guard !value.isEmpty, !value.hasPrefix("/"), !value.hasPrefix("-"), !value.contains("\0") else { return false }
        let components = value.split(separator: "/")
        return !components.isEmpty && !components.contains("..") && !components.contains(".")
    }

    public func validated() throws(ValidationError) -> AskExtensionManifest {
        try validateHeader()
        try validateSettings()
        return self
    }

    private func validateHeader() throws(ValidationError) {
        guard protocolVersion == Self.currentProtocolVersion else {
            throw .unsupportedProtocolVersion(protocolVersion)
        }
        guard Self.isValidSlug(id) else { throw .invalidIdentifier(id) }
        guard Self.isSafeRelativeExecutable(executable) else { throw .invalidExecutable(executable) }
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw .emptyDisplayName }
        guard displayName.count <= Self.maxTitleLength else {
            throw .fieldTooLong(field: "displayName", max: Self.maxTitleLength)
        }
        guard summary.count <= Self.maxSummaryLength else {
            throw .fieldTooLong(field: "summary", max: Self.maxSummaryLength)
        }
        guard settings.count <= Self.maxSettings else { throw .tooManySettings(Self.maxSettings) }
    }

    private func validateSettings() throws(ValidationError) {
        var keys: Set<String> = []
        for field in settings {
            guard Self.isValidSlug(field.key) else { throw .invalidIdentifier(field.key) }
            if !keys.insert(field.key).inserted { throw .duplicateSettingKey(field.key) }
            if field.kind == .choice, field.choices.isEmpty { throw .invalidChoiceSetting(field.key) }
        }
    }
}
