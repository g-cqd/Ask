import Darwin
import Foundation
import HTTPClient
import Testing

@testable import AskAI

/// Loopback recovery tests for ``AemiHTTPTransport`` when a pooled connection drops before the response head.
@Suite("AemiHTTPTransport recovers on retry after a connection closes before the response head")
struct AemiHTTPTransportRecoveryTests {
    private static func loopbackClient() -> HTTPClient {
        var config = AemiHTTPTransport.configuration()
        config.proxy = .direct
        config.preferredProtocols = [.http1_1]
        return HTTPClient(configuration: config)
    }

    @Test func `recovers on retry after a pooled connection closes before the response head`() async throws {
        #expect(
            (AemiHTTPTransport.mapError(HTTPClientError.connectionClosed) as? HTTPTransportError)
                == .failed("connection closed")
        )
        #expect(ProviderStreamError<AnthropicStreamError>.transport("connection closed").isRetryable)

        let server = try TwoShotLoopbackServer(
            secondResponse: Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".utf8)
        )
        defer { server.close() }

        let transport = AemiHTTPTransport(client: Self.loopbackClient())
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1/messages"))
        let request = HTTPRequest(
            url: url,
            method: "POST",
            headers: [("Content-Type", "application/json")],
            body: Array("{}".utf8)
        )

        do {
            _ = try await transport.send(request)
            Issue.record("expected connectionClosed error on dropped first connection")
        } catch let error as HTTPTransportError {
            #expect(error == .failed("connection closed"))
        }

        let retry = try await transport.send(request)
        #expect(retry.status == 200)
        #expect(try await retry.collect() == Array("{}".utf8))
        await transport.shutdown()
    }

    /// Loopback server whose first accept closes immediately (EOF before response head) and whose second accept replies.
    private struct TwoShotLoopbackServer: Sendable {
        let port: UInt16
        private let listenFD: Int32
        private let task: Task<Void, Never>

        init(secondResponse: [UInt8]) throws {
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
            self.task = Task {
                await BlockingThread.run {
                    Self.serveOne(listenFD: fd, response: [])
                    Self.serveOne(listenFD: fd, response: secondResponse)
                }
            }
        }

        func close() {
            task.cancel()
            Darwin.close(listenFD)
        }

        private static func serveOne(listenFD: Int32, response: [UInt8]) {
            guard let clientFD = BlockingThread.accept(listenFD) else { return }
            defer { Darwin.close(clientFD) }
            var buf = [UInt8](repeating: 0, count: 4_096)
            _ = buf.withUnsafeMutableBytes { unsafe Darwin.read(clientFD, $0.baseAddress, $0.count) }
            guard !response.isEmpty else { return }
            var sent = 0
            while sent < response.count {
                let n = response.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return -1 }
                    return unsafe Darwin.write(clientFD, base.advanced(by: sent), response.count - sent)
                }
                if n <= 0 { break }
                sent += n
            }
        }
    }
}
