internal import AskAgentCore
internal import AskTUI
internal import Foundation

/// `/notes`, `/ideas`, and their `:subcommands` (roadmap 0180, 4p-bSOTA umbrella): saved at once, during a turn too,
/// without reaching the model, with bidirectional task links and promotion.
extension AgentConversation {
    static func isNotesOrIdeasCommand(_ name: String) -> Bool {
        name == "notes" || name.hasPrefix("notes:") || name == "ideas" || name.hasPrefix("ideas:")
    }

    static let notesUsage =
        "Usage: /notes to pick or list, /notes TEXT (or /notes:add TEXT) to add, /notes:all, /notes:show n3, /notes:edit n3, /notes:delete n3, /notes:search TEXT, /notes:link n3 t5, /notes:unlink n3 t5, /notes:promote n3, or /ideas."

    /// `/notes`, `/ideas`, and their `:subcommands`.
    func notes(
        command: String = "notes",
        arguments: String,
        in targetLists: SessionTasks? = nil,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        let lists = targetLists ?? self.lists
        switch IdeaList.parse(command: command, arguments: arguments) {
            case .list(let all, let author):
                let query = IdeaQuery(view: all ? .all : .open, author: author)
                update(
                    .notice(ideasText(in: lists) { (try? query.answer($0)) ?? $0.listing(all: all) }, isError: false)
                )
            case .show(let id):
                update(
                    .notice(
                        ideasText(in: lists) { $0.showing(id) ?? "There is no note n\(id)." },
                        isError: (try? lists.ideas.current())??.idea(id) == nil
                    )
                )
            case .edit(let edit):
                editNote(edit, in: lists, update: update)
            case .delete(let id):
                deleteNote(id, in: lists, update: update)
            case .search(let query, let author):
                let q = IdeaQuery(view: .all, text: query, author: author)
                update(.notice(ideasText(in: lists) { (try? q.answer($0)) ?? $0.searching(query) }, isError: false))
            case .add(let text, let author):
                saveIdea(text, author: author, in: lists, update: update)
            case .link(let noteID, let taskID):
                linkTaskAndNote(taskID: taskID, noteID: noteID, adding: true, in: lists, update: update)
            case .unlink(let noteID, let taskID):
                linkTaskAndNote(taskID: taskID, noteID: noteID, adding: false, in: lists, update: update)
            case .promote(let noteID):
                promoteNote(noteID, in: lists, update: update)
            case .usage:
                update(.notice(Self.notesUsage, isError: true))
        }
    }

    /// Keeps `text` as typed, timestamped.
    func saveIdea(
        _ text: String,
        author: NoteAuthor = .person,
        in targetLists: SessionTasks? = nil,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        let lists = targetLists ?? self.lists
        guard !text.isEmpty else {
            update(.notice(Self.notesUsage, isError: true))
            return
        }
        if lists.waitsForSession {
            let made = Self.now
            lists.ideas.hold { $0.adding(text, at: made, author: author) }
            update(
                .notice(
                    "Kept: it is saved to your notes when the session starts, with your first prompt.",
                    isError: false
                )
            )
            return
        }
        changeIdeas(in: lists, update: update) {
            $0.adding(text, at: Self.now, author: author)
        } then: { _ in
            nil
        }
    }

    /// Saves the notes typed before the session started, now that it has, and says so.
    func saveHeldIdeas(update: @Sendable (ConversationUpdate) -> Void) {
        do {
            let made = try lists.ideas.applyHeld()
            guard let list = made.last else { return }
            let names = list.ideas.suffix(made.count).map(\.name).joined(separator: ", ")
            update(
                .notice(
                    "Saved the note\(made.count == 1 ? "" : "s") typed before the session started: \(names).",
                    isError: false
                )
            )
        } catch {
            update(.notice("The notes typed before the session started could not be saved: \(error)", isError: true))
        }
    }

    private func deleteNote(
        _ id: Int,
        in lists: SessionTasks,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        let existing = (try? lists.ideas.current())??.idea(id)
        let linkedTasks = existing?.tasks ?? []
        let gone = existing?.text
        changeIdeas(in: lists, update: update) { _ in
            .remove(id: id)
        } then: { list in
            if !linkedTasks.isEmpty, let taskList = (try? lists.board.current()) ?? nil {
                let unlinks: [TaskChange] = linkedTasks.compactMap { taskID in
                    guard taskList.task(taskID)?.notes.contains(id) == true else { return nil }
                    return .unlink(id: taskID, .note, target: id)
                }
                if !unlinks.isEmpty {
                    let change: TaskChange = unlinks.count > 1 ? .batch(unlinks) : unlinks[0]
                    _ = try? lists.board.change { _ in change }
                }
            }
            update(.choices(command: "notes", rows: Self.ideaRows(list)))
            return "Deleted n\(id)" + (gone.map { ": \($0)" } ?? "") + "."
        }
    }

