import Foundation
import Testing

@testable import AskAI

/// A Copilot sign-in stored before ask recorded the GitHub login is named once, with its own grant, so that signing in to the same
/// account again refreshes it instead of adding a second connection.
@Suite("Copilot sign-ins stored without a GitHub login are named before a new sign-in is placed")
struct CopilotLoginBackfillTests {
    private static let version = CopilotClientVersion(vscode: "1.150.2", chat: "0.80.1")

    private func file(login: String?) throws -> (CredentialFile, URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = CredentialFile(url: root.appending(path: "config/credentials.json"))
        try file.saveCopilot(
            CopilotCredentials(
                githubToken: "ghu_stored",
                accessToken: "a",
                expiresAt: 9,
                apiURL: CopilotProtocol.defaultAPI,
                machineID: "m",
                deviceID: "d",
                accountLogin: login
            )
        )
        return (file, root)
    }

    @Test func `an unnamed sign-in is named with its own grant, and the next sign-in to that account refreshes it`()
        async throws
    {
        let (file, root) = try file(login: nil)
        defer { try? FileManager.default.removeItem(at: root) }
        let transport = SequencedTransport([.json(200, #"{"login":"Octo"}"#)])
        let login = await file.recordCopilotLogin(using: CopilotAuthClient(transport: transport), version: Self.version)
        #expect(login == "octo")
        #expect(try file.loadCopilot()?.accountLogin == "octo")
        let asked = try #require(transport.sent.first)
        #expect(asked.url.absoluteString == "https://api.github.com/user")
        #expect(asked.headers.contains { $0.name == "authorization" && $0.value == "token ghu_stored" })

        let registry = ConnectionRegistry(directory: root.appending(path: "connections"))
        let placement = try registry.placement(of: .copilot("octo"), kind: .copilot, defaultFile: file, replace: false)
        #expect(placement == .defaultSignIn)
    }

    @Test func `a named sign-in asks nothing, and a refused lookup leaves the sign-in as it was`() async throws {
        let (named, namedRoot) = try file(login: "mona")
        defer { try? FileManager.default.removeItem(at: namedRoot) }
        let silent = SequencedTransport([])
        #expect(
            await named.recordCopilotLogin(using: CopilotAuthClient(transport: silent), version: Self.version) == "mona"
        )
        #expect(silent.sent.isEmpty)

        let (unnamed, unnamedRoot) = try file(login: nil)
        defer { try? FileManager.default.removeItem(at: unnamedRoot) }
        let refusing = SequencedTransport([.json(401, "{}")])
        #expect(
            await unnamed.recordCopilotLogin(using: CopilotAuthClient(transport: refusing), version: Self.version)
                == nil
        )
        #expect(try unnamed.loadCopilot()?.accountLogin == nil)
    }
}
