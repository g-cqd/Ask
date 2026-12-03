import AskAI
import AskAgentCore
import Testing

@Suite("LLMCompiler parallel read-only tool batch scheduler (Kim et al., ICML 2024)")
struct ToolBatchSchedulerTests {
    private func call(_ id: String, _ name: String) -> ToolInvocation {
        ToolInvocation(id: id, name: name, input: .empty)
    }

    @Test func `coalesces consecutive read-only calls into parallel waves separated by serial barriers`() {
        let calls = [
            call("1", "read"),
            call("2", "read"),
            call("3", "fetch"),
            call("4", "write"),
            call("5", "read"),
            call("6", "bash"),
            call("7", "search_session"),
            call("8", "skill")
        ]
        let waves = ToolBatchScheduler.partition(calls)
        #expect(waves.count == 5)
        if case .parallel(let first) = waves[0] {
            #expect(first.map(\.id) == ["1", "2", "3"])
        } else {
            Issue.record("expected parallel wave of 3 read-only calls")
        }
        if case .serial(let second) = waves[1] {
            #expect(second.id == "4")
        } else {
            Issue.record("expected serial write barrier")
        }
        if case .serial(let third) = waves[2] {
            #expect(third.id == "5")
        } else {
            Issue.record("expected singleton read as serial")
        }
        if case .serial(let fourth) = waves[3] {
            #expect(fourth.id == "6")
        } else {
            Issue.record("expected serial bash barrier")
        }
        if case .parallel(let fifth) = waves[4] {
            #expect(fifth.map(\.id) == ["7", "8"])
        } else {
            Issue.record("expected trailing parallel wave of 2 read-only calls")
        }
    }
}
