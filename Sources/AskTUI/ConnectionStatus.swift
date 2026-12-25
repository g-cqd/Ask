internal import Contracts
internal import Foundation
internal import TerminalKitStyle

/// Formatting and formal silence classification for explicit connection and stall indicators in the status bar.
enum ConnectionStatus {
    /// Seconds of initial wait before showing a warning tint ("no data yet").
    static let connectWarnSeconds = 15
    /// Seconds of initial wait before flagging a possible stall.
    static let connectStallSeconds = 45
    /// Seconds of mid-stream silence before warning ("No data for Ns…").
    static let streamWarnSeconds = 10
    /// Seconds of mid-stream silence before flagging a possible stall ("Stalled? No data for Ns…").
    static let streamStallSeconds = 30
    /// Mid-stream auto-retry ceiling (mirrors `AemiHTTPTransport.defaultStreamIdleTimeout`).
    static let streamAutoRetrySeconds = 90
    /// Initial-response auto-retry ceiling (mirrors `AemiHTTPTransport.defaultHeadTimeout`).
    static let headAutoRetrySeconds = 180

    /// Classifies how long an active model wait has been silent:
    /// - `0`: active / normal (or not waiting on the model, e.g., idle or foreground tool running)
    /// - `1`: quiet warning (`warnThreshold <= quietSeconds < stallThreshold`)
    /// - `2`: possible stall warning (`quietSeconds >= stallThreshold`)
    @Proof(.realizes, .smt2("connectionSilenceLevel"))
    @Spec(
        requires: [
            "waitingForModel >= 0", "waitingForModel <= 1",
            "quietSeconds >= 0",
            "warnThreshold >= 1",
            "stallThreshold > warnThreshold"
        ],
        ensures: [
            "result >= 0",
            "result <= 2",
            "implies(waitingForModel == 0, result == 0)",
            "implies(waitingForModel == 1 && quietSeconds < warnThreshold, result == 0)",
            "implies(waitingForModel == 1 && quietSeconds >= warnThreshold && quietSeconds < stallThreshold, result == 1)",
            "implies(waitingForModel == 1 && quietSeconds >= stallThreshold, result == 2)"
        ]
    )
    static func connectionSilenceLevel(
        waitingForModel: Int,
        quietSeconds: Int,
        warnThreshold: Int,
        stallThreshold: Int
    ) -> Int {
        guard waitingForModel == 1 else { return 0 }
        if quietSeconds >= stallThreshold { return 2 }
        if quietSeconds >= warnThreshold { return 1 }
        return 0
    }

    /// Computes the leading status mark for `state.connectionPhase` at `state.statusNow`, or `nil` when
    /// the normal running/idle mark applies.
    static func leadingMark(for state: ScreenState, frame: String) -> StatusLeadingMark? {
        let now = state.statusNow
        let waitingForModel = (state.running && state.transcript.latestForegroundTool == nil) ? 1 : 0
        switch state.connectionPhase {
            case .idle:
                return nil
            case .offline(let since, let reason):
                let elapsed = wholeSeconds(since.duration(to: now))
                let (timer, why) = formatElapsedAndReason(elapsed: elapsed, reason: reason)
                return StatusLeadingMark(
                    character: "\(frame) Offline\(timer), waiting for network\(why)",
                    style: StatusLeadingMark.warning
                )
            case .networkRestored(let attempt, let total, _):
                return StatusLeadingMark(
                    character: "\(frame) Network restored · reconnecting (\(attempt)/\(total))…",
                    style: StatusLeadingMark.warning
                )
            case .retrying(let attempt, let total, let retryAt, _, let reason):
                let remaining = remainingSeconds(from: now, until: retryAt)
                let countdown = remaining > 0 ? " in \(remaining)s" : ""
                let why = conciseReason(reason)
                let detail = why.isEmpty ? "" : " · \(why)"
                return StatusLeadingMark(
                    character: "\(frame) Reconnecting \(attempt)/\(total)\(countdown)\(detail)",
                    style: StatusLeadingMark.warning
                )
            case .connecting(let attempt, let total, let since, let reason):
                return connectingMark(
                    frame: frame,
                    attempt: attempt,
                    total: total,
                    elapsed: wholeSeconds(since.duration(to: now)),
                    reason: reason,
                    state: state
                )
            case .streaming(let lastActivity):
                let quiet = wholeSeconds(lastActivity.duration(to: now))
                let level = connectionSilenceLevel(
                    waitingForModel: waitingForModel,
                    quietSeconds: quiet,
                    warnThreshold: streamWarnSeconds,
                    stallThreshold: streamStallSeconds
                )
                switch level {
                    case 1:
                        return StatusLeadingMark(
                            character: "\(frame) No data for \(quiet)s…",
                            style: StatusLeadingMark.warning
                        )
                    case 2:
                        return StatusLeadingMark(
                            character:
                                "\(frame) Stalled? No data for \(quiet)s (auto-retry at \(streamAutoRetrySeconds)s)…",
                            style: StatusLeadingMark.warning
                        )
                    default:
                        return nil
                }
        }
    }

