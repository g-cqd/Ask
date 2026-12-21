internal import AemiJSON
internal import CryptoKit
public import Foundation

/// Persisted trust grant and per-extension settings values stored at `~/.config/ask/extensions/grants.json` (`0600`).
public struct AskExtensionGrant: Codable, Equatable, Sendable {
    public var id: String
    /// SHA-256 hex digest of the extension executable at approval time (fail-closed if modified on disk).
    public var pinnedExecutableSHA256: String
    public var enabled: Bool
    public var grantedScopes: Set<AskExtensionScope>
    /// User-edited setting values keyed by `AskExtensionManifest.SettingField.key`.
    public var settings: [String: String]

    public init(
        id: String,
        pinnedExecutableSHA256: String,
        enabled: Bool,
        grantedScopes: Set<AskExtensionScope>,
        settings: [String: String] = [:]
    ) {
        self.id = id
        self.pinnedExecutableSHA256 = pinnedExecutableSHA256
        self.enabled = enabled
        self.grantedScopes = grantedScopes.union(AskExtensionScope.baselineSet)
        self.settings = settings
    }
}

/// Discovered extension on disk paired with its validated manifest, canonical executable URL, and live SHA-256.
public struct DiscoveredAskExtension: Equatable, Sendable {
    public var manifest: AskExtensionManifest
    public var directoryURL: URL
    public var executableURL: URL
    public var executableSHA256: String

    public var id: String { manifest.id }

    public init(
        manifest: AskExtensionManifest,
        directoryURL: URL,
        executableURL: URL,
        executableSHA256: String
    ) {
        self.manifest = manifest
        self.directoryURL = directoryURL
        self.executableURL = executableURL
        self.executableSHA256 = executableSHA256
    }
}

/// Discovers extensions in `~/.config/ask/extensions/<id>/`, verifies executable containment & SHA-256 pins,
/// and persists `0600` grants and per-extension setting values (cross-platform macOS + Linux).
public struct AskExtensionStore: Sendable {
    public let directoryURL: URL
    private var grantsURL: URL { directoryURL.appendingPathComponent("grants.json") }

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public init(configDirectory: String) {
        self.directoryURL = URL(filePath: configDirectory, directoryHint: .isDirectory)
            .appendingPathComponent("extensions", isDirectory: true)
    }

