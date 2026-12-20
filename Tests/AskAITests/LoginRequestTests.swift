internal import Testing

@testable import AskAI

/// `ask login` and `/login` read the same words (ADR-0117), so neither offers a way the other lacks.
@Suite("Login words name one sign-in, and the wrong ones are refused with a reason")
struct LoginRequestTests {
    private func request(_ words: String) throws -> LoginRequest {
        try LoginRequest(words: words.split(separator: " ").map(String.init))
    }

    @Test func `no words is Claude's account, as ask login always was`() throws {
        let request = try LoginRequest(words: [])
        #expect(request.target == "claude" && request.method == nil && !request.usesTypedKey)
    }

    @Test func `anthropic is Claude`() throws { #expect(try request("anthropic").target == "claude") }

    @Test(arguments: ["claude api-key", "claude --api-key"])
    func `an API key is a typed key stored under anthropic`(words: String) throws {
        let request = try request(words)
        #expect(request.usesTypedKey && request.keyProvider == "anthropic")
    }

    @Test func `Codex's API key is OpenAI's, stored as openai`() throws {
        let request = try request("codex api-key")
        #expect(request.usesTypedKey && request.keyProvider == "openai")
        #expect(try !self.request("codex").usesTypedKey && self.request("codex device").method == .device)
    }

    @Test func `any provider with a key preset signs in with its key`() throws {
        let request = try request("groq")
        #expect(request.usesTypedKey && request.keyProvider == "groq")
    }

    @Test func `the browser sign-ins that issue a key are not typed keys`() throws {
        for name in ["spettro", "mistral-vibe", "agy"] { #expect(try !request(name).usesTypedKey, "\(name)") }
    }

    @Test func `a custom endpoint takes a name and an address`() throws {
        let request = try request("custom my-llm http://localhost:8181/v1")
        #expect(request.endpointName == "my-llm" && request.endpointURL == "http://localhost:8181/v1")
        #expect(request.usesTypedKey && request.keyProvider == "my-llm")
    }

    @Test func `a named key sign-in is a second account of its service, stored under its own name`() throws {
        let account = try request("codex --name work")
        #expect(account.connection == "work" && account.namedKeyService == nil)
        let openAI = try request("codex api-key --name Work")
        #expect(openAI.namedKeyService == "openai" && openAI.keyProvider == "work")
        let groq = try request("groq --name side")
        #expect(groq.namedKeyService == "groq" && groq.keyProvider == "side")
        #expect(try request("mistral --name second").namedKeyService == "mistral")
        #expect(try request("mistral-vibe --name sub").connection == "sub")
        #expect(try request("spettro --name second").keyProvider == "second")
        #expect(try request("groq").keyProvider == "groq", "an unnamed key keeps the service's own name")
    }

    @Test(arguments: ["nonsense", "claude device", "agy api-key", "claude extra", "custom a b c", "claude --name"])
    func `wrong words are refused`(words: String) {
        #expect(throws: LoginRequest.Invalid.self) { try request(words) }
    }

    @Test func `replacing an account is a flag`() throws {
        #expect(try request("codex --name work --replace-account").replaceAccount)
    }

    @Test
    func `every sign-in takes a name except the Anthropic API key and custom, which is named by its endpoint`()
        throws
    {
        #expect(try request("agy --name work").connection == "work")
        #expect(try request("copilot-vscode --name corp").connection == "corp")
        #expect {
            try request("claude api-key --name x")
        } throws: { "\($0)".contains("the Anthropic API key has one sign-in") }
        #expect {
            try request("custom local http://127.0.0.1:8181/v1 --name x")
        } throws: { "\($0)".contains("custom is named by its endpoint") }
    }
}
