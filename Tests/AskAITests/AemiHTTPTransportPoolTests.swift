import Darwin
import Foundation
import HTTPClient
import Testing

@testable import AskAI

/// Regression tests for AemiHTTPTransport pool recycling, macOS network-path change aborts,
/// and layered mid-stream stall watchdogs.
@Suite("AemiHTTPTransport pool recycling, network switch aborts, and stall watchdogs")
struct AemiHTTPTransportPoolTests {
    private static func loopbackClient() -> HTTPClient {
        var config = HTTPClientConfiguration()
        config.proxy = .direct
        config.preferredProtocols = [.http1_1]
        config.connectTimeout = .seconds(5)
        config.streamIdleTimeout = .seconds(5)
        return HTTPClient(configuration: config)
    }

    @Test func `network path transitions classify lost, restored, switched, and unchanged accurately`() {
        let wifi = NetworkPathSnapshot(isSatisfied: true, primaryInterface: "en0")
        let vpn = NetworkPathSnapshot(isSatisfied: true, primaryInterface: "utun4")
        let offline = NetworkPathSnapshot(isSatisfied: false, primaryInterface: nil)

        #expect(NetworkPathChange.transition(from: nil, to: wifi) == .unchanged)
        #expect(NetworkPathChange.transition(from: wifi, to: wifi) == .unchanged)
        #expect(NetworkPathChange.transition(from: wifi, to: offline) == .lost)
        #expect(NetworkPathChange.transition(from: offline, to: offline) == .unchanged)
        #expect(NetworkPathChange.transition(from: offline, to: wifi) == .restored)
        #expect(NetworkPathChange.transition(from: wifi, to: vpn) == .switched(from: "en0", to: "utun4"))
    }

    @Test func `pooled transport recycles generation on pre-head drop and recovers on fresh client`() async throws {
        let server = try TwoShotLoopbackServer(
            secondResponse: Array("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}".utf8)
        )
        defer { server.close() }

        let transport = AemiHTTPTransport(
            monitorsNetwork: false,
            makeClient: { Self.loopbackClient() }
        )
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1/messages"))
        let request = HTTPRequest(url: url, method: "POST", headers: [], body: Array("{}".utf8))
        #expect(transport.poolGeneration == 1)

        do {
            _ = try await transport.send(request)
            Issue.record("expected connectionClosed error on dropped first connection")
        } catch let error as HTTPTransportError {
            #expect(error == .failed("connection closed"))
        }
        #expect(transport.poolGeneration == 2, "failed transport must recycle pool generation")

        let retry = try await transport.send(request)
        #expect(retry.status == 200)
        #expect(try await retry.collect() == Array("{}".utf8))
        await transport.shutdown()
    }

    @Test func `network switch aborts hanging in-flight request immediately with retryable network-changed error`()
        async throws
    {
        let accepted = AsyncStream<Void>.makeStream()
        let server = try HangingLoopbackServer(initialBytes: [], onAccept: { accepted.continuation.yield() })
        defer { server.close() }

        let transport = AemiHTTPTransport(
            monitorsNetwork: false,
            makeClient: { Self.loopbackClient() }
        )
        transport.simulatePathUpdate(NetworkPathSnapshot(isSatisfied: true, primaryInterface: "en0"))

        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1/messages"))
        let request = HTTPRequest(url: url, method: "POST", headers: [], body: Array("{}".utf8))
        let started = ContinuousClock.now

        let switchTask = Task {
            for await _ in accepted.stream {
                transport.simulatePathUpdate(NetworkPathSnapshot(isSatisfied: true, primaryInterface: "utun4"))
                break
            }
        }

        do {
            _ = try await transport.send(request)
            Issue.record("expected immediate network-changed abort")
        } catch let error as HTTPTransportError {
            #expect(error == .failed("network changed (en0 → utun4)"))
            let providerError = ProviderStreamError<AnthropicStreamError>.transport(error.description)
            #expect(providerError.isRetryable)
            #expect(providerError.isFastReconnect)
        }
        switchTask.cancel()
        accepted.continuation.finish()
        #expect(started.duration(to: .now) < .seconds(20))
        #expect(transport.poolGeneration == 2)
        await transport.shutdown()
    }

