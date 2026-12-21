internal import AemiKernel
internal import Security

/// Where keys and tokens are kept (`credentials`, roadmap 0110): the Keychain, or the credential file. `auto`, the default, is the
/// Keychain for a build signed with a stable identity and the file for an ad-hoc one, whose every rebuild the Keychain would ask about.
public enum CredentialStorage: String, Sendable, CaseIterable {
    case auto, keychain, file

    /// The values, as the configuration's error message lists them.
    public static let choices = allCases.map { "\"\($0.rawValue)\"" }.joined(separator: ", ")

    /// Whether this choice keeps secrets in the Keychain, for a build that is or is not signed with a stable identity.
    public func usesKeychain(stablySigned: Bool) -> Bool {
        switch self {
            case .auto: stablySigned
            case .keychain: true
            case .file: false
        }
    }

    /// The process's choice, set once the configuration is read; `auto` until then.
    private static let current = Lock(CredentialStorage.auto)

    /// Makes `choice` the process's choice: credential files made from now on follow it.
    public static func choose(_ choice: CredentialStorage) { current.withLock { $0 = choice } }

    /// The process's choice.
    public static var chosen: CredentialStorage { current.withLock { $0 } }

    /// The identifier ask is signed with (`Scripts/sign.sh`).
    public static let signingIdentifier = "ask"

    /// Whether a signature makes a build ask's own and stable across rebuilds: an identity (not ad hoc) and ask's identifier. Another
    /// program with a stable signature (a test host, signed by Apple) is not ask: its Keychain items would be asked for by ask itself.
    static func countsAsStable(adhoc: Bool, hasCertificates: Bool, identifier: String?) -> Bool {
        !adhoc && hasCertificates && identifier == signingIdentifier
    }

    /// Whether the running binary is ask signed with an identity, not ad hoc: what makes its Keychain items readable across rebuilds.
    public static let runningBuildIsStablySigned: Bool = {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var information: CFDictionary?
        guard
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information)
                == errSecSuccess, let info = information as? [CFString: Any]
        else { return false }
        let flags = (info[kSecCodeInfoFlags] as? UInt32) ?? 0
        let adhoc = flags & UInt32(SecCodeSignatureFlags.adhoc.rawValue) != 0
        return countsAsStable(
            adhoc: adhoc,
            hasCertificates: info[kSecCodeInfoCertificates] != nil,
            identifier: info[kSecCodeInfoIdentifier] as? String
        )
    }()
}
