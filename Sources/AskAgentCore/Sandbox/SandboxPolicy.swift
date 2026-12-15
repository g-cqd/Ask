/// What a run may touch: the network, where it may write, and the paths it may neither read nor write (ADR-0035).
///
/// Policies narrow and never widen. The effective policy for a call is the intersection of the layers it sits in,
/// and only the user, by flag or configuration, ever makes one wider. Reading is a deny list unless `read` names
/// roots: then only those, the system's own directories and scratch space can be read (roadmap 0042), and commands
/// run on a deny-default Seatbelt base (``SeatbeltBase``).
public struct SandboxPolicy: Sendable, Equatable {
    /// How far the network reaches, from nowhere to anywhere. Ordered, so the narrower of two is the lesser. `provider` reaches the
    /// model providers' servers only, through ask's local proxy (roadmap 0021): Seatbelt cannot name a host, so a command under it may
    /// reach localhost alone, and the proxy decides the rest.
    public enum Network: Int, Sendable, Equatable, Comparable, CustomStringConvertible {
        case none, localhost, provider, any

        /// The spelling a configuration file and the `--network` flag use.
        public var description: String {
            switch self {
                case .none: "none"
                case .localhost: "localhost"
                case .provider: "provider"
                case .any: "any"
            }
        }

        /// The level a configuration file or flag names, or nil for anything else.
        public init?(named name: String) {
            switch name {
                case "none": self = .none
                case "localhost": self = .localhost
                case "provider": self = .provider
                case "any": self = .any
                default: return nil
            }
        }

        public static func < (left: Network, right: Network) -> Bool { left.rawValue < right.rawValue }
    }

    public var network: Network
    public var write: PathScope
    /// Where reading is allowed besides ``systemReadRoots``. `anywhere` keeps reading a deny list.
    public var read: PathScope
    /// Paths that may not be read. Everything here is also unwritable: a path that cannot be read but could be
    /// moved away, or replaced, protects nothing.
    public private(set) var denyRead: [SandboxRule]
    /// Paths that may not be written, renamed or removed.
    public private(set) var denyWrite: [SandboxRule]
    /// Unix-domain socket paths that sandboxed commands may never `connect()` to (`network-outbound` in Seatbelt, which `file-read*`
    /// and `file-write*` do not cover on XNU): ask's own `gateway` viewer sockets and `peers` inter-session sockets.
    public private(set) var denyUnixSockets: [SandboxRule]
    /// The rules of ``denyRead`` and ``denyWrite`` a call's request may ask the person to lift (security audit 2026-10-29): places that
    /// run outside ask later, and other tools' credentials. The rest, ask's own directories, are never lifted.
    public private(set) var askable: [SandboxRule]
    /// Blocks background clipboard snooping via `com.apple.pasteboard.1` (`pbpaste` / `NSPasteboard.general`) inside Seatbelt.
    public var denyPasteboard: Bool

    // @dl:disable near-clone -- memberwise initialiser assigns stored properties directly
    /// A policy. `denyRead` is added to `denyWrite`.
    public init(
        network: Network = .any,
        write: PathScope = .anywhere,
        read: PathScope = .anywhere,
        // @dl:accept -- a memberwise initialiser or a field table reads like any other of its kind; the fields are the data
        denyRead: [SandboxRule] = [],
        denyWrite: [SandboxRule] = [],
        denyUnixSockets: [SandboxRule] = [],
        askable: [SandboxRule] = [],
        denyPasteboard: Bool = false
    ) {
        self.askable = askable
        self.network = network
        self.write = write
        self.read = read
        self.denyRead = denyRead
        self.denyWrite = denyWrite + denyRead.filter { !denyWrite.contains($0) }
        self.denyUnixSockets = denyUnixSockets
        self.denyPasteboard = denyPasteboard
    }
    // @dl:enable near-clone

    /// Nothing is restricted. For tests, and for a run the user asked to be unsandboxed.
    public static let unrestricted = SandboxPolicy()

    /// Whether the policy restricts anything at all.
    public var isUnrestricted: Bool { self == .unrestricted }

    /// What both policies allow, and nothing more.
    public func intersecting(_ other: SandboxPolicy) -> SandboxPolicy {
        SandboxPolicy(
            network: Swift.min(network, other.network),
            write: write.intersecting(other.write),
            read: read.intersecting(other.read),
            denyRead: Self.union(denyRead, other.denyRead),
            denyWrite: Self.union(denyWrite, other.denyWrite),
            denyUnixSockets: Self.union(denyUnixSockets, other.denyUnixSockets),
            askable: Self.union(askable, other.askable),
            denyPasteboard: denyPasteboard || other.denyPasteboard
        )
    }

    /// The askable rule that protects `root` from `capability`, if one does: what a request for `root` must ask about.
    func askableRule(protecting root: String, from capability: SandboxCapability) -> SandboxRule? {
        let rules = capability == .read ? denyRead : denyWrite
        return askable.first { rule in rule.matches(root) && rules.contains(rule) }
    }

