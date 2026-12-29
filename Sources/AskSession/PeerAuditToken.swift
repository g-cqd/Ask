internal import AemiKernel
internal import AskTools
internal import Darwin
internal import Foundation
internal import Security

/// Kernel-unforgeable `LOCAL_PEERTOKEN` (`audit_token_t`) verification on `AF_UNIX` sockets, with `SecCode` signature/CDHash
/// validation cached by XNU's monotonically unique `(pid, pidversion)` pair (~3.7 us fast path vs ~2.3 ms cold `SecCode` check).
enum PeerAuditToken {
    struct VerifiedPeer: Sendable, Equatable {
        let euid: uid_t
        let pid: pid_t
        let pidVersion: Int32
        let signingSummary: String
        /// True only when kernel `LOCAL_PEERTOKEN` + `SecCode` verified that the peer is an authenticated `ask` process.
        let isVerifiedAskProcess: Bool
    }

    private struct ProcessKey: Hashable, Sendable {
        let pid: pid_t
        let pidVersion: Int32
    }

    private struct SelfSignature: Sendable {
        let teamID: String?
        let identifier: String?
        let cdHash: Data?
    }

    private static let solLocal: Int32 = 0
    private static let localPeerToken: Int32 = 0x006

    private static let cache = Lock<[ProcessKey: VerifiedPeer]>([:])
    private static let ownSignature = Lock<SelfSignature?>(nil)

    /// Verifies the peer at the other end of connected `AF_UNIX` descriptor `fd`:
    /// 1. `euid == getuid()` directly from the kernel `audit_token_t`
    /// 2. Matching Apple Team ID + signing identifier when Team-signed, or same user + valid/ad-hoc Mach-O code identity locally.
    static func verify(descriptor fd: Int32) -> VerifiedPeer? {
        var raw = [UInt32](repeating: 0, count: 8)
        var length = socklen_t(raw.count * MemoryLayout<UInt32>.size)
        let rc = raw.withUnsafeMutableBytes { buf in
            unsafe getsockopt(fd, solLocal, localPeerToken, buf.baseAddress, &length)
        }
        guard rc == 0, length == socklen_t(32) else { return nil }
        let euid = uid_t(raw[1])
        let pid = pid_t(bitPattern: raw[5])
        let pidVersion = Int32(bitPattern: raw[7])
        guard euid == getuid(), pid > 0 else { return nil }

        let key = ProcessKey(pid: pid, pidVersion: pidVersion)
        if let hit = cache.withLock({ $0[key] }) { return hit }

        let tokenData = raw.withUnsafeBytes { Data($0) }
        guard let summary = verifyCodeIdentity(auditTokenData: tokenData) else { return nil }
        let verified = VerifiedPeer(
            euid: euid,
            pid: pid,
            pidVersion: pidVersion,
            signingSummary: summary,
            isVerifiedAskProcess: true
        )
        cache.withLock { table in
            if table.count >= 128 { table.removeAll() }
            table[key] = verified
        }
        return verified
    }

    private static func currentSelfSignature() -> SelfSignature {
        if let existing = ownSignature.withLock({ $0 }) { return existing }
        var me: SecCode?
        var computed = SelfSignature(teamID: nil, identifier: nil, cdHash: nil)
        if SecCodeCopySelf([], &me) == errSecSuccess, let me {
            var staticCode: SecStaticCode?
            if SecCodeCopyStaticCode(me, [], &staticCode) == errSecSuccess, let staticCode {
                computed = extractSignature(from: staticCode)
            }
        }
        ownSignature.withLock { $0 = computed }
        return computed
    }

    private static func verifyCodeIdentity(auditTokenData: Data) -> String? {
        let mine = currentSelfSignature()
        let attrs = [kSecGuestAttributeAudit: auditTokenData] as CFDictionary
        var guest: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &guest) == errSecSuccess, let guest else {
            return nil
        }
        guard SecCodeCheckValidity(guest, [], nil) == errSecSuccess else {
            return nil
        }
        var staticGuest: SecStaticCode?
        guard SecCodeCopyStaticCode(guest, [], &staticGuest) == errSecSuccess, let staticGuest else {
            return nil
        }
        let peer = extractSignature(from: staticGuest)
        if let myTeam = mine.teamID, !myTeam.isEmpty {
            guard peer.teamID == myTeam, peer.identifier == mine.identifier else { return nil }
            return "team:\(myTeam)/\(peer.identifier ?? "ask")"
        }
        if let myHash = mine.cdHash, !myHash.isEmpty {
            guard peer.cdHash == myHash else { return nil }
            return "adhoc-cdhash"
        }
        if let myID = mine.identifier, !myID.isEmpty, peer.identifier == myID {
            return "adhoc-id:\(myID)"
        }
        return nil
    }

    private static func extractSignature(from code: SecStaticCode) -> SelfSignature {
        guard let info = BuildSignature.signingInformation(of: code) else {
            return SelfSignature(teamID: nil, identifier: nil, cdHash: nil)
        }
        let team = info[kSecCodeInfoTeamIdentifier as String] as? String
        let ident = info[kSecCodeInfoIdentifier as String] as? String
        let cdHash = info[kSecCodeInfoUnique as String] as? Data
        return SelfSignature(teamID: team, identifier: ident, cdHash: cdHash)
    }
}
