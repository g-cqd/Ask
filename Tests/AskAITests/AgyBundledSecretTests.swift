internal import CryptoKit
internal import Foundation
internal import Synchronization
internal import Testing

@testable import AskAI

/// Runtime decoding of the obfuscated Antigravity Desktop OAuth client secret (`ObfuscationRuntime`) and bundled-first
/// resolution with local-binary fallback (ADR-0073, amended 2026-12-08).
@Suite("Bundled obfuscated Antigravity secret decodes cleanly and resolves without a local agy binary")
struct AgyBundledSecretTests {
    private static let wrong = #"{"error":"invalid_client","error_description":"Unauthorized"}"#
    private static let right = #"{"error":"invalid_grant","error_description":"Malformed auth code."}"#
    private static let fallbackSecret = "GOCSPX-" + String(repeating: "f", count: 28)

    private static func sha256Hex(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    @Test
    func `bundled payload decodes via ObfuscationRuntime to the verified 35-byte secret without plaintext storage`() {
        let decoded = AgyBundledSecret.decode()
        #expect(decoded.utf8.count == 35)
        #expect(decoded.hasPrefix("GOCSPX-"))
        #expect(Self.sha256Hex(decoded).hasPrefix("1d2f0410"))
        #expect(AgyBundledSecret.sourceVersion.isPlainVersion)
    }

    @Test func `resolution confirms the bundled secret without looking for a local agy binary`() async throws {
        let transport = SequencedTransport([.json(400, Self.right)])
        let located = Mutex(false)
        let secret = try await AgyClientSecret.resolve(
            transport: transport,
            bundled: "GOCSPX-" + String(repeating: "b", count: 28),
            locateBinary: {
                located.withLock { $0 = true }
                return nil
            }
        )
        #expect(secret == "GOCSPX-" + String(repeating: "b", count: 28))
        #expect(!located.withLock { $0 })
        #expect(transport.sent.count == 1)
        let agents = transport.sent[0].headers.filter { $0.name == "user-agent" }.map(\.value)
        #expect(agents == [AgyIdentityFixture.goClient])
    }

    @Test func `when Google rejects the bundled secret, resolution falls back to scanning the installed agy binary`()
        async throws
    {
        let transport = SequencedTransport([.json(401, Self.wrong), .json(400, Self.right)])
        let scanned = Mutex<String?>(nil)
        let secret = try await AgyClientSecret.resolve(
            transport: transport,
            bundled: "GOCSPX-" + String(repeating: "x", count: 28),
            locateBinary: { "/fake/bin/agy" },
            scanFile: { url in
                scanned.withLock { $0 = url.path }
                return [Self.fallbackSecret]
            }
        )
        #expect(secret == Self.fallbackSecret)
        #expect(scanned.withLock { $0 } == "/fake/bin/agy")
        #expect(transport.sent.count == 2)
    }

    @Test func `when Google rejects the bundled secret and no local agy exists, resolution reports binaryNotFound`()
        async
    {
        let transport = SequencedTransport([.json(401, Self.wrong)])
        await #expect(throws: AgySecretError.binaryNotFound) {
            try await AgyClientSecret.resolve(
                transport: transport,
                bundled: "GOCSPX-" + String(repeating: "x", count: 28),
                locateBinary: { nil }
            )
        }
        #expect(transport.sent.count == 1)
    }

    @Test func `an inconclusive Google answer stops immediately instead of blaming a missing binary`() async {
        let transport = SequencedTransport([.json(503, #"{"error":"backend_error"}"#)])
        let located = Mutex(false)
        await #expect(throws: AgySecretError.inconclusive(status: 503)) {
            try await AgyClientSecret.resolve(
                transport: transport,
                bundled: "GOCSPX-" + String(repeating: "b", count: 28),
                locateBinary: {
                    located.withLock { $0 = true }
                    return nil
                }
            )
        }
        #expect(!located.withLock { $0 })
    }
}
