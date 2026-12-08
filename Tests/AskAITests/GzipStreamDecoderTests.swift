import HTTPDeflate
import Testing

@testable import AskAI

@Suite("GzipStreamDecoder inflates large, exact-limit, multi-member, and deflate streams safely")
struct GzipStreamDecoderTests {
    @Test func `inflates single-chunk and streamed gzip payloads larger than 16 KiB`() throws {
        let plain = Array(String(repeating: #"{"model":"gpt-6","context":400000}"#, count: 2_500).utf8)
        #expect(plain.count > 65_536)
        let gz = DeflateCodec.gzip(plain)

        // Single-chunk delivery previously failed with "truncated gzip stream" past 16_384 bytes.
        var single = GzipStreamDecoder(coding: .gzip, limit: plain.count)
        let outSingle = try single.feed(gz)
        try single.finish()
        #expect(outSingle == plain)

        // Small-chunk streaming with exact limit == plain.count must also succeed.
        var chunked = GzipStreamDecoder(coding: .gzip, limit: plain.count)
        var outChunked: [UInt8] = []
        for offset in stride(from: 0, to: gz.count, by: 13) {
            outChunked += try chunked.feed(Array(gz[offset ..< min(offset + 13, gz.count)]))
        }
        try chunked.finish()
        #expect(outChunked == plain)
    }

    @Test func `enforces exact byte ceiling and rejects 1 byte over limit`() throws {
        let plain = Array(String(repeating: "A", count: 20_000).utf8)
        let gz = DeflateCodec.gzip(plain)

        var exact = GzipStreamDecoder(coding: .gzip, limit: plain.count)
        let decoded = try exact.feed(gz)
        try exact.finish()
        #expect(decoded == plain)

        var under = GzipStreamDecoder(coding: .gzip, limit: plain.count - 1)
        #expect(throws: HTTPTransportError.bodyTooLarge(limit: plain.count - 1)) {
            _ = try under.feed(gz)
        }
    }

    @Test func `supports multi-member gzip, zlib deflate, and raw RFC 1951 deflate`() throws {
        let first = Array("first-member-".utf8)
        let second = Array(String(repeating: "second-member-", count: 1_500).utf8)
        let multi = DeflateCodec.gzip(first) + DeflateCodec.gzip(second)
        var gz = GzipStreamDecoder(coding: .gzip, limit: 64_000)
        let multiOut = try gz.feed(multi)
        try gz.finish()
        #expect(multiOut == first + second)

        let payload = Array(String(repeating: "deflate-payload-", count: 1_500).utf8)
        let rawBytes = Self.rawDeflate(payload)
        let zlibBytes = Self.zlibWrap(payload, raw: rawBytes)
        var zlibDec = GzipStreamDecoder(coding: .deflate, limit: 64_000)
        #expect(try zlibDec.feed(zlibBytes) == payload)
        try zlibDec.finish()

        var rawDec = GzipStreamDecoder(coding: .deflate, limit: 64_000)
        #expect(try rawDec.feed(rawBytes) == payload)
        try rawDec.finish()
    }

    private static func rawDeflate(_ input: [UInt8]) -> [UInt8] {
        var encoder = Deflator()
        var output: [UInt8] = []
        encoder.pump(input, appendingTo: &output, flush: .finish)
        return output
    }

    private static func zlibWrap(_ plain: [UInt8], raw: [UInt8]) -> [UInt8] {
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        for byte in plain {
            s1 = (s1 + UInt32(byte)) % 65_521
            s2 = (s2 + s1) % 65_521
        }
        let adler = (s2 << 16) | s1
        return [0x78, 0x9C] + raw + [
            UInt8((adler >> 24) & 0xFF), UInt8((adler >> 16) & 0xFF),
            UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)
        ]
    }

    @Test func `rejects truncated, corrupt, stacked, and unsupported codings`() throws {
        let gz = DeflateCodec.gzip(Array(String(repeating: "X", count: 4_096).utf8))
        var truncated = GzipStreamDecoder(coding: .gzip, limit: 8_192)
        _ = try truncated.feed(Array(gz.dropLast(4)))
        #expect(throws: HTTPTransportError.self) { try truncated.finish() }

        #expect(try GzipStreamDecoder.coding(for: nil) == nil)
        #expect(try GzipStreamDecoder.coding(for: "identity") == nil)
        #expect(try GzipStreamDecoder.coding(for: "x-gzip") == .gzip)
        #expect(throws: HTTPTransportError.failed("unsupported content-encoding")) {
            _ = try GzipStreamDecoder.coding(for: "br")
        }
        #expect(throws: HTTPTransportError.failed("unsupported stacked content-encoding")) {
            _ = try GzipStreamDecoder.coding(for: "gzip, gzip")
        }
    }
}
