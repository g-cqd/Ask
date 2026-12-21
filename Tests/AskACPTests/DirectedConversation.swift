import AemiKernel
import AskTUI

/// A conversation the test directs: it says what was asked of it, and the test says what it tells its driver and when it ends.
final class DirectedConversation: Conversation {
    /// What the driver asked of the conversation.
    enum Asked: Sendable, Equatable {
        case started(String)
        /// A command was run, as `/name arguments` runs it on the screen.
        case commanded(String, String)
        case enqueued(String, id: Int, followUp: Bool)
        case answeredApproval(Int, ApprovalChoice)
        /// The questions `id` asked were answered, or declined (nil).
        case answeredQuestions(Int, [QuestionAnswer]?)
        case answeredInput(Int, String?)
        /// The run that last started was cancelled, as Esc cancels it.
        case stopped
        /// The job `id` is watched, and no longer is.
        case watched(String)
        case unwatched(String)
    }

    private let asked = Mailbox<Asked>()
    private let log = Lock<[Asked]>([])

    /// Everything the driver has asked so far, in order.
    var everything: [Asked] { log.withLock { $0 } }
    private let update = Lock<(@Sendable (ConversationUpdate) -> Void)?>(nil)
    private let jobs = Lock<[String: @Sendable (JobUpdate) -> Void]>([:])
    /// The commands and the skills it says it has.
    let commands: [SlashCommand]
    private let skills: [SlashCommand]

    init(commands: [SlashCommand] = [], skills: [SlashCommand] = []) {
        self.commands = commands
        self.skills = skills
    }

    func skillCommands() async -> [SlashCommand] { skills }

    func start(_ prompt: String, update: @escaping @Sendable (ConversationUpdate) -> Void) -> Task<Void, Never> {
        run(.started(prompt), update: update)
    }

    func command(
        _ name: String,
        arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> Task<Void, Never> {
        run(.commanded(name, arguments), update: update)
    }

    private func run(_ asked: Asked, update: @escaping @Sendable (ConversationUpdate) -> Void) -> Task<Void, Never> {
        self.update.withLock { $0 = update }
        note(asked)
        // The run: it does nothing, and says so when it is cancelled. A stream nobody feeds ends only by cancellation.
        return Task { [weak self] in
            let (never, _) = AsyncStream<Void>.makeStream()
            for await _ in never {}
            if Task.isCancelled { self?.note(.stopped) }
        }
    }

    func watchJob(_ id: String, update: @escaping @Sendable (JobUpdate) -> Void) -> Task<Void, Never> {
        jobs.withLock { $0[id] = update }
        note(.watched(id))
        return Task { [weak self] in
            let (never, _) = AsyncStream<Void>.makeStream()
            for await _ in never {}
            self?.note(.unwatched(id))
        }
    }

    /// Tells whoever watches the job `job.id` what it has printed.
    func say(job: JobUpdate) { jobs.withLock { $0[job.id] }?(job) }

    func enqueue(_ text: String, id: Int, followUp: Bool) { note(.enqueued(text, id: id, followUp: followUp)) }

    func answer(approval id: Int, with choice: ApprovalChoice) { note(.answeredApproval(id, choice)) }

    func answer(questions id: Int, with answers: [QuestionAnswer]?) {
        note(.answeredQuestions(id, answers))
    }

    func answer(input id: Int, with text: String?) { note(.answeredInput(id, text)) }

    private func note(_ asked: Asked) {
        log.withLock { $0.append(asked) }
        self.asked.post(asked)
    }

    /// The next thing the driver asked, awaited; nil when the test is cancelled first.
    func next() async -> Asked? { await asked.next() }

    /// Tells the driver of the turn that last started.
    func say(_ updates: ConversationUpdate...) {
        let update = update.withLock { $0 }
        for one in updates { update?(one) }
    }
}