    /// Scans `directoryURL` for subdirectories containing a valid `extension.json` and a contained executable file.
    public func discover() -> [DiscoveredAskExtension] {
        let fm = FileManager.default
        guard
            let children = try? fm.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
        else { return [] }

        var found: [DiscoveredAskExtension] = []
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let manifestURL = child.appendingPathComponent("extension.json")
            var decoder = AemiJSON.JSONDecoder()
            decoder.options = JSONParseOptions(duplicateKeys: .throwError)
            guard let data = try? Data(contentsOf: manifestURL),
                let raw = try? decoder.decode(AskExtensionManifest.self, from: data),
                let manifest = try? raw.validated(),
                manifest.id == child.lastPathComponent
            else { continue }

            let canonicalDir = child.standardizedFileURL.resolvingSymlinksInPath()
            let canonicalExe = canonicalDir.appendingPathComponent(manifest.executable)
                .standardizedFileURL.resolvingSymlinksInPath()
            // Fail closed on symlink escape outside the extension's own directory.
            guard canonicalExe.path.hasPrefix(canonicalDir.path + "/"),
                fm.isExecutableFile(atPath: canonicalExe.path),
                let digest = Self.sha256Hex(of: canonicalExe)
            else { continue }

            found.append(
                DiscoveredAskExtension(
                    manifest: manifest,
                    directoryURL: canonicalDir,
                    executableURL: canonicalExe,
                    executableSHA256: digest
                )
            )
        }
        return found
    }

    public func loadGrants() -> [String: AskExtensionGrant] {
        var decoder = AemiJSON.JSONDecoder()
        decoder.options = JSONParseOptions(duplicateKeys: .throwError)
        guard let data = try? Data(contentsOf: grantsURL),
            let decoded = try? decoder.decode([String: AskExtensionGrant].self, from: data)
        else { return [:] }
        return decoded
    }

    public func saveGrants(_ grants: [String: AskExtensionGrant]) throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        var encoder = AemiJSON.JSONEncoder()
        encoder.prettyPrinted = true
        encoder.options.keyOrder = .sorted
        let data = try encoder.encode(grants)
        let stagingURL = directoryURL.appendingPathComponent(".grants.json.\(UUID().uuidString).tmp")
        guard fm.createFile(atPath: stagingURL.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw AskExtensionManifest.ValidationError("Could not create private grants staging file")
        }
        do {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stagingURL.path)
            _ = try fm.replaceItemAt(grantsURL, withItemAt: stagingURL)
        } catch {
            try? fm.removeItem(at: stagingURL)
            throw error
        }
    }

    /// Approves `ext` with `scopes`, pinning its current executable SHA-256 and merging default setting values.
    @discardableResult
    public func approve(
        _ ext: DiscoveredAskExtension,
        scopes: Set<AskExtensionScope>,
        enabled: Bool = true
    ) throws -> AskExtensionGrant {
        var grants = loadGrants()
        var mergedSettings = Dictionary(uniqueKeysWithValues: ext.manifest.settings.map { ($0.key, $0.defaultValue) })
        if let existing = grants[ext.id]?.settings {
            for (k, v) in existing where mergedSettings[k] != nil { mergedSettings[k] = v }
        }
        let grant = AskExtensionGrant(
            id: ext.id,
            pinnedExecutableSHA256: ext.executableSHA256,
            enabled: enabled,
            grantedScopes: scopes.union(AskExtensionScope.baselineSet),
            settings: mergedSettings
        )
        grants[ext.id] = grant
        try saveGrants(grants)
        return grant
    }

    /// Removes trust grant for `id` in `grants.json`.
    public func revoke(id: String) throws {
        var grants = loadGrants()
        grants[id] = nil
        try saveGrants(grants)
    }

    /// Enables or pauses an already-approved extension without losing its granted scopes or setting values.
    public func setEnabled(_ enabled: Bool, for id: String) throws {
        var grants = loadGrants()
        guard var grant = grants[id] else {
            throw AskExtensionManifest.ValidationError(
                "Extension '\(id)' must be approved before toggling enabled state"
            )
        }
        grant.enabled = enabled
        grants[id] = grant
        try saveGrants(grants)
    }

    /// Updates a single validated setting value for an installed extension.
    public func setSetting(_ key: String, value: String, for ext: DiscoveredAskExtension) throws {
        guard let field = ext.manifest.settings.first(where: { $0.key == key }) else {
            throw AskExtensionManifest.ValidationError.invalidIdentifier(key)
        }
        switch field.kind {
            case .boolean:
                guard value == "true" || value == "false" else {
                    throw AskExtensionManifest.ValidationError.invalidIdentifier(value)
                }
            case .integer:
                guard Int(value) != nil else { throw AskExtensionManifest.ValidationError.invalidIdentifier(value) }
            case .choice:
                guard field.choices.contains(value) else {
                    throw AskExtensionManifest.ValidationError.invalidChoiceSetting(key)
                }
            case .text:
                break
        }
        var grants = loadGrants()
        guard var grant = grants[ext.id] else {
            throw AskExtensionManifest.ValidationError(
                "Extension '\(ext.id)' must be approved before changing settings"
            )
        }
        grant.settings[key] = value
        grants[ext.id] = grant
        try saveGrants(grants)
    }

    /// Effective setting values (manifest defaults overlaid with persisted user overrides).
    public func effectiveSettings(for ext: DiscoveredAskExtension, grant: AskExtensionGrant?) -> [String: String] {
        var values = Dictionary(uniqueKeysWithValues: ext.manifest.settings.map { ($0.key, $0.defaultValue) })
        for (key, value) in grant?.settings ?? [:] where values[key] != nil {
            values[key] = value
        }
        return values
    }

    /// Instantiates `ProcessExtensionHook`s for every discovered extension that passes `AskExtensionPolicy.admitsExecution`.
    public func activeHooks(workingDirectory: String? = nil) -> [any AgentHook] {
        let grants = loadGrants()
        return discover()
            .compactMap { ext in
                guard let grant = grants[ext.id] else { return nil }
                let hashOK = grant.pinnedExecutableSHA256 == ext.executableSHA256 ? 1 : 0
                guard
                    AskExtensionPolicy.admitsExecution(
                        enabled: grant.enabled ? 1 : 0,
                        hashMatches: hashOK,
                        crashesInWindow: 0,
                        maxCrashes: ProcessExtensionHook.maxCrashes
                    ) == 1
                else { return nil }
                return ProcessExtensionHook(
                    extensionInfo: ext,
                    grant: grant,
                    settings: effectiveSettings(for: ext, grant: grant),
                    workingDirectory: workingDirectory
                )
            }
    }

    public static func sha256Hex(of fileURL: URL) -> String? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return SHA256.hash(data: data).map { $0 < 16 ? "0\(String($0, radix: 16))" : String($0, radix: 16) }.joined()
    }
}
