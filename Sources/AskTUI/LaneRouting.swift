internal import Contracts

/// Pure decision kernels for thread-lane command and Escape routing, proven against accidental fallback to main.
enum LaneRouting {
    /// Where a submitted line runs when the screen shows a thread's lane (`currentLane > 0`) vs main (`0`):
    /// - `0`: explicitly main-bound (`/main`, `/new`, `/resume`, `/rewind`, `/tree`, `/fork`)
    /// - `1`: screen-local or unknown command (`/help`, `/verbose`, `/jobs`, `/sidebar`, `/quit`, `/typo`)
    /// - `2`: thread-lane action (prompt, `!`/`!!` shell, `/tasks`, `/notes*`, `/model`, `/thinking`, `/follow-up`, `/compact`, …)
    @Proof(.realizes, .smt2("targetLane"))
    @Proof(.realizes, .tla("ThreadLaneIsolation!ListIsolation"))
    @Spec(
        requires: ["currentLane >= 0", "commandScope >= 0", "commandScope <= 2"],
        ensures: [
            "result >= 0",
            "implies(currentLane == 0, result == 0)",
            "implies(currentLane > 0 && commandScope == 0, result == 0)",
            "implies(currentLane > 0 && commandScope != 0, result == currentLane)"
        ]
    )
    static func targetLane(currentLane: Int, commandScope: Int) -> Int {
        if currentLane == 0 || commandScope == 0 { return 0 }
        return currentLane
    }

    /// What one press of Escape does in a lane once pickers and selections are closed:
    /// - `0`: stay in place (or clear strip selection)
    /// - `1`: leave a non-thread job lane to its parent thread or main
    /// - `2`: return immediately to main because main is waiting for an answer
    /// - `3`: arm the two-second Escape window to leave an idle thread lane
    /// - `4`: confirm leaving the idle thread lane on the second Escape within the window
    /// - `5`: interrupt what is shown working
    @Proof(.realizes, .smt2("escapeAction"))
    @Spec(
        requires: [
            "laneKind >= 0", "laneKind <= 2",
            "stripSelected >= 0", "stripSelected <= 1",
            "focusedWorks >= 0", "focusedWorks <= 1",
            "mainWaits >= 0", "mainWaits <= 1",
            "leaveArmed >= 0", "leaveArmed <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 5",
            "implies(stripSelected == 1, result == 0)",
            "implies(stripSelected == 0 && laneKind == 2 && focusedWorks == 0 && mainWaits == 0 && leaveArmed == 0, result == 3)",
            "implies(stripSelected == 0 && laneKind == 2 && focusedWorks == 0 && mainWaits == 0 && leaveArmed == 1, result == 4)"
        ]
    )
    static func escapeAction(
        laneKind: Int,
        stripSelected: Int,
        focusedWorks: Int,
        mainWaits: Int,
        leaveArmed: Int
    ) -> Int {
        if stripSelected == 1 { return 0 }
        if laneKind == 1 { return 1 }
        if laneKind == 2 {
            if mainWaits == 1 { return 2 }
            if focusedWorks == 1 { return 5 }
            return leaveArmed == 1 ? 4 : 3
        }
        return focusedWorks == 1 ? 5 : 0
    }

    /// Commands that switch or rewrite main's session archive as a whole, plus `/main` itself, which explicitly returns to main.
    static let mainSessionCommands: Set<String> = [
        "main", "new", "resume", "rewind", "tree", "fork"
    ]

    /// Scope code (`0` main-explicit, `1` screen/unknown, `2` thread-owned) for `input` in a thread lane.
    static func scope(of input: SlashInput) -> Int {
        switch input {
            case .prompt, .shell: 2
            case .command(let name, _):
                if mainSessionCommands.contains(name) { 0 } else { 2 }
        }
    }
}
