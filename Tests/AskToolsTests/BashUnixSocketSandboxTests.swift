import AskAI
import AskAgentCore
import Darwin
import Foundation
import Testing

@testable import AskTools

@Suite(
    "Seatbelt network-outbound unix-socket rules block sandboxed commands from connecting to ask's gateway and peer IPC sockets"
)
struct BashUnixSocketSandboxTests {
    @Test func `a sandboxed command cannot connect to ask's gateway viewer or inter-session peer AF_UNIX sockets`()
        async throws
    {
        let world = try SandboxWorld()
        let context = ToolContext(workingDirectory: world.workspace, sandbox: world.policy)
        for folder in [world.state + "/gateway/viewers", world.state + "/peers"] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let shortLink = "/tmp/ask-sbtest-\(UUID().uuidString.prefix(8))"
            _ = unlink(shortLink)
            try FileManager.default.createSymbolicLink(atPath: shortLink, withDestinationPath: folder)
            defer { _ = unlink(shortLink) }
            let sock = shortLink + "/probe.s"
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            #expect(fd >= 0)
            defer {
                close(fd)
                _ = unlink(sock)
            }
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(sock.utf8)
            withUnsafeMutableBytes(of: &addr.sun_path) { raw in
                for (i, b) in bytes.enumerated() { raw[i] = b }
            }
            let bound = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 && listen(fd, 2) == 0
                }
            }
            #expect(bound)
            let cmd = "python3 -c 'import socket; s=socket.socket(socket.AF_UNIX); s.connect(\"\(sock)\")'"
            let quoted = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let out = await BashTool()
                .run(
                    world.input(#"{"command":"\#(quoted)","shell":"/bin/bash"}"#),
                    in: context
                )
            #expect(
                out.isError && out.content.contains("Operation not permitted"),
                "must block AF_UNIX connect to \(folder)"
            )
        }
    }
}
