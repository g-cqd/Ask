/// `/loop` (roadmap 0228): prompts sent again and again on a schedule, in the main conversation.
/// Times are offsets from when the schedule began, so the rules can be checked without waiting. A prompt due while a turn runs is
/// skipped, not stacked. Uncapped by default unless an explicit `maximumRuns` or `lifetime` is given.
public struct RecurringPrompts: Sendable, Equatable {
    public static let minimumInterval: Duration = .seconds(60)
    public static let maximumRuns: Int? = nil
    public static let lifetime: Duration? = nil

    public struct Entry: Sendable, Equatable {
        public let id: Int
        public let every: Duration
        public let prompt: String
        public let created: Duration
        public var next: Duration
        public var runs = 0
        public var skipped = 0
        public var maxRuns: Int?
        public var maxLifetime: Duration?
    }

    /// What became of an entry at a tick.
    public enum Tick: Sendable, Equatable {
        /// Send its prompt now.
        case send(id: Int, prompt: String, run: Int)
        /// Due while a turn ran: skipped.
        case skipped(id: Int)
        /// Its last run, or its lifetime, is over: removed.
        case finished(id: Int, runs: Int)
    }

    public private(set) var entries: [Entry] = []
    private var nextID = 1

    public init() {}

    /// Adds `prompt` every `every`, first due one interval after `now`; returns its number.
    public mutating func add(
        every: Duration,
        prompt: String,
        now: Duration,
        maximumRuns: Int? = Self.maximumRuns,
        lifetime: Duration? = Self.lifetime
    ) -> Int {
        let id = nextID
        nextID += 1
        entries.append(
            Entry(
                id: id,
                every: every,
                prompt: prompt,
                created: now,
                next: now + every,
                maxRuns: maximumRuns,
                maxLifetime: lifetime
            )
        )
        return id
    }

    /// Removes entry `id`; false when there is none.
    public mutating func remove(_ id: Int) -> Bool {
        let before = entries.count
        entries.removeAll { $0.id == id }
        return entries.count < before
    }

    public mutating func removeAll() { entries.removeAll() }

    /// When the next entry is due, nil when there is none.
    public var nextDue: Duration? { entries.map(\.next).min() }

    /// What is due at `now`: each due entry is sent (or skipped while a turn runs), then scheduled one interval later; an entry past
    /// an explicit `maxRuns` or `maxLifetime` is removed.
    public mutating func tick(now: Duration, turnRunning: Bool) -> [Tick] {
        var ticks: [Tick] = []
        for index in entries.indices where entries[index].next <= now {
            if turnRunning {
                entries[index].skipped += 1
                ticks.append(.skipped(id: entries[index].id))
            } else {
                entries[index].runs += 1
                ticks.append(.send(id: entries[index].id, prompt: entries[index].prompt, run: entries[index].runs))
            }
            // Missed intervals are not caught up: the next is one interval from now.
            entries[index].next = now + entries[index].every
        }
        func expired(_ entry: Entry) -> Bool {
            if let maxRuns = entry.maxRuns, entry.runs >= maxRuns { return true }
            if let maxLifetime = entry.maxLifetime, now - entry.created >= maxLifetime { return true }
            return false
        }
        for entry in entries where expired(entry) {
            ticks.append(.finished(id: entry.id, runs: entry.runs))
        }
        entries.removeAll(where: expired)
        return ticks
    }
}
