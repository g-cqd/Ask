internal import AemiLisp
internal import AemiSeatbelt

/// A ``SandboxPolicy`` compiled through `AemiSeatbelt.SeatbeltConfig` into a parameterized Seatbelt profile (ADR-0035).
///
/// - **Paths are data.** Each is bound as a `-D name=value` parameter in `SeatbeltParameters` and referenced in the AST
///   via `SBStringExpr.param`; none is ever spliced into the profile's text, so no path can add a rule (ADR-0020).
/// - **Protections come last.** Seatbelt applies the last rule that matches, so denials follow every allowance
///   and a protected path inside a writable root stays protected.
/// - **Every ancestor of a protected path is guarded.** Denying `file-write-unlink` of each ancestor prevents renaming
///   a parent directory away to sidestep path rules.
public struct SeatbeltProfile: Sendable, Equatable {
    /// A named value the profile refers to.
    public struct Parameter: Sendable, Equatable {
        public let name: String
        public let value: String
    }

    private struct Compiler {
        var table = SeatbeltParameters()
        var ordinal = 0

        mutating func bind(_ prefix: String, _ value: String) -> SBParam {
            let param = SBParam("\(prefix)\(ordinal)")
            ordinal += 1
            table.bind(param, to: value)
            return param
        }

        mutating func pathFilter(for rule: SandboxRule, prefix: String) -> SBFilter {
            let expr = SBStringExpr.param(bind(prefix, rule.path))
            return switch rule.kind {
                case .literal: .literal(expr)
                case .subpath: .subpath(expr)
                case .prefix: .prefix(expr)
            }
        }

        mutating func rootFilters(_ paths: [String], prefix: String, literal: Bool = false) -> [SBFilter] {
            paths.map { path in
                let expr = SBStringExpr.param(bind(prefix, path))
                return literal ? .literal(expr) : .subpath(expr)
            }
        }

        mutating func buildBase(_ policy: SandboxPolicy) -> (SandboxAction, [SBStatement]) {
            if case .roots(let readable) = policy.read {
                var stmts = SeatbeltBase.statements
                if !readable.isEmpty {
                    stmts.append(.allow([.fileReadAll], filters: rootFilters(readable, prefix: "R")))
                }
                switch policy.network {
                    case .any: stmts.append(.allow(.networkAll))
                    case .localhost, .provider: stmts.append(.allow(.networkAll) { SBFilter.remote(.ip(.localhost)) })
                    case .none: break
                }
                if case .roots(let writable) = policy.write {
                    stmts.append(
                        .allow([.fileWriteAll], filters: rootFilters(writable, prefix: "W") + scratchWriteFilters)
                    )
                } else {
                    stmts.append(.allow(.fileWriteAll))
                }
                return (.deny, stmts)
            }
            var stmts: [SBStatement] = []
            switch policy.network {
                case .any: break
                case .none: stmts.append(.deny(.networkAll))
                case .localhost, .provider:
                    stmts.append(.deny(.networkAll))
                    stmts.append(.allow(.networkAll) { SBFilter.remote(.ip(.localhost)) })
            }
            if case .roots(let writable) = policy.write {
                stmts.append(.deny(.fileWriteAll))
                stmts.append(.allow([.fileWriteAll], filters: rootFilters(writable, prefix: "W") + scratchWriteFilters))
            }
            return (.allow, stmts)
        }

        mutating func appendProtections(_ policy: SandboxPolicy, into stmts: inout [SBStatement]) {
            if !policy.denyWrite.isEmpty {
                stmts.append(
                    .deny([.fileWriteAll], filters: policy.denyWrite.map { pathFilter(for: $0, prefix: "DW") })
                )
            }
            if !policy.denyRead.isEmpty {
                stmts.append(.deny([.fileReadAll], filters: policy.denyRead.map { pathFilter(for: $0, prefix: "DR") }))
            }
            let ancestors = policy.guardedAncestors
            if !ancestors.isEmpty {
                stmts.append(.deny([.fileWriteUnlink], filters: rootFilters(ancestors, prefix: "A", literal: true)))
            }
            if !policy.denyUnixSockets.isEmpty {
                let socketFilters = policy.denyUnixSockets.map { rule -> SBFilter in
                    let expr = SBStringExpr.param(bind("DU", rule.path))
                    return switch rule.kind {
                        case .literal: .remote(.unixLiteral(expr))
                        case .subpath: .remote(.unixSubpath(expr))
                        case .prefix: .remote(.unixSocket(pathFilter: .prefix, target: expr))
                    }
                }
                stmts.append(.deny([.networkOutbound], filters: socketFilters))
            }
            if policy.denyPasteboard {
                stmts.append(contentsOf: SeatbeltPreset.denyPasteboard)
            }
        }
    }

    public let text: String
    public let parameters: [Parameter]

    private static let scratchWriteFilters: [SBFilter] = [
        .literal("/dev/null"), .literal("/dev/zero"), .literal("/dev/tty"), .literal("/dev/dtracehelper"),
        .subpath("/private/tmp"), .subpath("/private/var/folders")
    ]

    /// Compiles `policy` using `AemiSeatbelt`.
    public init(_ policy: SandboxPolicy) {
        var compiler = Compiler()
        var (defaultAction, statements) = compiler.buildBase(policy)
        compiler.appendProtections(policy, into: &statements)
        let profile = SeatbeltConfig(.v1, default: defaultAction, parameters: compiler.table, statements: statements)
            .buildProfile()
        text =
            profile.statements.map { LispFormatter.format($0.toLispValue(), style: .compact) }.joined(separator: "\n")
            + "\n"
        parameters = compiler.table.bindings.map { Parameter(name: $0.name, value: $0.value) }
    }

    /// The arguments to `sandbox-exec` that apply this profile, before the command to run.
    public var arguments: [String] {
        parameters.flatMap { ["-D", "\($0.name)=\($0.value)"] } + ["-p", text]
    }
}
