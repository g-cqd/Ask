internal import Foundation

extension IdeaPlanner {
    mutating func plan(_ mark: Mark) throws(Refusal) {
        switch mark.action {
            case .add(let text, let tags):
                try applyAdd(text: text, tags: tags, tasks: mark.tasks, related: mark.related)
            case .edit(let text, let tags):
                try applyEdit(mark.ideas, text: text, tags: tags)
            case .remove:
                try applyRemove(mark.ideas)
            case .state, .link, .unlink:
                try applyStateOrLinks(mark)
        }
    }

    private mutating func applyAdd(
        text: String,
        tags: [String],
        tasks taskRefs: [ListRef],
        related relatedRefs: [ListRef]
    ) throws(Refusal) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= ListLimits.detailLength else {
            throw Refusal(reason: "idea text must be 1 to \(ListLimits.detailLength) characters.")
        }
        let validTags = try Self.checkTags(tags)
        if let existing = list.ideas.first(where: { $0.author == .agent && $0.text == trimmed }) {
            added.append(existing.id)
            already.append(existing.id)
            return
        }
        guard list.ideas.count < ListLimits.entries else {
            throw Refusal(reason: "at most \(ListLimits.entries) notes and ideas.")
        }
        let id = list.nextID
        let addChange = list.adding(trimmed, at: time, author: .agent, tags: validTags)
        try? list.apply(addChange)
        changes.append(addChange)
        added.append(id)
        let taskIDs = try resolveTasks(taskRefs)
        let relatedIDs = try resolve(relatedRefs)
        try connectLinks(id: id, taskIDs: taskIDs, relatedIDs: relatedIDs, adding: true)
    }

    private mutating func applyEdit(_ refs: [ListRef], text: String?, tags: [String]?) throws(Refusal) {
        let ids = try resolve(refs)
        guard ids.count == 1, let id = ids.first, let idea = list.idea(id) else {
            throw Refusal(reason: "edit names one idea.")
        }
        try Self.requireAgentMutable(idea)
        var made: [IdeaChange] = []
        if let text {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= ListLimits.detailLength else {
                throw Refusal(reason: "idea text must be 1 to \(ListLimits.detailLength) characters.")
            }
            if trimmed != idea.text { made.append(.edit(id: id, text: trimmed, at: time)) }
        }
        if let tags {
            let valid = try Self.checkTags(tags)
            if valid != idea.tags { made.append(.tags(id: id, valid)) }
        }
        for change in made { try? list.apply(change) }
        changes += made
        if made.isEmpty { already.append(id) } else { edited.append(id) }
    }

    private mutating func applyRemove(_ refs: [ListRef]) throws(Refusal) {
        for id in try resolve(refs, allowRemoved: true) {
            guard let idea = list.idea(id) else {
                already.append(id)
                continue
            }
            try Self.requireAgentMutable(idea)
            for taskID in idea.tasks {
                crossLinks.append(TaskCrossLink(note: id, task: taskID, adding: false))
            }
            let op = IdeaChange.remove(id: id)
            try? list.apply(op)
            changes.append(op)
            removed.append(id)
        }
    }

    private mutating func applyStateOrLinks(_ mark: Mark) throws(Refusal) {
        let ids = try resolve(mark.ideas)
        let taskIDs = try resolveTasks(mark.tasks)
        let relatedIDs = try resolve(mark.related)
        let adding = mark.action != .unlink
        if mark.action == .link || mark.action == .unlink {
            guard !taskIDs.isEmpty || !relatedIDs.isEmpty else {
                throw Refusal(reason: "\(Self.opName(mark.action)) takes tasks, related, or both.")
            }
        }
        for id in ids {
            var changed = false
            if case .state(let nextState) = mark.action, list.idea(id)?.state != nextState {
                let op = IdeaChange.state(id: id, nextState)
                try? list.apply(op)
                changes.append(op)
                marked[nextState, default: []].append(id)
                changed = true
            }
            let linksChanged = try connectLinks(id: id, taskIDs: taskIDs, relatedIDs: relatedIDs, adding: adding)
            if linksChanged {
                if adding { linked.append(id) } else { unlinked.append(id) }
            }
            if !changed && !linksChanged { already.append(id) }
        }
    }

    @discardableResult
    private mutating func connectLinks(
        id: Int,
        taskIDs: [Int],
        relatedIDs: [Int],
        adding: Bool
    ) throws(Refusal) -> Bool {
        var changed = false
        for taskID in taskIDs where list.idea(id)?.tasks.contains(taskID) != adding {
            let op: IdeaChange = adding ? .link(id: id, task: taskID) : .unlink(id: id, task: taskID)
            try? list.apply(op)
            changes.append(op)
            crossLinks.append(TaskCrossLink(note: id, task: taskID, adding: adding))
            changed = true
        }
        for other in relatedIDs {
            guard other != id else { throw Refusal(reason: "n\(id) cannot be linked to itself.") }
            guard list.idea(id)?.related.contains(other) != adding else { continue }
            let op: IdeaChange = adding ? .linkNote(id: id, target: other) : .unlinkNote(id: id, target: other)
            try? list.apply(op)
            changes.append(op)
            changed = true
        }
        return changed
    }

    private static func requireAgentMutable(_ idea: Idea) throws(Refusal) {
        let allowed = Idea.canModelMutateNote(
            isPersonAuthor: idea.author == .person ? 1 : 0,
            isContentMutation: 1
        )
        guard allowed else {
            throw Refusal(reason: "n\(idea.id) is the person's note and cannot be edited or removed.")
        }
    }

    private static func checkTags(_ raw: [String]) throws(Refusal) -> [String] {
        var seen: Set<String> = []
        let unique = raw.filter { seen.insert($0).inserted }
        guard unique.count <= ListLimits.tagsPerTask else {
            throw Refusal(reason: "at most \(ListLimits.tagsPerTask) tags.")
        }
        for tag in unique {
            guard ListLimits.isName(tag) else {
                throw Refusal(reason: "tag \"\(tag)\" is 1 to \(ListLimits.nameLength) of a-z, 0-9, -.")
            }
        }
        return unique
    }
}