    /// This policy with the askable rules protecting `roots` from `capability` lifted, once the person allowed it. Reading a
    /// protected place does not make it writable, and non-askable rules (ask's own directories) stay locked per ``SandboxProofs``.
    func lifting(_ roots: [String], for capability: SandboxCapability) -> SandboxPolicy {
        let askableSet = Set(askable)
        let requested = Set(roots.compactMap { askableRule(protecting: $0, from: capability) })
        guard !requested.isEmpty else { return self }
        func staysLocked(_ rule: SandboxRule) -> Bool {
            SandboxProofs.grantPreservesNonAskableLocks(
                wasDenied: 1,
                isAskable: askableSet.contains(rule) ? 1 : 0,
                requestedLift: requested.contains(rule) ? 1 : 0
            ) == 1
        }
        var copy = self
        if capability == .read { copy.denyRead = copy.denyRead.filter(staysLocked) }
        if capability == .write { copy.denyWrite = copy.denyWrite.filter(staysLocked) }
        return copy
    }

    private static func union(_ left: [SandboxRule], _ right: [SandboxRule]) -> [SandboxRule] {
        left + right.filter { !left.contains($0) }
    }

    /// Whether `capability` may touch `path`: canonicalized first, relative to `directory`.
    ///
    /// A path that cannot be resolved is refused: not knowing where it leads is not a reason to allow it.
    public func authorize(_ capability: SandboxCapability, path: String, relativeTo directory: String)
        -> SandboxDecision
    {
        guard let canonical = CanonicalPath.of(path, relativeTo: directory) else {
            return .denied(capability, "\(path) cannot be resolved to a real location, so it is not allowed.")
        }
        return authorize(capability, canonical: canonical)
    }

    /// Whether `capability` is allowed on `canonical`, a path ``CanonicalPath`` has already resolved: for a caller that resolves many
    /// paths sharing their folders once each, as the `@` picker's listing does.
    public func authorize(_ capability: SandboxCapability, canonical: String) -> SandboxDecision {
        switch capability {
            case .read:
                if let refused = Self.refusal(.read, by: denyRead, for: canonical, verb: "read") { return refused }
                let folded = canonical.lowercased()
                return read.contains(canonical) || Self.systemReadRules.contains { $0.matches(folded: folded) }
                    ? .allowed : .denied(.read, "\(canonical) is outside the places this run may read.")
            case .write:
                if let refused = Self.refusal(.write, by: denyWrite, for: canonical, verb: "written") { return refused }
                return write.contains(canonical)
                    ? .allowed : .denied(.write, "\(canonical) is outside the places this run may write.")
            case .network:
                return .allowed
        }
    }

    /// ``systemReadRoots`` as rules, made once.
    static let systemReadRules = systemReadRoots.map { SandboxRule($0, .subpath) }

    /// What a restricted-read run can always read: the system, the developer tools it ships with, Homebrew, and scratch
    /// space. Canonical spellings (`/etc` is `/private/etc`). Probed with SwiftPM, git, Python, curl, cc and make.
    // @dl:accept -- a table of paths: the list is the data, and it matches other string tables only as literals
    public static let systemReadRoots = [
        "/bin", "/sbin", "/usr", "/System", "/Library", "/private/etc", "/private/var/db", "/dev", "/opt/homebrew",
        "/Applications/Xcode.app", "/private/tmp", "/private/var/folders"
    ]

    /// The refusal for `canonical` when one of `rules` covers it, naming the rule.
    private static func refusal(
        _ capability: SandboxCapability,
        by rules: [SandboxRule],
        for canonical: String,
        verb: String
    ) -> SandboxDecision? {
        let folded = canonical.lowercased()
        return rules.first { $0.matches(folded: folded) }
            .map {
                .denied(capability, "\(canonical) is protected: \(describe($0)) cannot be \(verb).")
            }
    }

    /// `rule`, as a sentence fragment: `/Users/g/.aws and everything under it`, `/Users/g/.ssh/id_rsa`, or
    /// `everything named /Users/g/Library/WebKit/studio.aemi.sunset…`.
    static func describe(_ rule: SandboxRule) -> String {
        switch rule.kind {
            case .literal: rule.path
            case .subpath: "\(rule.path) and everything under it"
            case .prefix: "everything named \(rule.path)…"
        }
    }
}

extension SandboxPolicy {
    /// Every directory above a protected path, nearest the root last: the ones a rename could carry a protected
    /// path away inside (see ``SeatbeltProfile``). Not `/` itself, which no one renames.
    public var guardedAncestors: [String] {
        var seen = Set<String>()
        var ancestors: [String] = []
        for rule in denyWrite {
            var parts = rule.path.split(separator: "/").map(String.init)
            parts.removeLast()
            while !parts.isEmpty {
                let ancestor = "/" + parts.joined(separator: "/")
                if seen.insert(ancestor.lowercased()).inserted { ancestors.append(ancestor) }
                parts.removeLast()
            }
        }
        return ancestors
    }
}
