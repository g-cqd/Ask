internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization
internal import Testing

@testable import AskSession

/// Commands typed in a thread's lane (`/notes`, `/compact`, `/tasks`, `/btw`, `/search`) stay in that thread's lane instead of
/// forwarding to main.
@Suite("Thread lane commands stay in their thread")
struct ThreadLaneCommandsTests {
    private func thread(_ fixture: ConversationFixture) throws -> (id: String, recorder: SessionRecorder) {
        let main = try fixture.newSession()
        _ = try main.append(.user("main prompt"))
        fixture.conversation.session.withLock { $0 = main }
        _ = fixture.conversation.lists.follow(main, scope: .session)
        let recorder = try fixture.newSession()
        _ = try recorder.append(.user("thread prompt"))
        let id = fixture.conversation.threads.add(prompt: "thread prompt", recorder: recorder)
        return (id, recorder)
    }

    @Test func `notes in a thread lane report their notices to that thread, never main`() async throws {
        let fixture = try await ConversationFixture()
        let (id, _) = try thread(fixture)
        await fixture.conversation.runThreadCommand(
            id,
            name: "notes",
            arguments: "keep this note",
            update: fixture.update
        )
        await fixture.conversation.runThreadCommand(id, name: "notes:all", arguments: "", update: fixture.update)

        let threadNotices = fixture.updates.compactMap { update -> String? in
            guard case .thread(id, .notice(let text, _)) = update else { return nil }
            return text
        }
        let mainNotices = fixture.updates.compactMap { update -> String? in
            guard case .notice(let text, _) = update else { return nil }
            return text
        }
        #expect(threadNotices.contains { $0.contains("keep this note") })
        #expect(mainNotices.isEmpty, "notes output stayed in \(id)'s lane")
    }

    @Test func `compact in a thread lane refuses while the thread is active and reports in the thread lane`()
        async throws
    {
        let fixture = try await ConversationFixture()
        let (id, _) = try thread(fixture)
        await fixture.conversation.runThreadCommand(id, name: "compact", arguments: "", update: fixture.update)

        let threadNotices = fixture.updates.compactMap { update -> String? in
            guard case .thread(id, .notice(let text, true)) = update else { return nil }
            return text
        }
        let mainNotices = fixture.updates.compactMap { update -> String? in
            guard case .notice(let text, _) = update else { return nil }
            return text
        }
        #expect(threadNotices.contains { $0.contains("still working") })
        #expect(mainNotices.isEmpty)
    }

    @Test func `compact in an idle thread lane runs against the thread's own session, not main's`() async throws {
        let fixture = try await ConversationFixture()
        let (id, recorder) = try thread(fixture)
        _ = fixture.conversation.threads.ended(id, as: .done)
        // Clear the thread's session entries by using an empty thread recorder to prove it checks the thread's own session, not main's.
        let emptyRecorder = try fixture.newSession()
        let emptyID = fixture.conversation.threads.add(prompt: "empty", recorder: emptyRecorder)
        _ = fixture.conversation.threads.ended(emptyID, as: .done)
        _ = recorder

        await fixture.conversation.runThreadCommand(emptyID, name: "compact", arguments: "", update: fixture.update)

        let threadNotices = fixture.updates.compactMap { update -> String? in
            guard case .thread(emptyID, .notice(let text, _)) = update else { return nil }
            return text
        }
        let mainNotices = fixture.updates.compactMap { update -> String? in
            guard case .notice(let text, _) = update else { return nil }
            return text
        }
        #expect(threadNotices.contains { $0.contains("Nothing to compact yet") })
        #expect(mainNotices.isEmpty)
    }
}
