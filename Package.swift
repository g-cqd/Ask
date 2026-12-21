// swift-tools-version: 6.4
import PackageDescription

let strictSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .enableUpcomingFeature("StrictMemorySafety"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .treatAllWarnings(as: .error),
    .unsafeFlags(["-Xfrontend", "-warn-long-expression-type-checking=500"])
]

let fuzzSettings: [SwiftSetting] =
    Context.environment["ASK_FUZZ"] == nil ? [] : [.unsafeFlags(["-sanitize=fuzzer", "-enable-testing"])]

let packageSettings: [SwiftSetting] = strictSettings + fuzzSettings

let package = Package(
    name: "Ask",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ask", targets: ["ask"]),
        .library(name: "AskAgentCore", targets: ["AskAgentCore"]),
        .library(name: "AskAI", targets: ["AskAI"]),
        .library(name: "AskMCP", targets: ["AskMCP"]),
        .library(name: "AskTools", targets: ["AskTools"]),
        .library(name: "AskTUI", targets: ["AskTUI"])
    ],
    dependencies: [
        .package(url: "https://github.com/g-cqd/TerminalKit.git", from: "0.1.5"),
        .package(url: "https://github.com/g-cqd/AemiJSON.git", from: "0.2.9"),
        .package(url: "https://github.com/g-cqd/Contracts.git", from: "0.2.8"),
        .package(url: "https://github.com/g-cqd/AemiLisp.git", from: "0.2.1"),
        .package(url: "https://github.com/g-cqd/AemiSeatbelt.git", from: "0.1.3"),
        .package(url: "https://github.com/g-cqd/AemiMCP.git", from: "0.1.5", traits: []),
        .package(url: "https://github.com/g-cqd/AemiRegex.git", from: "0.1.2"),
        .package(url: "https://github.com/g-cqd/AemiMarkdown.git", from: "0.2.0"),
        .package(url: "https://github.com/g-cqd/AemiMermaid.git", from: "0.1.2"),
        .package(url: "https://github.com/g-cqd/AemiHMMML.git", from: "0.1.5"),
        .package(url: "https://github.com/g-cqd/AemiHTML.git", from: "0.1.5"),
        .package(url: "https://github.com/g-cqd/AemiSearch.git", from: "0.2.6"),
        .package(url: "https://github.com/g-cqd/Aemi.git", from: "0.1.13"),
        .package(url: "https://github.com/g-cqd/AemiHTTP.git", from: "0.1.18"),
        .package(url: "https://github.com/g-cqd/Basalt.git", from: "0.3.6", traits: []),
        .package(url: "https://github.com/g-cqd/Obfuscation.git", from: "0.1.2"),
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", .upToNextMinor(from: "1.0.2")),
        .package(url: "https://github.com/apple/swift-argument-parser.git", .upToNextMinor(from: "1.8.2"))
    ],
    targets: [
        .target(
            name: "AskCore",
            dependencies: [.product(name: "AemiJSON", package: "AemiJSON")],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskAgentCore",
            dependencies: [
                "AskAI", .product(name: "Contracts", package: "Contracts"),
                .product(name: "AemiSeatbelt", package: "AemiSeatbelt"),
                .product(name: "AemiLisp", package: "AemiLisp"),
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiIO", package: "Aemi"),
                "AskCore",
                .product(name: "AemiRegex", package: "AemiRegex"),
                .product(name: "AemiDiff", package: "Aemi"),
                .product(name: "AemiKernels", package: "Aemi"),
                .product(name: "AemiArgon2", package: "Aemi"), .product(name: "AemiSearch", package: "AemiSearch"),
                .product(name: "AemiVector", package: "AemiSearch"),
                .product(name: "AemiFrontMatter", package: "AemiHMMML"),
                .product(name: "AemiHMMMLCore", package: "AemiHMMML"), .product(name: "AemiTOML", package: "AemiHMMML"),
                .product(name: "AemiYAML", package: "AemiHMMML")
            ],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskAI",
            dependencies: [
                "AskCore", .product(name: "Contracts", package: "Contracts"),
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiMCP", package: "AemiMCP"),
                .product(name: "HTTPClient", package: "AemiHTTP"), .product(name: "HTTPCore", package: "AemiHTTP"),
                .product(name: "HTTPDeflate", package: "AemiHTTP"),
                .product(name: "HTTPTransport", package: "AemiHTTP"),
                .product(name: "ObfuscationRuntime", package: "Obfuscation"),
                .product(name: "AemiRegex", package: "AemiRegex"), .product(name: "AemiRuntime", package: "Aemi")
            ],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskApple",
            dependencies: ["AskAI", "AskAgentCore", .product(name: "AemiJSON", package: "AemiJSON")],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskBasalt",
            dependencies: [
                "AskAI", "AskAgentCore",
                .product(name: "BasaltCore", package: "Basalt"),
                .product(name: "BasaltEngine", package: "Basalt"),
                .product(name: "BasaltFormats", package: "Basalt"),
                .product(name: "AemiJSON", package: "AemiJSON")
            ],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskMCP",
            dependencies: ["AskAI", .product(name: "AemiMCP", package: "AemiMCP")],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskTools",
            dependencies: [
                "AskAgentCore", .product(name: "Contracts", package: "Contracts"),
                .product(name: "AemiSeatbelt", package: "AemiSeatbelt"),
                .product(name: "AemiLisp", package: "AemiLisp"), "AskAI", "AskCodemode", "AskCore",
                "AskMCP", .product(name: "AemiMCP", package: "AemiMCP"),
                .product(name: "AemiDiff", package: "Aemi"),
                .product(name: "AemiKernel", package: "Aemi"), .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiJSONRPC", package: "AemiJSON"), .product(name: "AemiSearch", package: "AemiSearch"),
                .product(name: "AemiHTML", package: "AemiHTML"),
                .product(name: "AemiIO", package: "Aemi"), .product(name: "AemiRuntime", package: "Aemi"),
                .product(name: "Subprocess", package: "swift-subprocess")
            ],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskTUI",
            dependencies: [
                "AskCore", .product(name: "Contracts", package: "Contracts"),
                .product(name: "AemiKernel", package: "Aemi"),
                .product(name: "TerminalKitCodecs", package: "TerminalKit"),
                .product(name: "TerminalKitIO", package: "TerminalKit"),
                .product(name: "TerminalKitInput", package: "TerminalKit"),
                .product(name: "TerminalKitRender", package: "TerminalKit"),
                .product(name: "TerminalKitStyle", package: "TerminalKit"),
                .product(name: "TerminalKitText", package: "TerminalKit"),
                .product(name: "TerminalKitMarkdown", package: "TerminalKit"),
                .product(name: "AemiMarkdown", package: "AemiMarkdown"),
                .product(name: "AemiMermaidSyntax", package: "AemiMermaid"),
                .product(name: "AemiMermaidScene", package: "AemiMermaid"),
                .product(name: "AemiMermaidLayout", package: "AemiMermaid"),
                .product(name: "AemiMermaidText", package: "AemiMermaid"),
                .product(name: "AemiRegex", package: "AemiRegex"), .product(name: "AemiText", package: "Aemi"),
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiLexers", package: "Aemi")
            ],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskSession",
            dependencies: [
                .product(name: "AemiSearch", package: "AemiSearch"), .product(name: "Contracts", package: "Contracts"),
                "AskAI", "AskAgentCore", "AskApple", "AskBasalt", "AskCore", "AskGateway", "AskTools", "AskTUI",
                .product(name: "AemiMCP", package: "AemiMCP"), .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "TerminalKitInput", package: "TerminalKit"),
                .product(name: "AemiRuntime", package: "Aemi")
            ],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskCodemode",
            dependencies: [
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiJSONRPC", package: "AemiJSON"),
                .product(name: "AemiIO", package: "Aemi"), .product(name: "AemiRuntime", package: "Aemi")
            ],
            swiftSettings: packageSettings
        ),
        // ADR-0170: the gateway's channels and protocol, shared by ask's node side and the gateway; Apple's CryptoKit only.
        .target(
            name: "AskGateway",
            dependencies: ["AskCore", .product(name: "AemiJSON", package: "AemiJSON")],
            swiftSettings: packageSettings
        ),
        .target(
            name: "AskACP",
            dependencies: [
                "AskTUI",
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiJSONRPC", package: "AemiJSON"),
                .product(name: "AemiIO", package: "Aemi"), .product(name: "AemiRuntime", package: "Aemi")
            ],
            swiftSettings: packageSettings
        ),
        .executableTarget(
            name: "ask",
            dependencies: [
                "AskSession", "AskACP", "AskAI", "AskAgentCore", "AskApple", "AskBasalt", "AskCodemode", "AskCore",
                "AskGateway", "AskTools", "AskTUI", .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            path: "Sources/ask",
            swiftSettings: packageSettings,
            linkerSettings: [
                .unsafeFlags(
                    ["-Xlinker", "-order_file", "-Xlinker", Context.packageDirectory + "/Scripts/ask-startup.order"],
                    .when(configuration: .release)
                )
            ]
        ),
        .testTarget(
            name: "AskCoreTests",
            dependencies: [
                "AskCore", .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiRegex", package: "AemiRegex")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskAgentCoreTests",
            dependencies: [
                "AskAgentCore", "AskAI", "AskCore", .product(name: "AemiIO", package: "Aemi"),
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiTestKit", package: "Aemi"),
                .product(name: "AemiSearch", package: "AemiSearch")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskAppleTests",
            dependencies: ["AskApple", "AskAI", "AskAgentCore"],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskBasaltTests",
            dependencies: [
                "AskBasalt", "AskAI", "AskAgentCore",
                .product(name: "BasaltEngine", package: "Basalt"),
                .product(name: "AemiJSON", package: "AemiJSON")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskAITests",
            dependencies: [
                "AskAI", "AskCore", .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "HTTPClient", package: "AemiHTTP"),
                .product(name: "HTTPDeflate", package: "AemiHTTP")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskMCPTests",
            dependencies: [
                "AskMCP", "AskAI", .product(name: "AemiMCP", package: "AemiMCP")
            ],
            exclude: ["Fixtures"],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskCodemodeTests",
            dependencies: [
                "AskCodemode", .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiJSONRPC", package: "AemiJSON")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskACPTests",
            dependencies: [
                "AskACP", "AskTUI", .product(name: "AemiJSON", package: "AemiJSON"),
                .product(name: "AemiJSONRPC", package: "AemiJSON")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskGatewayTests",
            dependencies: ["AskGateway", "AskCore", .product(name: "AemiJSON", package: "AemiJSON")],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskSessionTests",
            dependencies: [
                "AskSession", "AskAgentCore", "AskAI", "AskCore", "AskGateway", "AskTools", "AskTUI",
                .product(name: "TerminalKitIO", package: "TerminalKit"),
                .product(name: "AemiSearch", package: "AemiSearch"),
                .product(name: "AemiVector", package: "AemiSearch"), .product(name: "AemiTestKit", package: "Aemi")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskToolsTests",
            dependencies: [
                "AskTools", "AskAgentCore", "AskAI", "AskCodemode", "AskMCP",
                .product(name: "AemiMCP", package: "AemiMCP"),
                .product(name: "AemiTestKit", package: "Aemi"), .product(name: "AemiRegex", package: "AemiRegex"),
                .product(name: "AemiJSON", package: "AemiJSON"), .product(name: "AemiJSONRPC", package: "AemiJSON")
            ],
            swiftSettings: packageSettings
        ),
        .testTarget(
            name: "AskTUITests",
            dependencies: [
                "AskTUI", "AskCore", "AskGateway", .product(name: "AemiLexers", package: "Aemi"),
                .product(name: "TerminalKitIO", package: "TerminalKit"),
                .product(name: "TerminalKitCore", package: "TerminalKit"),
                .product(name: "TerminalKitCodecs", package: "TerminalKit"),
                .product(name: "TerminalKitInput", package: "TerminalKit"),
                .product(name: "TerminalKitRender", package: "TerminalKit"),
                .product(name: "TerminalKitStyle", package: "TerminalKit"),
                .product(name: "TerminalKitText", package: "TerminalKit"),
                .product(name: "TerminalKitMarkdown", package: "TerminalKit"),
                .product(name: "AemiMarkdown", package: "AemiMarkdown")
            ],
            swiftSettings: packageSettings
        )
    ]
)
