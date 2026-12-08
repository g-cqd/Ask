import Darwin
import Foundation
import HTTPClient
import HTTPDeflate
import Testing

@testable import AskAI

/// Isolated `127.0.0.1` loopback tests for ``AemiHTTPTransport`` and ``GzipStreamDecoder`` (zero external network traffic).
@Suite("AemiHTTPTransport transmits exact headers and streams raw and gzip bodies on loopback")
struct AemiHTTPTransportTests {
    private static func loopbackClient() -> HTTPClient {
        var config = AemiHTTPTransport.configuration()
        config.proxy = .direct
        config.preferredProtocols = [.http1_1]
        return HTTPClient(configuration: config)
    }

    @Test func `transmits only requested headers without injecting Accept or Accept-Language`() async throws {
        let server = try LoopbackServer(response: "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}")
        defer { server.close() }
        let transport = AemiHTTPTransport(client: Self.loopbackClient())
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1internal:loadCodeAssist"))
        let request = HTTPRequest(
            url: url,
            method: "POST",
            headers: [
                ("User-Agent", "antigravity/cli/1.5.26 (test)"),
                ("Authorization", "Bearer tok"),
                ("Content-Type", "application/json"),
                ("Accept-Encoding", "gzip")
            ],
            body: Array(#"{"metadata":{"ideType":"ANTIGRAVITY"}}"#.utf8)
        )
        let response = try await transport.send(request)
        #expect(response.status == 200)
        #expect(try await response.collect() == Array("{}".utf8))
        let wire = try await server.capturedRequest()
        let lowered = wire.lowercased()
        #expect(lowered.contains("user-agent: antigravity/cli/1.5.26 (test)"))
        #expect(lowered.contains("accept-encoding: gzip"))
        #expect(!lowered.contains("\r\naccept:"))
        #expect(!lowered.contains("accept-language:"))
        #expect(wire.hasSuffix(#"{"metadata":{"ideType":"ANTIGRAVITY"}}"#))
    }

    @Test func `streams gzip responses incrementally and removes content-encoding`() async throws {
        let payload = String(repeating: #"{"project":"aicode-consumers"}"#, count: 64)
        let compressed = DeflateCodec.gzip(Array(payload.utf8))
        var raw = Array(
            "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Encoding: gzip\r\nContent-Length: \(compressed.count)\r\nConnection: close\r\n\r\n"
                .utf8
        )
        raw.append(contentsOf: compressed)
        let server = try LoopbackServer(rawResponse: raw)
        defer { server.close() }

        let transport = AemiHTTPTransport(client: Self.loopbackClient())
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1internal:fetchAvailableModels"))
        let response = try await transport.send(
            HTTPRequest(
                url: url,
                method: "POST",
                headers: [("User-Agent", "antigravity/cli/1.5.26"), ("Accept-Encoding", "gzip")],
                body: Array(#"{"project":"aicode-consumers"}"#.utf8)
            )
        )
        #expect(response.status == 200)
        #expect(response.headers["content-encoding"] == nil)
        let body = try await response.collect()
        #expect(String(decoding: body, as: UTF8.self) == payload)
    }

    @Test func `gzip decoder enforces output ceiling and rejects truncated or corrupt streams`() throws {
        let plain = Array(String(repeating: "A", count: 4_096).utf8)
        let gz = DeflateCodec.gzip(plain)

        var ok = GzipStreamDecoder(coding: .gzip, limit: 8_192)
        var out: [UInt8] = []
        for offset in stride(from: 0, to: gz.count, by: 7) {
            out += try ok.feed(Array(gz[offset ..< min(offset + 7, gz.count)]))
        }
        try ok.finish()
        #expect(out == plain)

        var capped = GzipStreamDecoder(coding: .gzip, limit: 128)
        #expect(throws: HTTPTransportError.bodyTooLarge(limit: 128)) {
            _ = try capped.feed(gz)
        }

        var truncated = GzipStreamDecoder(coding: .gzip, limit: 8_192)
        _ = try truncated.feed(Array(gz.dropLast(4)))
        #expect(throws: HTTPTransportError.self) {
            try truncated.finish()
        }
    }

    /// Minimal POSIX loopback server on `127.0.0.1:0` that captures one raw HTTP request and writes one raw response.
    private struct LoopbackServer: Sendable {
        let port: UInt16
        private let listenFD: Int32
        private let task: Task<String, any Error>

        init(response: String) throws {
            try self.init(rawResponse: Array(response.utf8))
        }

        init(rawResponse: [UInt8]) throws {
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw POSIXError(.EIO) }
            var one: Int32 = 1
            unsafe setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_addr.s_addr = in_addr_t(INADDR_LOOPBACK).bigEndian
            addr.sin_port = 0
            let bound = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    unsafe Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, Darwin.listen(fd, 4) == 0 else {
                Darwin.close(fd)
                throw POSIXError(.EADDRINUSE)
            }
            var assigned = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            _ = withUnsafeMutablePointer(to: &assigned) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    unsafe Darwin.getsockname(fd, $0, &length)
                }
            }
            self.listenFD = fd
            self.port = UInt16(bigEndian: assigned.sin_port)
            self.task = Task.detached {
                let clientFD = Darwin.accept(fd, nil, nil)
                guard clientFD >= 0 else { throw POSIXError(.ECONNABORTED) }
                defer { Darwin.close(clientFD) }
                var data: [UInt8] = []
                var buf = [UInt8](repeating: 0, count: 8_192)
                var expectedTotal: Int?
                while true {
                    let n = buf.withUnsafeMutableBytes { unsafe Darwin.read(clientFD, $0.baseAddress, $0.count) }
                    if n <= 0 { break }
                    data.append(contentsOf: buf.prefix(n))
                    if expectedTotal == nil, let sep = Self.headerEnd(in: data) {
                        let head = String(decoding: data[..<sep], as: UTF8.self)
                        let cl = Self.contentLength(in: head) ?? 0
                        expectedTotal = sep + 4 + cl
                    }
                    if let expectedTotal, data.count >= expectedTotal { break }
                }
                var sent = 0
                while sent < rawResponse.count {
                    let n = rawResponse.withUnsafeBytes { raw in
                        guard let base = raw.baseAddress else { return -1 }
                        return unsafe Darwin.write(clientFD, base.advanced(by: sent), rawResponse.count - sent)
                    }
                    if n <= 0 { break }
                    sent += n
                }
                return String(decoding: data, as: UTF8.self)
            }
        }

        func capturedRequest() async throws -> String { try await task.value }

        func close() {
            task.cancel()
            Darwin.close(listenFD)
        }

        private static func headerEnd(in bytes: [UInt8]) -> Int? {
            guard bytes.count >= 4 else { return nil }
            for i in 0 ... (bytes.count - 4) {
                if bytes[i] == 13, bytes[i + 1] == 10, bytes[i + 2] == 13, bytes[i + 3] == 10 { return i }
            }
            return nil
        }

        private static func contentLength(in head: String) -> Int? {
            for line in head.split(separator: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                return Int(line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces))
            }
            return nil
        }
    }
}
