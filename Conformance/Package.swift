// swift-tools-version: 6.4
// The MCP conformance suite's client side (roadmap 0123, step 1): a client on AskMCP that the official suite
// (`@modelcontextprotocol/conformance`) runs against its test servers. Apart from ask's own package so ask ships none of it.
import PackageDescription

let package = Package(
    name: "conformance",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(name: "Ask", path: ".."),
        .package(
            url: "https://github.com/g-cqd/AemiMCP.git",
            revision: "6bbafd5fe113b4c5783d6c48915d57103f06dc82",
            traits: []
        )
    ],
    targets: [
        .executableTarget(
            name: "mcp-conformance-client",
            dependencies: [
                .product(name: "AskMCP", package: "Ask"), .product(name: "AskAI", package: "Ask"),
                .product(name: "AemiMCP", package: "AemiMCP")
            ],
            path: "Sources/mcp-conformance-client"
        )
    ]
)