    private static func connectingMark(
        frame: String,
        attempt: Int,
        total: Int,
        elapsed: Int,
        reason: String?,
        state: ScreenState
    ) -> StatusLeadingMark? {
        if attempt > 1 {
            let (timer, why) = formatElapsedAndReason(elapsed: elapsed, reason: reason)
            return StatusLeadingMark(
                character: "\(frame) Reconnecting \(attempt)/\(total) · connecting\(timer)…\(why)",
                style: StatusLeadingMark.warning
            )
        }
        let waitingForModel = (state.running && state.transcript.latestForegroundTool == nil) ? 1 : 0
        guard waitingForModel == 1 else { return nil }
        let level = connectionSilenceLevel(
            waitingForModel: waitingForModel,
            quietSeconds: elapsed,
            warnThreshold: connectWarnSeconds,
            stallThreshold: connectStallSeconds
        )
        let normalStyle = state.sandboxed ? StatusLeadingMark.sandboxed : StatusLeadingMark.warning
        switch level {
            case 2:
                return StatusLeadingMark(
                    character:
                        "\(frame) Waiting for response (\(elapsed)s, stalled? auto-retry at \(headAutoRetrySeconds)s)…",
                    style: StatusLeadingMark.warning
                )
            case 1:
                return StatusLeadingMark(
                    character: "\(frame) Waiting for response (\(elapsed)s, no data yet)…",
                    style: StatusLeadingMark.warning
                )
            default:
                let text = elapsed >= 3 ? "Waiting for response (\(elapsed)s)…" : "Connecting…"
                return StatusLeadingMark(character: "\(frame) \(text)", style: normalStyle)
        }
    }

    /// Extracts a concise, human-scannable cause from a transport or provider error description for the status bar.
    static func conciseReason(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "the request did not complete: ",
            "the connection failed during the response: ",
            "the provider refused the request ",
            "the provider reported a failure: ",
            "the response stream broke the protocol: "
        ]
        for prefix in prefixes where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
            break
        }
        if let newline = text.firstIndex(of: "\n") { text = String(text[..<newline]) }
        let maxLen = 48
        if text.count > maxLen {
            return String(text.prefix(maxLen - 1)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return text
    }

    private static func formatElapsedAndReason(elapsed: Int, reason: String?) -> (timer: String, why: String) {
        let timer = elapsed >= 2 ? " (\(elapsed)s)" : ""
        let why = reason.map(conciseReason).flatMap { $0.isEmpty ? nil : " · \($0)" } ?? ""
        return (timer, why)
    }

    private static func wholeSeconds(_ duration: Duration) -> Int {
        Int(max(0, duration.components.seconds))
    }

    private static func remainingSeconds(from now: ContinuousClock.Instant, until target: ContinuousClock.Instant)
        -> Int
    {
        let diff = now.duration(to: target)
        guard diff > .zero else { return 0 }
        let secs = diff.components.seconds
        let hasRemainder = diff.components.attoseconds > 0
        return Int(secs + (hasRemainder ? 1 : 0))
    }
}
