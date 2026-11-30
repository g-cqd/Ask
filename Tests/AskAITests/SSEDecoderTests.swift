import Testing

@testable import AskAI

/// Server-sent events, framed per the WHATWG specification, decoded incrementally from arbitrary chunks.
@Suite("SSE decoding is incremental, spec-framed, and bounded")
struct SSEDecoderTests {
    private func decode(_ chunks: [String], limits: SSEDecoder.Limits = .standard) throws -> [SSEEvent] {
        var decoder = SSEDecoder(limits: limits)
        var events: [SSEEvent] = []
        for chunk in chunks {
            let bytes = Array(chunk.utf8)
            try decoder.feed(bytes.span, into: &events)
        }
        return events
    }

    private func event(_ name: String, _ data: String) -> SSEEvent { SSEEvent(name: name, data: Array(data.utf8)) }

    @Test func `an event is dispatched at the blank line`() throws {
        #expect(try decode(["event: ping\ndata: {}\n\n"]) == [event("ping", "{}")])
        #expect(try decode(["event: ping\ndata: {}\n"]).isEmpty)
    }

    @Test(arguments: ["\n", "\r\n", "\r"])
    func `every line ending frames the same events`(ending: String) throws {
        let stream = ["event: a", "data: 1", "", "data: 2", "", ""].joined(separator: ending)
        #expect(try decode([stream]) == [event("a", "1"), event("message", "2")])
    }

    @Test func `splitting the stream at any byte yields the same events`() throws {
        let stream = "\u{FEFF}event: a\r\ndata: x\r\n\r\n: comment\ndata: é\ndata: 本\n\nevent: b\rdata: y\r\r"
        let whole = try decode([stream])
        #expect(whole == [event("a", "x"), event("message", "é\n本"), event("b", "y")])
        let bytes = Array(stream.utf8)
        for cut in 0 ... bytes.count {
            var decoder = SSEDecoder()
            var events: [SSEEvent] = []
            try decoder.feed(Array(bytes[..<cut]).span, into: &events)
            try decoder.feed(Array(bytes[cut...]).span, into: &events)
            #expect(events == whole, "cut at \(cut)")
        }
    }

    @Test func `data lines are joined with a line feed`() throws {
        #expect(try decode(["data: one\ndata: two\ndata:\n\n"]) == [event("message", "one\ntwo\n")])
    }

