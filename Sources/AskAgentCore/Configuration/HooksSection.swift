/// The `hooks` section of a configuration file (roadmap 0192, ADR-0143). `maxContinues` only from the person's own file; the check and its
/// deadline also from a trusted project's, since the right command is the repository's.
public struct HooksSection: Sendable, Equatable, CustomStringConvertible, LayeredSection {
    /// `hooks.maxContinues`: how many times hooks may continue one run that would have ended; each also counts against the turn limit.
    public var maxContinues: Int?
    /// `hooks.check`: a command run when a run that changed things would end (``CheckHook``); its failure is sent back to the model.
    public var check: String?
    /// `hooks.checkTimeout`: how many seconds the check may take before it is stopped and the run simply ends.
    public var checkTimeout: Int?

    public static let noLimit = -1
    /// Uncapped by default unless `hooks.maxContinues` is explicitly configured.
    public static let defaultMaxContinues = Int.max
    /// The check's deadline when nothing says, and the most: the `bash` tool's own limit (the owner's choice, 2026-11-02).
    public static let defaultCheckSeconds = 600

    // @dl:accept -- every section of the file is decoded and layered by the same idiom; its keys are the data
    public init(maxContinues: Int? = nil, check: String? = nil, checkTimeout: Int? = nil) {
        self.maxContinues = maxContinues
        self.check = check
        self.checkTimeout = checkTimeout
    }

    /// The keys, in the order they are shown, from their declarations (``HooksSection/settings``).
    public static let keys = settings.all.map(\.name)

    /// How many continues a run is allowed.
    public var continues: Int {
        guard let maxContinues, maxContinues != Self.noLimit else { return Self.defaultMaxContinues }
        return maxContinues
    }
    /// How long the check may take.
    // @dl:accept -- every section of the file is decoded and layered by the same idiom; its keys are the data
    public var checkSeconds: Int { checkTimeout ?? Self.defaultCheckSeconds }

    /// The value of `key` (one of `keys`) as a file writes it, or nil when this section does not set it.
    public func value(forKey key: String) -> String? {
        Self.settings.named[key]?.write(self)
    }

    public var description: String { Self.settings.describe(self) }
}
