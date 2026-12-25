internal import TerminalKitStyle
internal import TerminalKitText
internal import Testing

@testable import AskTUI

/// Regression tests for explicit connection phase, reconnect countdown + reason, offline elapsed timer,
/// mid-stream silence / stall detection, and closed thinking progress in the TUI.
@Suite("Explicit connection, reconnect, and stall indicators")
struct ConnectionStatusTests {
    private func statusText(_ controller: ScreenController, columns: Int = 140) -> String {
        ScreenComposer.status(for: controller.state, columns: columns).line.text
    }

    @Test func `reconnect shows explicit attempt number, live countdown, and concise reason`() {
        var controller = ScreenController(label: "claude-opus-4-6")
        controller.state.running = true
        let t0 = ContinuousClock.now
        controller.applyConnectionStatus(
            .retrying(
                attempt: 2,
                of: 5,
                delay: .seconds(4),
                reason: "the request did not complete: network changed (en0 → utun4)"
            ),
            at: t0
        )
        #expect(controller.state.reconnecting)
        #expect(statusText(controller).contains("Reconnecting 2/5 in 4s · network changed (en0 → utun4)"))

        controller.advanceProgress(at: t0.advanced(by: .seconds(2)), advancingFrames: true)
        #expect(statusText(controller).contains("Reconnecting 2/5 in 2s · network changed (en0 → utun4)"))

        controller.applyConnectionStatus(
            .connecting(attempt: 2, of: 5, reason: "network changed (en0 → utun4)"),
            at: t0.advanced(by: .seconds(4))
        )
        #expect(statusText(controller).contains("Reconnecting 2/5 · connecting… · network changed (en0 → utun4)"))
    }

    @Test func `initial wait and mid-stream silence escalate to stall warning without warning during tools`() {
        var controller = ScreenController(label: "claude-opus-4-6")
        controller.state.running = true
        let t0 = ContinuousClock.now
        controller.applyConnectionStatus(.connecting(attempt: 1, of: 5, reason: nil), at: t0)
        #expect(statusText(controller).contains("Connecting…"))

        controller.advanceProgress(at: t0.advanced(by: .seconds(6)), advancingFrames: true)
        #expect(statusText(controller).contains("Waiting for response (6s)…"))

        controller.advanceProgress(at: t0.advanced(by: .seconds(20)), advancingFrames: true)
        #expect(statusText(controller).contains("Waiting for response (20s, no data yet)…"))

        controller.advanceProgress(at: t0.advanced(by: .seconds(50)), advancingFrames: true)
        #expect(statusText(controller).contains("Waiting for response (50s, stalled? auto-retry at 180s)…"))

        // Streaming starts: normal spinner while data is flowing.
        let t1 = t0.advanced(by: .seconds(51))
        controller.applyConnectionStatus(.active, at: t1)
        #expect(!statusText(controller).contains("No data"))
        #expect(!statusText(controller).contains("Stalled?"))

        // Mid-stream silence >= 10s warns, >= 30s flags stall.
        controller.advanceProgress(at: t1.advanced(by: .seconds(14)), advancingFrames: true)
        #expect(statusText(controller).contains("No data for 14s…"))

        controller.advanceProgress(at: t1.advanced(by: .seconds(35)), advancingFrames: true)
        #expect(statusText(controller).contains("Stalled? No data for 35s (auto-retry at 90s)…"))

        // Running a foreground tool suppresses model-silence warnings.
        controller.state.transcript.startTool(
            name: "bash",
            summary: "swift test",
            at: t1.advanced(by: .seconds(35)),
            id: "c1"
        )
        controller.advanceProgress(at: t1.advanced(by: .seconds(45)), advancingFrames: true)
        #expect(!statusText(controller).contains("No data"))
        #expect(!statusText(controller).contains("Stalled?"))
    }

    @Test func `offline wait shows elapsed duration and transitions immediately on networkRestored`() {
        var controller = ScreenController(label: "claude-opus-4-6")
        controller.state.running = true
        let t0 = ContinuousClock.now
        controller.applyConnectionStatus(.offline(reason: "the request did not complete: network offline"), at: t0)
        #expect(controller.state.waitingForNetwork)
        #expect(statusText(controller).contains("Offline, waiting for network · network offline"))

        controller.advanceProgress(at: t0.advanced(by: .seconds(12)), advancingFrames: true)
        #expect(statusText(controller).contains("Offline (12s), waiting for network · network offline"))

        controller.applyConnectionStatus(.networkRestored(attempt: 2, of: 5), at: t0.advanced(by: .seconds(13)))
        #expect(!controller.state.waitingForNetwork)
        #expect(controller.state.reconnecting)
        #expect(statusText(controller).contains("Network restored · reconnecting (2/5)…"))
    }

    @Test func `thinkingFinished ends a live thinking block and leaves no live progress`() {
        var controller = ScreenController(label: "claude-opus-4-6")
        controller.handle(.thinkingText("Analyzing the bug"))
        #expect(controller.state.transcript.hasLiveProgress)
        controller.handle(.thinkingFinished)
        #expect(!controller.state.transcript.hasLiveProgress)
        #expect(controller.state.transcript.items == [.thinking("Analyzing the bug")])

        // Empty thinking block is dropped cleanly by thinkingFinished.
        controller.handle(.thinkingText("   "))
        #expect(controller.state.transcript.hasLiveProgress)
        controller.handle(.thinkingFinished)
        #expect(!controller.state.transcript.hasLiveProgress)
        #expect(controller.state.transcript.items == [.thinking("Analyzing the bug")])
    }
}