    @Test func `mid-stream stall watchdog aborts silent stream and recycles pool generation`() async throws {
        let headAndChunk = Array(
            "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\na\r\ndata: hi\n\n\r\n".utf8
        )
        let server = try HangingLoopbackServer(initialBytes: headAndChunk)
        defer { server.close() }

        let transport = AemiHTTPTransport(
            streamIdleTimeout: .milliseconds(150),
            monitorsNetwork: false,
            makeClient: { Self.loopbackClient() }
        )
        let url = try #require(URL(string: "http://127.0.0.1:\(server.port)/v1/messages"))
        let request = HTTPRequest(url: url, method: "POST", headers: [], body: Array("{}".utf8))

        let response = try await transport.send(request)
        #expect(response.status == 200)
        var chunks: [[UInt8]] = []
        do {
            for try await chunk in response.body {
                chunks.append(chunk)
            }
            Issue.record("expected mid-stream stall error")
        } catch let error as HTTPTransportError {
            #expect(error == .interrupted("stream stalled (no data for 150ms)"))
            let providerError = ProviderStreamError<AnthropicStreamError>.interrupted(error.description)
            #expect(providerError.isRetryable)
            #expect(providerError.isFastReconnect)
        }
        #expect(chunks.flatMap(\.self) == Array("data: hi\n\n".utf8))
        #expect(transport.poolGeneration == 2)
        await transport.shutdown()
    }

    private struct TwoShotLoopbackServer: Sendable {
        let port: UInt16
        private let listenFD: Int32
        private let task: Task<Void, Never>

        init(secondResponse: [UInt8]) throws {
            let (fd, port) = try LoopbackSocket.listen()
            self.listenFD = fd
            self.port = port
            self.task = Task {
                await BlockingThread.run {
                    if let first = BlockingThread.accept(fd) {
                        var buf = [UInt8](repeating: 0, count: 4_096)
                        _ = buf.withUnsafeMutableBytes { unsafe Darwin.read(first, $0.baseAddress, $0.count) }
                        Darwin.close(first)
                    }
                    if let second = BlockingThread.accept(fd) {
                        defer { Darwin.close(second) }
                        var buf = [UInt8](repeating: 0, count: 4_096)
                        _ = buf.withUnsafeMutableBytes { unsafe Darwin.read(second, $0.baseAddress, $0.count) }
                        _ = secondResponse.withUnsafeBytes { raw in
                            guard let base = raw.baseAddress else { return -1 }
                            return unsafe Darwin.write(second, base, secondResponse.count)
                        }
                    }
                }
            }
        }

        func close() {
            task.cancel()
            Darwin.close(listenFD)
        }
    }

    private struct HangingLoopbackServer: Sendable {
        let port: UInt16
        private let listenFD: Int32
        private let task: Task<Void, Never>

        init(initialBytes: [UInt8], onAccept: (@Sendable () -> Void)? = nil) throws {
            let (fd, port) = try LoopbackSocket.listen()
            self.listenFD = fd
            self.port = port
            self.task = Task {
                await BlockingThread.run {
                    guard let clientFD = BlockingThread.accept(fd) else { return }
                    defer { Darwin.close(clientFD) }
                    var buf = [UInt8](repeating: 0, count: 4_096)
                    _ = buf.withUnsafeMutableBytes { unsafe Darwin.read(clientFD, $0.baseAddress, $0.count) }
                    onAccept?()
                    if !initialBytes.isEmpty {
                        _ = initialBytes.withUnsafeBytes { raw in
                            guard let base = raw.baseAddress else { return -1 }
                            return unsafe Darwin.write(clientFD, base, initialBytes.count)
                        }
                    }
                    while true {
                        let n = buf.withUnsafeMutableBytes { unsafe Darwin.read(clientFD, $0.baseAddress, $0.count) }
                        if n <= 0 { break }
                    }
                }
            }
        }

        func close() {
            task.cancel()
            Darwin.close(listenFD)
        }
    }

    private enum LoopbackSocket {
        static func listen() throws -> (Int32, UInt16) {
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
            return (fd, UInt16(bigEndian: assigned.sin_port))
        }
    }
}
