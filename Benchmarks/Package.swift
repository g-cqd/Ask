// swift-tools-version: 6.4
import PackageDescription

// ask's benchmarks (ADR-0016), on ordo-one's package-benchmark. A separate package, so the shipping build
// never resolves the framework, and it depends on the parent by path, so it measures the working tree —
// the before and after of the change being made, not whatever was last pushed.
//
// Run: cd Benchmarks && BENCHMARK_DISABLE_JEMALLOC=1 swift package benchmark
// jemalloc (malloc metrics) does not build on macOS 27 yet; allocation counts come from tests instead.
let package = Package(
    name: "benchmarks",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(name: "Ask", path: ".."),
        .package(url: "https://github.com/ordo-one/package-benchmark", .upToNextMajor(from: "1.38.0")),
        // The same revision ask pins; SwiftPM resolves one revision per package.
        .package(url: "https://github.com/g-cqd/TerminalKit.git", revision: "cd957d18a2ec635430e2375feb02c33275a77f06"),
        // The same revision ask pins, for MCPStress's codec floor.
        .package(url: "https://github.com/g-cqd/AemiJSON.git", revision: "a4489d1cef03519606dcadcf622feeaf9579c737")
    ],
    targets: [
        .executableTarget(
            name: "SessionFileBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "AskAgentCore", package: "Ask"),
                .product(name: "AskTools", package: "Ask")
            ],
            path: "Benchmarks/SessionFileBenchmarks",
            plugins: [.plugin(name: "BenchmarkPlugin", package: "package-benchmark")]
        ),
        .executableTarget(
            name: "StreamBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "AskAI", package: "Ask")
            ],
            path: "Benchmarks/StreamBenchmarks",
            plugins: [.plugin(name: "BenchmarkPlugin", package: "package-benchmark")]
        ),
        .executableTarget(
            name: "RenderBenchmarks",
            dependencies: [
                .product(name: "Benchmark", package: "package-benchmark"),
                .product(name: "AskTUI", package: "Ask"),
                .product(name: "TerminalKitCodecs", package: "TerminalKit"),
                .product(name: "TerminalKitInput", package: "TerminalKit"),
                .product(name: "TerminalKitRender", package: "TerminalKit"),
                .product(name: "TerminalKitStyle", package: "TerminalKit"),
                .product(name: "TerminalKitText", package: "TerminalKit"),
                .product(name: "TerminalKitIO", package: "TerminalKit")
            ],
            path: "Benchmarks/RenderBenchmarks",
            plugins: [.plugin(name: "BenchmarkPlugin", package: "package-benchmark")]
        ),
        // Measures the real RenderPipeline, which is main-actor isolated: top-level code runs on the main actor,
        // which the benchmark framework's closures cannot.
        .executableTarget(
            name: "PipelineProbe",
            dependencies: [
                .product(name: "AskTUI", package: "Ask"),
                .product(name: "TerminalKitRender", package: "TerminalKit"),
                .product(name: "TerminalKitIO", package: "TerminalKit")
            ],
            path: "Benchmarks/PipelineProbe"
        ),
        // ADR-0170: what one more viewer of a live session costs the node (t150).
        .executableTarget(
            name: "ViewerProbe",
            dependencies: [
                .product(name: "AskTUI", package: "Ask"),
                .product(name: "TerminalKitRender", package: "TerminalKit")
            ],
            path: "Benchmarks/ViewerProbe"
        ),
        // MCP calls under stress (roadmap 0114): a plain executable, because its stdio and HTTP cases run child processes and compare each
        // layer with the floor beneath it. Run: swift run -c release MCPStress [calls]
        .executableTarget(
            name: "MCPStress",
            dependencies: [
                .product(name: "AskMCP", package: "Ask"),
                .product(name: "AskAI", package: "Ask"),
                .product(name: "AemiJSON", package: "AemiJSON")
            ],
            path: "Benchmarks/MCPStress"
        )
    ]
)
