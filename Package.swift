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

func aemi(_ name: String) -> Target.Dependency { .product(name: name, package: "Aemi") }
func dep(_ name: String, _ pkg: String) -> Target.Dependency { .product(name: name, package: pkg) }
func tk(_ name: String) -> Target.Dependency { .product(name: name, package: "TerminalKit") }
let tkUI: [Target.Dependency] = [
    tk("TerminalKitIO"), tk("TerminalKitCore"), tk("TerminalKitCodecs"), tk("TerminalKitInput"),
    tk("TerminalKitRender"), tk("TerminalKitStyle"), tk("TerminalKitText"), tk("TerminalKitMarkdown")
]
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
        .package(url: "https://github.com/g-cqd/TerminalKit.git", from: "0.1.7"),
        .package(url: "https://github.com/g-cqd/AemiJSON.git", from: "0.2.13"),
        .package(url: "https://github.com/g-cqd/Contracts.git", from: "0.2.9"),
        .package(url: "https://github.com/g-cqd/AemiLisp.git", from: "0.2.2"),
        .package(url: "https://github.com/g-cqd/AemiSeatbelt.git", from: "0.1.4"),
        .package(url: "https://github.com/g-cqd/AemiMCP.git", from: "0.1.8", traits: []),
        .package(url: "https://github.com/g-cqd/AemiRegex.git", from: "0.1.4"),
        .package(url: "https://github.com/g-cqd/AemiMarkdown.git", from: "0.3.3"),
        .package(url: "https://github.com/g-cqd/AemiMermaid.git", from: "0.1.3"),
        .package(url: "https://github.com/g-cqd/AemiHMMML.git", from: "0.1.7"),
        .package(url: "https://github.com/g-cqd/AemiHTML.git", from: "0.1.7"),
        .package(url: "https://github.com/g-cqd/AemiSearch.git", from: "0.2.9"),
        .package(url: "https://github.com/g-cqd/Aemi.git", from: "0.1.15"),
        .package(url: "https://github.com/g-cqd/AemiHTTP.git", from: "0.1.21"),
        .package(url: "https://github.com/g-cqd/Basalt.git", from: "0.3.17", traits: []),
        .package(url: "https://github.com/g-cqd/Obfuscation.git", from: "0.1.3"),
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", .upToNextMinor(from: "1.0.2")),
        .package(url: "https://github.com/apple/swift-argument-parser.git", .upToNextMinor(from: "1.8.2"))
    ],
    targets: [
        .target(
            name: "AskCore",
            dependencies: [dep("AemiJSON", "AemiJSON")]
        ),
        .target(
            name: "AskAgentCore",
            dependencies: [
                "AskAI", dep("Contracts", "Contracts"),
                dep("AemiSeatbelt", "AemiSeatbelt"),
                dep("AemiLisp", "AemiLisp"),
                dep("AemiJSON", "AemiJSON"), aemi("AemiIO"),
                "AskCore",
                dep("AemiRegex", "AemiRegex"),
                aemi("AemiDiff"),
                aemi("AemiKernels"),
                aemi("AemiArgon2"), dep("AemiSearch", "AemiSearch"),
                dep("AemiVector", "AemiSearch"),
                dep("AemiFrontMatter", "AemiHMMML"),
                dep("AemiHMMMLCore", "AemiHMMML"), dep("AemiTOML", "AemiHMMML"),
                dep("AemiYAML", "AemiHMMML")
            ]
        ),
        .target(
            name: "AskAI",
            dependencies: [
                "AskCore", dep("Contracts", "Contracts"),
                dep("AemiJSON", "AemiJSON"), dep("AemiMCP", "AemiMCP"),
                dep("HTTPClient", "AemiHTTP"), dep("HTTPCore", "AemiHTTP"),
                dep("HTTPDeflate", "AemiHTTP"),
                dep("HTTPTransport", "AemiHTTP"),
                dep("ObfuscationRuntime", "Obfuscation"),
                dep("AemiRegex", "AemiRegex"), aemi("AemiRuntime")
            ]
        ),
        .target(
            name: "AskApple",
            dependencies: ["AskAI", "AskAgentCore", dep("AemiJSON", "AemiJSON")]
        ),
        .target(
            name: "AskBasalt",
            dependencies: [
                "AskAI", "AskAgentCore",
                dep("BasaltCore", "Basalt"),
                dep("BasaltEngine", "Basalt"),
                dep("BasaltFormats", "Basalt"),
                dep("AemiJSON", "AemiJSON")
            ]
        ),
        .target(
            name: "AskMCP",
            dependencies: ["AskAI", dep("AemiMCP", "AemiMCP")]
        ),
        .target(
            name: "AskTools",
            dependencies: [
                "AskAgentCore", dep("Contracts", "Contracts"),
                dep("AemiSeatbelt", "AemiSeatbelt"),
                dep("AemiLisp", "AemiLisp"), "AskAI", "AskCodemode", "AskCore",
                "AskMCP", dep("AemiMCP", "AemiMCP"),
                aemi("AemiDiff"),
                aemi("AemiKernel"), dep("AemiJSON", "AemiJSON"),
                dep("AemiJSONRPC", "AemiJSON"), dep("AemiSearch", "AemiSearch"),
                dep("AemiHTML", "AemiHTML"),
                aemi("AemiIO"), aemi("AemiRuntime"),
                dep("Subprocess", "swift-subprocess")
            ]
        ),
        .target(
            name: "AskTUI",
            dependencies: [
                "AskCore", dep("Contracts", "Contracts"),
                aemi("AemiKernel"),
                tk("TerminalKitCodecs"),
                tk("TerminalKitIO"),
                tk("TerminalKitInput"),
                tk("TerminalKitRender"),
                tk("TerminalKitStyle"),
                tk("TerminalKitText"),
                tk("TerminalKitMarkdown"),
                dep("AemiMarkdown", "AemiMarkdown"),
                dep("AemiMermaidSyntax", "AemiMermaid"),
                dep("AemiMermaidScene", "AemiMermaid"),
                dep("AemiMermaidLayout", "AemiMermaid"),
                dep("AemiMermaidText", "AemiMermaid"),
                dep("AemiRegex", "AemiRegex"), aemi("AemiText"),
                dep("AemiJSON", "AemiJSON"), aemi("AemiLexers")
            ]
        ),
        .target(
            name: "AskSession",
            dependencies: [
                dep("AemiSearch", "AemiSearch"), dep("Contracts", "Contracts"),
                "AskAI", "AskAgentCore", "AskApple", "AskBasalt", "AskCore", "AskGateway", "AskTools", "AskTUI",
                dep("AemiMCP", "AemiMCP"), dep("AemiJSON", "AemiJSON"),
                tk("TerminalKitInput"),
                aemi("AemiRuntime")
            ]
        ),
        .target(
            name: "AskCodemode",
            dependencies: [
                dep("AemiJSON", "AemiJSON"), dep("AemiJSONRPC", "AemiJSON"),
                aemi("AemiIO"), aemi("AemiRuntime")
            ]
        ),
        // ADR-0170: the gateway's channels and protocol, shared by ask's node side and the gateway; Apple's CryptoKit only.
        .target(
            name: "AskGateway",
            dependencies: ["AskCore", dep("AemiJSON", "AemiJSON")]
        ),
        .target(
            name: "AskACP",
            dependencies: [
                "AskTUI",
                dep("AemiJSON", "AemiJSON"), dep("AemiJSONRPC", "AemiJSON"),
                aemi("AemiIO"), aemi("AemiRuntime")
            ]
        ),
        .executableTarget(
            name: "ask",
            dependencies: [
                "AskSession", "AskACP", "AskAI", "AskAgentCore", "AskApple", "AskBasalt", "AskCodemode", "AskCore",
                "AskGateway", "AskTools", "AskTUI", dep("AemiJSON", "AemiJSON"),
                dep("ArgumentParser", "swift-argument-parser")
            ],
            path: "Sources/ask",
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
                "AskCore", dep("AemiJSON", "AemiJSON"),
                dep("AemiRegex", "AemiRegex")
            ]
        ),
        .testTarget(
            name: "AskAgentCoreTests",
            dependencies: [
                "AskAgentCore", "AskAI", "AskCore", aemi("AemiIO"),
                dep("AemiJSON", "AemiJSON"), aemi("AemiTestKit"),
                dep("AemiSearch", "AemiSearch")
            ]
        ),
        .testTarget(
            name: "AskAppleTests",
            dependencies: ["AskApple", "AskAI", "AskAgentCore"]
        ),
        .testTarget(
            name: "AskBasaltTests",
            dependencies: [
                "AskBasalt", "AskAI", "AskAgentCore",
                dep("BasaltEngine", "Basalt"),
                dep("AemiJSON", "AemiJSON")
            ]
        ),
        .testTarget(
            name: "AskAITests",
            dependencies: [
                "AskAI", "AskCore", dep("AemiJSON", "AemiJSON"),
                dep("HTTPClient", "AemiHTTP"),
                dep("HTTPDeflate", "AemiHTTP")
            ]
        ),
        .testTarget(
            name: "AskMCPTests",
            dependencies: [
                "AskMCP", "AskAI", dep("AemiMCP", "AemiMCP")
            ],
            exclude: ["Fixtures"]
        ),
        .testTarget(
            name: "AskCodemodeTests",
            dependencies: [
                "AskCodemode", dep("AemiJSON", "AemiJSON"),
                dep("AemiJSONRPC", "AemiJSON")
            ]
        ),
        .testTarget(
            name: "AskACPTests",
            dependencies: [
                "AskACP", "AskTUI", dep("AemiJSON", "AemiJSON"),
                dep("AemiJSONRPC", "AemiJSON")
            ]
        ),
        .testTarget(
            name: "AskGatewayTests",
            dependencies: ["AskGateway", "AskCore", dep("AemiJSON", "AemiJSON")]
        ),
        .testTarget(
            name: "AskSessionTests",
            dependencies: [
                "AskSession", "AskAgentCore", "AskAI", "AskCore", "AskGateway", "AskTools", "AskTUI",
                tk("TerminalKitIO"),
                dep("AemiSearch", "AemiSearch"),
                dep("AemiVector", "AemiSearch"), aemi("AemiTestKit")
            ]
        ),
        .testTarget(
            name: "AskToolsTests",
            dependencies: [
                "AskTools", "AskAgentCore", "AskAI", "AskCodemode", "AskMCP",
                dep("AemiMCP", "AemiMCP"),
                aemi("AemiTestKit"), dep("AemiRegex", "AemiRegex"),
                dep("AemiJSON", "AemiJSON"), dep("AemiJSONRPC", "AemiJSON")
            ]
        ),
        .testTarget(
            name: "AskTUITests",
            dependencies: [
                "AskTUI", "AskCore", "AskGateway", aemi("AemiLexers"),

                dep("AemiMarkdown", "AemiMarkdown")
            ] + tkUI
        )
    ]
)

for target in package.targets where !target.name.hasPrefix("C") {
    let hasKernel = target.dependencies.contains {
        if case .productItem(name: "AemiKernel", _, _, _) = $0 { true } else { false }
    }
    if !hasKernel { target.dependencies.append(aemi("AemiKernel")) }
    if target.swiftSettings == nil { target.swiftSettings = packageSettings }
}
