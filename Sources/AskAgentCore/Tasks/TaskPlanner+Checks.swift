// @dl:disable near-clone -- @Spec formal contract macro attribute syntax matches other integer @Spec declarations by design
internal import Contracts
internal import Foundation

/// The limits of ADR-0141 on what a change writes.
extension TaskPlanner {
    /// Splits a single-line title longer than `limit` at the last whitespace boundary at or before `limit` when one exists,
    /// returning `0` when no whitespace boundary exists (so an unbroken >120-char token is still refused).
    @Proof(.realizes, .smt2("titleSplitCut"))
    @Spec(
        requires: ["limit >= 1", "length > limit", "lastSpace >= 0", "lastSpace <= limit"],
        ensures: [
            "result >= 0",
            "result <= limit",
            "implies(lastSpace == 0, result == 0)",
            "implies(lastSpace > 0, result == lastSpace)"
        ]
    )
    static func titleSplitCut(length: Int, limit: Int, lastSpace: Int) -> Int {
        length > limit && lastSpace > 0 && lastSpace <= limit ? lastSpace : 0
    }
    // @dl:enable near-clone

    /// Normalizes a single-line title exceeding `ListLimits.titleLength` by moving the word-wrapped overflow into `detail`.
    static func splitOverflowTitle(_ title: String, detail: String) -> (title: String, detail: String) {
        guard !title.contains(where: \.isNewline), title.count > ListLimits.titleLength else {
            return (title, detail)
        }
        let prefix = title.prefix(ListLimits.titleLength + 1)
        let lastSpaceOffset: Int
        if let spaceIdx = prefix.lastIndex(where: { $0 == " " || $0 == "\t" }) {
            lastSpaceOffset = prefix.distance(from: prefix.startIndex, to: spaceIdx)
        } else {
            lastSpaceOffset = 0
        }
        let cut = titleSplitCut(length: title.count, limit: ListLimits.titleLength, lastSpace: lastSpaceOffset)
        guard cut > 0 else { return (title, detail) }
        let cutIndex = title.index(title.startIndex, offsetBy: cut)
        let head = String(title[..<cutIndex]).trimmingCharacters(in: .whitespaces)
        let overflow = String(title[cutIndex...]).trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, !overflow.isEmpty else { return (title, detail) }
        let mergedDetail = detail.isEmpty ? overflow : overflow + "\n" + detail
        return (head, mergedDetail)
    }

    static func check(title: String, in list: TaskList? = nil, except id: Int? = nil) throws(Refusal) {
        guard !title.isBlank else { throw Refusal(reason: "a task needs a title.") }
        guard !title.contains(where: \.isNewline) else {
            throw Refusal(reason: "a title is one line; put the rest in detail.")
        }
        guard title.count <= ListLimits.titleLength else {
            throw Refusal(reason: "a title has at most \(ListLimits.titleLength) characters; put the rest in detail.")
        }
        if let other = list?.tasks.first(where: { $0.title == title && $0.id != id }) {
            throw Refusal(reason: "\(other.name) already has this title.")
        }
    }

    static func check(detail: String) throws(Refusal) {
        guard detail.count <= ListLimits.detailLength else {
            throw Refusal(reason: "a detail has at most \(ListLimits.detailLength) characters.")
        }
    }

    /// `tags` sorted, once each.
    static func check(tags: [String]) throws(Refusal) -> [String] {
        let unique = Array(Set(tags)).sorted()
        guard unique.count <= ListLimits.tagsPerTask else {
            throw Refusal(reason: "a task has at most \(ListLimits.tagsPerTask) tags.")
        }
        if let bad = unique.first(where: { !ListLimits.isName($0) }) {
            throw Refusal(reason: "tag \"\(bad)\" is not [a-z0-9-], 1 to \(ListLimits.nameLength) characters.")
        }
        return unique
    }
}
