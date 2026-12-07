import AemiJSON
import AemiJSONRPC
import Foundation
import Synchronization
import Testing

@testable import AskCodemode

/// The host, in this process and over pipes that are streams: asked to run a script, it asks back for each tool the script
/// calls, tells what the script says as it says it, and answers with how the script ended.
@Suite("The host runs a script for its parent, and asks the parent for each tool", .timeLimit(.minutes(1)))
struct CodemodeHostTests {
    /// A parent of a host: what the host writes is this side's input, and the other way round.
    private final class Parent: JSONRPCSink, Sendable {
        let toHost = AsyncThrowingStream<[UInt8], any Error>.makeStream()
        let fromHost = AsyncThrowingStream<[UInt8], any Error>.makeStream()
        let calls = Mutex<[String]>([])
        /// What the host told of what the script said, and each as it came, for a call that waits to have heard.
        let said = Mutex<[CodemodeItem]>([])
        let heard = AsyncStream<Void>.makeStream()

        func write(_ bytes: [UInt8]) async throws { toHost.continuation.yield(bytes) }

        /// Runs `code` in a host; the parent answers `read` and refuses anything else. A `read` whose arguments say `heard`
        /// is answered once the host has told something the script said.
        func run(_ code: String, tools: [CodemodeCallable]) async throws -> CodemodeResult {
            let connection = JSONRPCConnection(serving: self, framing: .lines) { [self] request in
                let call = CodemodeWire.call(from: request.params)
                calls.withLock { $0.append("\(request.method) \(call?.tool ?? "?") \(call?.arguments ?? "?")") }
                return { [self] in
                    if call?.arguments.contains("heard") == true {
                        for await _ in heard.stream { break }
                    }
                    return call?.tool == "read"
                        ? .success(CodemodeWire.answer("read \(call?.arguments ?? "")"))
                        : .failure(JSONRPCError(code: -32000, message: "No tool is named \(call?.tool ?? "?")."))
                }
            } onNotification: { [self] told in
                guard told.method == CodemodeWire.said, let item = CodemodeWire.item(from: told.params) else { return }
                said.withLock { $0.append(item) }
                heard.continuation.yield()
            }
            let host = Task {
                await CodemodeHost.serve(reading: toHost.stream, writing: HostSink(to: fromHost.continuation))
            }
            let reading = Task { await connection.run(reading: fromHost.stream) }
            defer {
                toHost.continuation.finish()
                fromHost.continuation.finish()
                host.cancel()
                reading.cancel()
            }
            let answer = try await connection.request(
                CodemodeWire.run,
                CodemodeWire.runParameters(code: code, tools: tools),
                timeout: .seconds(30)
            )
            var result = try #require(CodemodeWire.result(from: answer))
            #expect(result.items.isEmpty, "what it said was told, and is not answered again")
            result.items = said.withLock { $0 }
            return result
        }
    }

    private struct HostSink: JSONRPCSink {
        let to: AsyncThrowingStream<[UInt8], any Error>.Continuation
        func write(_ bytes: [UInt8]) async throws { to.yield(bytes) }
    }

    private let tools = [
        CodemodeCallable(name: "read", description: "Read."), CodemodeCallable(name: "gone", description: "Not there.")
    ]

