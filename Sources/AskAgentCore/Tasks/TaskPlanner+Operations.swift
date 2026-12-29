/// Each operation of ADR-0141 planned: what it changes, and what is already so.
extension TaskPlanner {
    mutating func add(_ rawDraft: TaskDraft) throws(Refusal) {
        var draft = rawDraft
        let split = Self.splitOverflowTitle(draft.title, detail: draft.detail)
        draft.title = split.title
        draft.detail = split.detail
        try Self.check(title: draft.title)
        try Self.check(detail: draft.detail)
        let tags = try Self.check(tags: draft.tags)
        let acceptance = try Self.check(acceptance: draft.acceptance)
        let proof = try Self.check(proof: draft.proof)
        let blockedBy = try resolve(draft.blockedBy)
        let related = try resolve(draft.related)
        let notes = try resolveNotes(draft.notes)
        // A title names one task: the same title and detail is that task, whatever the changes since did to its state, tags and links,
        // so a repeated add finds it rather than resetting it.
        if let existing = list.tasks.first(where: { $0.title == draft.title }) {
            guard existing.detail == draft.detail else {
                throw Refusal(
                    reason:
                        "\(existing.name) already has this title, with other contents: edit it, or choose another title."
                )
            }
            report.already.append(existing.id)
            record(added: existing.id)
            return
        }
        guard list.tasks.count < ListLimits.entries else {
            throw Refusal(reason: "a list holds at most \(ListLimits.entries) tasks.")
        }
        let task = SessionTask(
            id: list.nextID,
            title: draft.title,
            detail: draft.detail,
            state: draft.state,
            blockedBy: blockedBy,
            related: related,
            notes: notes,
            tags: tags,
            acceptance: acceptance,
            proof: proof,
            made: time,
            closed: draft.state == .done ? time : nil,
            started: draft.state == .inProgress ? moment : nil
        )
        try make(.add(task))
        for noteID in notes {
            report.noteLinks.append(TaskReport.NoteLink(task: task.id, note: noteID, adding: true))
        }
        report.added.append(task.id)
        record(added: task.id)
    }

    mutating func edit(
        _ ref: ListRef,
        title rawTitle: String?,
        detail rawDetail: String?,
        tags: [String]?,
        acceptance: [String]? = nil,
        proof rawProof: TaskProof? = nil
    ) throws(Refusal) {
        guard rawTitle != nil || rawDetail != nil || tags != nil || acceptance != nil || rawProof != nil else {
            throw Refusal(reason: "edit takes a title, a detail, tags, acceptance or proof.")
        }
        let id = try resolveOne(ref)
        guard let task = list.task(id) else { return }
        let (title, detail) = Self.normalizedEdit(title: rawTitle, detail: rawDetail, currentDetail: task.detail)
        if let title { try Self.check(title: title, in: list, except: id) }
        if let detail { try Self.check(detail: detail) }
        let newTitle = title.flatMap { $0 == task.title ? nil : $0 }
        let newDetail = detail.flatMap { $0 == task.detail ? nil : $0 }
        let newTags = try tags.map { items throws(Refusal) in try Self.check(tags: items) }
            .flatMap { $0 == task.tags ? nil : $0 }
        let newAcceptance = try acceptance.map { items throws(Refusal) in try Self.check(acceptance: items) }
            .flatMap { $0 == task.acceptance ? nil : $0 }
        let proofChange = try Self.mergedProofChange(existing: task.proof, patch: rawProof)
        if newTitle != nil || newDetail != nil { try make(.edit(id: id, title: newTitle, detail: newDetail)) }
        if let newTags { try make(.tags(id: id, newTags)) }
        if let newAcceptance { try make(.acceptance(id: id, newAcceptance)) }
        if proofChange.changed { try make(.proof(id: id, proofChange.value)) }
        let didEdit =
            newTitle != nil || newDetail != nil || newTags != nil || newAcceptance != nil || proofChange.changed
        if didEdit { report.edited.append(id) } else { report.already.append(id) }
    }

    private static func normalizedEdit(
        title rawTitle: String?,
        detail rawDetail: String?,
        currentDetail: String
    ) -> (title: String?, detail: String?) {
        guard let givenTitle = rawTitle, givenTitle.count > ListLimits.titleLength else {
            return (rawTitle, rawDetail)
        }
        let split = Self.splitOverflowTitle(givenTitle, detail: rawDetail ?? currentDetail)
        return split.title != givenTitle ? (split.title, split.detail) : (rawTitle, rawDetail)
    }