    @Test func `only one space after the colon is stripped`() throws {
        #expect(
            try decode(["data:  two spaces\n\n", "data:none\n\n"]) == [
                event("message", " two spaces"), event("message", "none")
            ]
        )
    }

    @Test func `comments, unknown fields and fields without a value are ignored`() throws {
        #expect(try decode([": keep-alive\nid: 7\nretry: 10\nunknown: x\ndata\n\n"]) == [event("message", "")])
    }

    /// The `retry` a stream asked for after feeding it `text`; nil when none was kept.
    private func retry(after text: String) throws -> Duration? {
        var decoder = SSEDecoder()
        var events: [SSEEvent] = []
        try decoder.feed(Array(text.utf8).span, into: &events)
        return decoder.retry
    }

    @Test func `a retry of digits alone is kept, in milliseconds`() throws {
        #expect(try retry(after: "retry: 1500\n\n") == .milliseconds(1500))
        #expect(try retry(after: "retry:0\n\n") == .milliseconds(0))
        // The last one wins.
        #expect(try retry(after: "retry: 10\nretry: 20\n\n") == .milliseconds(20))
    }

    @Test func `a retry that is not digits alone, or is too long to be a wait, is ignored`() throws {
        // Nine digits are a wait, ten are not.
        #expect(try retry(after: "retry: 123456789\n\n") == .milliseconds(123_456_789))
        #expect(try retry(after: "retry: 1234567890\n\n") == nil)
        #expect(try retry(after: "retry:\n\n") == nil)
        #expect(try retry(after: "retry: 15x0\n\n") == nil)
        #expect(try retry(after: "retry: -5\n\n") == nil)
        #expect(try retry(after: "retry: 1.5\n\n") == nil)
        // The bytes either side of the digits: `/` is 0x2F and `:` is 0x3A.
        #expect(try retry(after: "retry: /\n\n") == nil)
        #expect(try retry(after: "retry: 1/\n\n") == nil)
        #expect(try retry(after: "retry: 5:\n\n") == nil)
        #expect(try retry(after: "retry: 09\n\n") == .milliseconds(9))
        // A rejected value leaves the one before it.
        #expect(try retry(after: "retry: 7\nretry: x\n\n") == .milliseconds(7))
    }

    @Test func `only the retry field sets a retry`() throws {
        #expect(try retry(after: "retries: 5\nid: 5\ndata: 5\nevent: 5\n\n") == nil)
        #expect(try retry(after: ": retry: 5\n\n") == nil)
    }

    @Test func `a blank line without data dispatches nothing and resets the name`() throws {
        #expect(try decode(["event: lost\n\ndata: kept\n\n"]) == [event("message", "kept")])
    }

    @Test func `a byte order mark is dropped only at the start of the stream`() throws {
        #expect(try decode(["\u{FEFF}data: a\n\n"]) == [event("message", "a")])
        #expect(try decode(["\u{FEFF}", "data: a\n\n"]) == [event("message", "a")])
        // Later, the same bytes are part of a field name, which then matches nothing.
        #expect(try decode(["data: a\n\n\u{FEFF}data: b\n\n"]) == [event("message", "a")])
    }

    @Test func `an event larger than the limit is refused`() throws {
        let limits = SSEDecoder.Limits(maximumEventBytes: 16)
        #expect(throws: SSEError.eventTooLarge(limit: 16)) {
            _ = try decode(["data: " + String(repeating: "x", count: 32)], limits: limits)
        }
        #expect(throws: SSEError.eventTooLarge(limit: 16)) {
            _ = try decode(["data: 0123456789\n", "data: 0123456789\n"], limits: limits)
        }
        #expect(try decode(["data: 0123456789\n\n"], limits: limits) == [event("message", "0123456789")])
    }

    /// Found by the fuzzer (roadmap 0232): only a line the network cut was measured, so a long line that was not `data` passed
    /// whole and was refused in pieces.
    @Test func `a line past the limit is refused the same whole or cut, whatever its field`() throws {
        let limits = SSEDecoder.Limits(maximumEventBytes: 16)
        let stream = "data: a\n\n: " + String(repeating: "x", count: 15) + "\ndata: b\n\n"
        for chunks in [[stream], ["data: a\n\n: xxxx", "xxxxxxxxxxx\ndata: b\n\n"], stream.map { String($0) }] {
            var decoder = SSEDecoder(limits: limits)
            var events: [SSEEvent] = []
            #expect(throws: SSEError.eventTooLarge(limit: 16), "\(chunks.count) chunks") {
                for chunk in chunks {
                    let bytes = Array(chunk.utf8)
                    try decoder.feed(bytes.span, into: &events)
                }
            }
            #expect(events == [event("message", "a")], "\(chunks.count) chunks")
        }
        let atTheLimit = ": " + String(repeating: "x", count: 14) + "\ndata: b\n\n"
        #expect(try decode([atTheLimit], limits: limits) == [event("message", "b")])
        #expect(try decode(atTheLimit.map { String($0) }, limits: limits) == [event("message", "b")])
    }

    @Test func `the end of the stream reports an unterminated event`() throws {
        var decoder = SSEDecoder()
        var events: [SSEEvent] = []
        try decoder.feed(Array("data: done\n\ndata: cut".utf8).span, into: &events)
        #expect(decoder.finish() == .unterminatedEvent)
        var dangling = SSEDecoder()
        try dangling.feed(Array("data: whole line, no blank line\n".utf8).span, into: &events)
        #expect(dangling.finish() == .unterminatedEvent)
        var clean = SSEDecoder()
        try clean.feed(Array("data: done\n\n".utf8).span, into: &events)
        #expect(clean.finish() == .complete)
    }
}