    @Test func `a script's calls are asked of the parent, and its result comes back whole`() async throws {
        let parent = Parent()
        let result = try await parent.run(
            #"const a = await tools.read({ path: "x" }); console.log("seen"); text(a); return a.length;"#,
            tools: tools
        )
        let expected = CodemodeResult(items: [
            CodemodeItem(text: "seen", console: true), CodemodeItem(text: #"read {"path":"x"}"#),
            CodemodeItem(text: "17")
        ])
        #expect(result == expected)
        #expect(parent.calls.withLock { $0 } == [#"call read {"path":"x"}"#])
    }

    /// What makes a stopped script keep what it had said: it has left the host already.
    @Test func `what a script says is told as it says it, before the script has ended`() async throws {
        // This call is answered only once the parent has heard the script: a host that told at the end would never be.
        let result = try await Parent()
            .run(#"text("early"); return await tools.read({ after: "heard" });"#, tools: tools)
        #expect(result.items.map(\.text) == ["early", #"read {"after":"heard"}"#])
    }

    @Test func `a call the parent refuses rejects with the parent's words`() async throws {
        let result = try await Parent()
            .run("try { await tools.gone({}); } catch (e) { return e.message; }", tools: tools)
        #expect(result.items.map(\.text) == ["No tool is named gone."])
    }

    @Test func `a script that fails is still an answer, with why and what it had said`() async throws {
        let result = try await Parent().run("text('before'); tools.read({}); throw new Error('mine');", tools: tools)
        let expected = CodemodeResult(
            items: [CodemodeItem(text: "before")],
            failure: "Error: mine (codemode.js:1)",
            unsettled: 1
        )
        #expect(result == expected)
    }

    @Test func `anything but a run with a script is refused`() async {
        let parent = Parent()
        let connection = JSONRPCConnection(serving: parent, framing: .lines) { _ in { .success(true) } }
        let host = Task {
            await CodemodeHost.serve(reading: parent.toHost.stream, writing: HostSink(to: parent.fromHost.continuation))
        }
        let reading = Task { await connection.run(reading: parent.fromHost.stream) }
        await #expect(
            throws: JSONRPCConnectionError.response(JSONRPCError(code: -32601, message: "Method not found: stop"))
        ) {
            _ = try await connection.request("stop").string
        }
        await #expect(
            throws: JSONRPCConnectionError.response(JSONRPCError(code: -32602, message: "run needs code and tools"))
        ) {
            _ = try await connection.request("run", ["code": 7]).string
        }
        parent.toHost.continuation.finish()
        parent.fromHost.continuation.finish()
        host.cancel()
        reading.cancel()
    }

    @Test func `what crosses the wire reads back as it was written`() throws {
        let result = CodemodeResult(failure: "why", unsettled: 3)
        let bytes = try CodemodeWire.encoded(result).encodedBytes()
        #expect(CodemodeWire.result(from: try AemiJSON.parse(bytes).root) == result)
        for item in [CodemodeItem(text: "a\n\"b\"", console: true), CodemodeItem(text: "")] {
            let said = try CodemodeWire.saidParameters(item).encodedBytes()
            #expect(CodemodeWire.item(from: try AemiJSON.parse(said).root) == item)
        }
        let run = try CodemodeWire.runParameters(code: "return 1;", tools: tools).encodedBytes()
        let read = CodemodeWire.run(from: try AemiJSON.parse(run).root)
        #expect(read?.code == "return 1;" && read?.tools == tools)
    }

    /// The footprint of a process seen from outside it, as a keeper watches its script's: what that process has dirtied. Read here in
    /// the test's own process, before and after writing to 64 MiB, it grew by 0.8 MiB once (the mutation run of 2026-12-07): other
    /// tests had let memory go meanwhile. A child grows by what it alone does.
    @Test func `the footprint is what a process has dirtied, and grows with it`() throws {
        #expect(CodemodeMemory.footprint() > 1 << 20, "this process, as the host's own watch reads it")
        let child = Process()
        child.executableURL = URL(filePath: "/bin/zsh")
        // It says it is ready, waits, makes a 32 MiB string, says so and waits again: each reading is of a process standing still.
        child.arguments = ["-f", "-c", "print ready; read -r; text=${(l:33554432::.:)}; print grown; read -r"]
        let input = Pipe()
        let output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        try child.run()
        defer {
            try? input.fileHandleForWriting.close()
            child.waitUntilExit()
        }
        #expect(try line(from: output) == "ready")
        let before = try #require(CodemodeMemory.usage(of: child.processIdentifier))
        try input.fileHandleForWriting.write(contentsOf: Data("go\n".utf8))
        #expect(try line(from: output) == "grown")
        let after = try #require(CodemodeMemory.usage(of: child.processIdentifier))
        #expect(after.started == before.started, "the same process")
        #expect(after.footprint - before.footprint >= 32 << 20, "\(before.footprint) then \(after.footprint) bytes")
    }

    /// One line of what `pipe` carries, without its newline; what came before the end when it ends first.
    private func line(from pipe: Pipe) throws -> String {
        var bytes: [UInt8] = []
        while let byte = try pipe.fileHandleForReading.read(upToCount: 1)?.first, byte != UInt8(ascii: "\n") {
            bytes.append(byte)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