    /// Promotes note/idea `id` into a linked task, acknowledging and linking both boards symmetrically.
    private func promoteNote(
        _ id: Int,
        in lists: SessionTasks,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        guard let ideaList = (try? lists.ideas.current()) ?? nil,
            let taskList = (try? lists.board.current()) ?? nil
        else {
            update(.notice(lists.unavailable, isError: true))
            return
        }
        guard let idea = ideaList.idea(id) else {
            update(.notice("There is no note n\(id).", isError: true))
            return
        }
        let lines = idea.text.split(whereSeparator: \.isNewline).map(String.init)
        let rawTitle = (lines.first ?? idea.text).trimmingCharacters(in: .whitespacesAndNewlines)
        let title = String(rawTitle.prefix(ListLimits.titleLength))
        let detail =
            lines.count > 1
            ? lines.dropFirst().joined(separator: "\n") : (rawTitle.count > ListLimits.titleLength ? idea.text : "")
        let newTaskID = taskList.nextID
        let task = SessionTask(
            id: newTaskID,
            title: title.isEmpty ? "From n\(id)" : title,
            detail: detail,
            state: .open,
            blockedBy: [],
            related: [],
            notes: [id],
            tags: idea.tags,
            made: Self.now
        )
        do {
            _ = try lists.board.change { _ in .add(task) }
            var ops: [IdeaChange] = [.link(id: id, task: newTaskID)]
            if idea.state == .new { ops.append(.state(id: id, .acknowledged)) }
            let noteChange: IdeaChange = ops.count > 1 ? .batch(ops) : ops[0]
            _ = try lists.ideas.change { _ in noteChange }
            update(.notice("Promoted n\(id) → t\(newTaskID): \(task.title)", isError: false))
        } catch {
            update(.notice("Could not promote n\(id): \(error)", isError: true))
        }
    }

    private func editNote(
        _ edit: IdeaList.Edit,
        in lists: SessionTasks,
        update: @Sendable (ConversationUpdate) -> Void
    ) {
        guard let text = edit.text else {
            guard let draft = (try? lists.ideas.current())??.draft(editing: edit.id) else {
                update(.notice("There is no note n\(edit.id).", isError: true))
                return
            }
            update(.editDraft(draft))
            return
        }
        changeIdeas(in: lists, update: update) { _ in
            .edit(id: edit.id, text: text, at: Self.now)
        } then: { list in
            update(.choices(command: "notes", rows: Self.ideaRows(list)))
            update(.fillDraft("/notes "))
            return "Edited n\(edit.id): \(text)."
        }
    }

    /// Each note, to show or act on it, and every one with the fulfilled and dismissed.
    func ideaRows(includeAll: Bool = true, in targetLists: SessionTasks? = nil) -> [ChoiceRow] {
        let lists = targetLists ?? self.lists
        guard let list = try? lists.ideas.current() else { return [] }
        return Self.ideaRows(list, includeAll: includeAll)
    }

    /// The newest first.
    private static func ideaRows(_ list: IdeaList, includeAll: Bool = true) -> [ChoiceRow] {
        let rows = listRows(
            list.ideas.reversed().map { ($0.name, list.line($0)) },
            all: "every note, fulfilled and dismissed ones too"
        )
        return includeAll ? rows : Array(rows.dropFirst())
    }

    private func changeIdeas(
        in lists: SessionTasks,
        update: @Sendable (ConversationUpdate) -> Void,
        _ make: (IdeaList) -> IdeaChange,
        then done: (IdeaList) -> String?
    ) {
        do {
            guard let list = try lists.ideas.change(make) else {
                update(.notice(lists.unavailable, isError: true))
                return
            }
            if let said = done(list) { update(.notice(said, isError: false)) }
        } catch let error as IdeaListError {
            update(.notice(Self.words(error), isError: true))
        } catch {
            update(.notice("The notes could not be changed: \(error)", isError: true))
        }
    }

    private func ideasText(in lists: SessionTasks, _ text: (IdeaList) -> String) -> String {
        do {
            if let list = try lists.ideas.current() { return text(list) }
        } catch {
            return "The notes could not be read: \(error)"
        }
        return lists.unavailable
    }

    private static func words(_ error: IdeaListError) -> String {
        switch error {
            case .unknownIdea(let id): "There is no note n\(id)."
            case .emptyText: "A note cannot be empty."
            case .taken(let id): "n\(id) was given already."
            case .nested: "The notes file holds a record it cannot read."
        }
    }

    private static var now: Int { Int(Date().timeIntervalSince1970) }
}