    private static func mergedProofChange(
        existing: TaskProof?,
        patch: TaskProof?
    ) throws(Refusal) -> (changed: Bool, value: TaskProof?) {
        guard let patch else { return (false, nil) }
        let merged = (existing ?? TaskProof()).merging(patch)
        let validated = try Self.check(proof: merged)
        return (validated != existing, validated)
    }

    mutating func set(_ refs: [ListRef], _ state: TaskState, proof rawProof: TaskProof? = nil) throws(Refusal) {
        for id in try resolve(refs) {
            guard let existing = list.task(id) else { continue }
            var changed = false
            if existing.state != state {
                try make(
                    .state(id: id, state, at: state == .done ? time : nil, precisely: state == .open ? nil : moment)
                )
                report.states[state, default: []].append(id)
                changed = true
            }
            if let rawProof {
                let merged = (existing.proof ?? TaskProof()).merging(rawProof)
                let validated = try Self.check(proof: merged)
                if validated != existing.proof {
                    try make(.proof(id: id, validated))
                    if !changed { report.edited.append(id) }
                    changed = true
                }
            }
            if !changed { report.already.append(id) }
        }
    }

    mutating func move(_ ref: ListRef, _ placement: TaskPlacement) throws(Refusal) {
        let id = try resolveOne(ref)
        let next: Int
        let after: Bool
        switch placement {
            case .before(let target): (next, after) = (try resolveOne(target), false)
            case .end:
                guard let last = list.tasks.last?.id, last != id else {
                    report.already.append(id)
                    return
                }
                (next, after) = (last, true)
        }
        guard id != next else { throw Refusal(reason: "a task cannot move next to itself.") }
        var moved = list
        try? moved.apply(.place(id: id, next: next, after: after))
        guard moved.tasks.map(\.id) != list.tasks.map(\.id) else {
            report.already.append(id)
            return
        }
        try make(.place(id: id, next: next, after: after))
        report.moved.append(id)
    }

    mutating func link(
        _ refs: [ListRef],
        _ blockedBy: [ListRef],
        _ related: [ListRef],
        _ notes: [ListRef] = [],
        adding: Bool
    ) throws(Refusal) {
        guard !blockedBy.isEmpty || !related.isEmpty || !notes.isEmpty else {
            throw Refusal(reason: "it takes blocked_by, related, notes, or a combination.")
        }
        let ids = try resolve(refs)
        let targets: [(TaskLink, [Int])] = [
            (.blockedBy, try resolve(blockedBy)),
            (.related, try resolve(related)),
            (.note, try resolveNotes(notes))
        ]
        for id in ids {
            var changed = false
            for (kind, others) in targets {
                for other in others {
                    let did = try connect(id, kind, other, adding: adding)
                    changed = did || changed
                    if did, kind == .note {
                        report.noteLinks.append(TaskReport.NoteLink(task: id, note: other, adding: adding))
                    }
                }
            }
            if changed {
                if adding { report.linked.append(id) } else { report.unlinked.append(id) }
            } else {
                report.already.append(id)
            }
        }
    }

    /// Whether linking or unlinking `id` and `other` changed anything.
    private mutating func connect(_ id: Int, _ kind: TaskLink, _ other: Int, adding: Bool) throws(Refusal) -> Bool {
        if kind != .note, id == other { throw Refusal(reason: "t\(id) cannot be linked to itself.") }
        let current: [Int] =
            switch kind {
                case .blockedBy: list.task(id)?.blockedBy ?? []
                case .related: list.task(id)?.related ?? []
                case .note: list.task(id)?.notes ?? []
            }
        guard current.contains(other) != adding else { return false }
        try make(adding ? .link(id: id, kind, target: other) : .unlink(id: id, kind, target: other))
        return true
    }

    mutating func remove(_ refs: [ListRef]) throws(Refusal) {
        for id in try resolve(refs, removed: true) {
            guard let existing = list.task(id) else {
                report.already.append(id)
                continue
            }
            for noteID in existing.notes {
                report.noteLinks.append(TaskReport.NoteLink(task: id, note: noteID, adding: false))
            }
            try make(.remove(id: id))
            report.removed.append(id)
        }
    }
}
