public import Foundation

/// A task list as the model and the person read it (ADR-0140): one line a task, its description on demand.
extension TaskList {
    /// `t2 [open, blocked by t1] Ship it · related t3 · notes n1 n4 · 2 criteria · proof`.
    public func line(_ task: SessionTask) -> String {
        var state = task.state == .inProgress ? "in progress" : task.state.rawValue
        let waiting = task.blockedBy.filter { self.task($0)?.state != .done }
        if !waiting.isEmpty { state += ", blocked by " + waiting.map { "t\($0)" }.joined(separator: " ") }
        let tags = task.tags.map { " #" + $0 }.joined()
        let related = task.related.isEmpty ? "" : " · related " + task.related.map { "t\($0)" }.joined(separator: " ")
        let notes = task.notes.isEmpty ? "" : " · notes " + task.notes.map { "n\($0)" }.joined(separator: " ")
        let criteria =
            task.acceptance.isEmpty
            ? "" : " · \(task.acceptance.count) " + (task.acceptance.count == 1 ? "criterion" : "criteria")
        let proof = task.proof != nil ? " · proof" : ""
        return "\(task.name) [\(state)] \(task.title)\(tags)\(related)\(notes)\(criteria)\(proof)"
    }

    /// Every task not done, or every task with `all`; and how many done ones were left out. `spent` says what a task cost, after
    /// its line (roadmap 0239).
    public func listing(all: Bool, spent: (SessionTask) -> String? = { _ in nil }) -> String {
        guard !tasks.isEmpty else { return "No tasks yet." }
        let shown = all ? tasks : tasks.filter { $0.state != .done }
        let hidden = tasks.count - shown.count
        var lines = shown.map { task in spent(task).map { line(task) + " · " + $0 } ?? line(task) }
        if lines.isEmpty { lines.append("Every task is done.") }
        if hidden > 0 { lines.append("(\(hidden) done, not shown)") }
        return lines.joined(separator: "\n")
    }

    /// A task's line, when it was made and done, then its description and links in full.
    public func showing(_ id: Int, in zone: TimeZone = .current) -> String? {
        guard let task = task(id) else { return nil }
        var lines = [line(task)]
        let times = [
            task.made.map { "made " + ListTime.stamp($0, in: zone) },
            task.closed.map { "done " + ListTime.stamp($0, in: zone) }
        ]
        if !times.compactMap({ $0 }).isEmpty { lines.append(times.compactMap { $0 }.joined(separator: " · ")) }
        if !task.detail.isEmpty { lines += ["", task.detail] }
        if !task.acceptance.isEmpty {
            lines.append("acceptance:")
            lines += task.acceptance.map { "  - \($0)" }
        }
        lines += Self.proofLines(of: task.proof)
        if !task.notes.isEmpty {
            lines.append("notes: " + task.notes.map { "n\($0)" }.joined(separator: " "))
        }
        if !task.blockedBy.isEmpty {
            lines.append("blocked by: " + task.blockedBy.compactMap { self.task($0).map(line) }.joined(separator: "; "))
        }
        return lines.joined(separator: "\n")
    }

    private static func proofLines(of proof: TaskProof?) -> [String] {
        guard let proof, !proof.isEmpty else { return [] }
        var lines = ["proof:"]
        if let command = proof.command { lines.append("  command: \(command)") }
        if let path = proof.path { lines.append("  path: \(path)") }
        if let note = proof.note { lines.append("  note: \(note)") }
        return lines
    }
}
