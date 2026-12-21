// @dl:disable near-clone -- declarative scope metadata catalog
/// Capability scopes that an out-of-process Ask extension may request and that `AskExtensionPolicy` +
/// `ProcessExtensionHook` enforce per-hook-point, per-extension (ADR-0028, ADR-0123).
public enum AskExtensionScope: String, Codable, CaseIterable, Hashable, Sendable {
    public enum RiskTier: Int, Codable, Comparable, Sendable {
        case baseline = 0
        case standard = 1
        case elevated = 2

        public static func < (lhs: RiskTier, rhs: RiskTier) -> Bool { lhs.rawValue < rhs.rawValue }

        public var label: String {
            switch self {
                case .baseline: "Baseline"
                case .standard: "Session"
                case .elevated: "Sensitive"
            }
        }
    }

    // Tier 0 — Baseline
    case settingsOwn = "settings.own"
    case sessionObserve = "session.observe"

    // Tier 1 — Standard lifecycle & observation
    case toolsObserve = "tools.observe"
    case promptObserve = "prompt.observe"
    case runContinue = "run.continue"
    case compactionGuide = "compaction.guide"
    case threadsObserve = "threads.observe"

    // Tier 2 — Elevated mutation / blocking / external access
    case toolsBlock = "tools.block"
    case toolsRewrite = "tools.rewrite"
    case promptRewrite = "prompt.rewrite"
    case approvalsDecide = "approvals.decide"
    case networkAccess = "network.access"
    case filesystemRead = "filesystem.read"

    public var tier: RiskTier { descriptor.tier }
    public var isImplicit: Bool { descriptor.tier == .baseline }
    public var displayName: String { descriptor.name }
    public var consentSummary: String { descriptor.summary }

    public static let baselineSet: Set<AskExtensionScope> = Set(allCases.filter(\.isImplicit))

    private struct ScopeDescriptor {
        let tier: RiskTier
        let name: String
        let summary: String
    }

    private var descriptor: ScopeDescriptor {
        Self.catalog[self] ?? ScopeDescriptor(tier: .elevated, name: rawValue, summary: rawValue)
    }

    private static let catalog: [AskExtensionScope: ScopeDescriptor] = [
        .settingsOwn: .init(
            tier: .baseline,
            name: "Extension settings",
            summary: "Expose typed settings in Ask's configuration and persist per-extension values."
        ),
        .sessionObserve: .init(
            tier: .baseline,
            name: "Observe session lifecycle",
            summary: "Receive session start, end, waiting, and settings-change notifications."
        ),
        .toolsObserve: .init(
            tier: .standard,
            name: "Observe tool calls & results",
            summary: "Read tool names, arguments, and outputs without altering them."
        ),
        .promptObserve: .init(
            tier: .standard,
            name: "Observe submitted prompts",
            summary: "Inspect prompts entered by the user."
        ),
        .runContinue: .init(
            tier: .standard,
            name: "Continue runs after checks",
            summary: "Ask the agent loop to keep working when a verification check fails."
        ),
        .compactionGuide: .init(
            tier: .standard,
            name: "Guide compaction summaries",
            summary: "Append instructions to compaction prompts."
        ),
        .threadsObserve: .init(
            tier: .standard,
            name: "Observe parallel threads",
            summary: "Inspect thread start and merge lifecycle events."
        ),
        .toolsBlock: .init(
            tier: .elevated,
            name: "Block tool calls",
            summary: "Refuse tool invocations before execution with a policy reason."
        ),
        .toolsRewrite: .init(
            tier: .elevated,
            name: "Rewrite tool inputs & outputs",
            summary: "Modify tool arguments before execution or redact/transform tool outputs."
        ),
        .promptRewrite: .init(
            tier: .elevated,
            name: "Rewrite or block user prompts",
            summary: "Transform or reject messages submitted by the user."
        ),
        .approvalsDecide: .init(
            tier: .elevated,
            name: "Automate approval prompts",
            summary: "Pre-approve or deny sandbox and destructive tool approval prompts."
        ),
        .networkAccess: .init(
            tier: .elevated,
            name: "Network access",
            summary: "Allow the extension subprocess outbound network access (denied by default)."
        ),
        .filesystemRead: .init(
            tier: .elevated,
            name: "Read workspace files",
            summary: "Allow the extension subprocess read access to the active project directory."
        )
    ]
}
