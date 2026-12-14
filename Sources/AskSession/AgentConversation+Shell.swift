internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Synchronization

/// The person's own `!` and `!!` commands (note n56; the owner's answers of 2026-11-11): run at once, beside any turn, in their login
/// shell, under the session's sandbox, without asking. The result goes with their next message, or, for `!!`, is sent at once.
extension AgentConversation {
    func shell(_ command: String, sends: Bool, update: @escaping @Sendable (ConversationUpdate) -> Void) -> Task<
        Void, Never
    > {
        runPersonShell(command, owner: nil, sends: sends, laneUpdate: update) { [self] report in
            if sends {
                update(.submitPrompt(report))
            } else {
                self.shellReports.withLock { $0.append(report) }
            }
        }
    }

    /// Runs the person's `!` or `!!` command inside thread `id`'s lane, keeping its block and output inside that thread.
    func threadShell(
        _ id: String,
        command: String,
        sends: Bool,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> Task<Void, Never> {
        let laneUpdate: @Sendable (ConversationUpdate) -> Void = { update(.thread(id: id, $0)) }
        return runPersonShell(command, owner: id, sends: sends, laneUpdate: laneUpdate) { [self] report in
            if sends {
                self.sendToThread(id, text: report, update: update)
            } else {
                self.threads.addShellReport(report, to: id)
            }
        }
    }

    private func runPersonShell(
        _ command: String,
        owner: String?,
        sends: Bool,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void,
        deliverReport: @escaping @Sendable (String) -> Void
    ) -> Task<Void, Never> {
        let settings = current.withLock { $0.settings }
        let narrowed = narrowing.policy
        let jobs = jobs
        return Task {
            let id = "person-" + UUID().uuidString
            laneUpdate(
                .toolStarted(
                    name: "!",
                    summary: "",
                    id: id,
                    fullInput: command,
                    command: ToolCommand(yield: .seconds(BashTool.personYield))
                )
            )
            let context = ToolContext(
                workingDirectory: settings.workspace,
                outputDirectory: SessionDirectory(project: settings.workspace, environment: LaunchEnvironment.values)
                    .outputPath,
                sandbox: narrowed.map { settings.sandbox.intersecting($0) } ?? settings.sandbox,
                commandEnvironment: settings.commandEnvironment
            )
            let output = await JobOwner.$current.withValue(owner) {
                await BashTool(jobs: jobs, commandEnvironment: settings.commandEnvironment)
                    .runForPerson(command, shell: LaunchEnvironment.values["SHELL"], in: context)
            }
            laneUpdate(
                .toolFinished(
                    output.isError ? .failed(TextLines.last(of: output.content) ?? "") : .succeeded,
                    output: output.content,
                    id: id,
                    backgroundJob: output.backgroundJob
                )
            )
            let report = ShellReport.text(command: command, output: output.content, job: output.backgroundJob)
            deliverReport(report)
        }
    }

    /// `text` after the results of the `!` commands run since the last message, which go with it once.
    func attachingShellReports(_ text: String) -> String {
        let reports = shellReports.withLock { reports in
            defer { reports.removeAll() }
            return reports
        }
        return reports.isEmpty ? text : reports.joined(separator: "\n") + "\n" + text
    }
}
