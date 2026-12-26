// @dl:disable all -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import Contracts
internal import TerminalKitText

/// A reader who scrolled back is reading something, and text or blocks arriving below must not slide it away (ADR-0072).
extension ScreenController {
    /// Whether an item at `itemIndex` lies at or below the top visible block `anchorBlock`, so changes to its
    /// wrapped height affect the number of rows below the viewport's top edge.
    @Proof(.realizes, .smt2("viewHoldIncludesItem"))
    @Proof(.realizes, .tla("ScrollHold!TopRowPinnedWhenScrolledBack"))
    @Spec(
        requires: ["itemIndex >= 0", "anchorBlock >= 0"],
        ensures: [
            "implies(itemIndex >= anchorBlock, result)",
            "implies(itemIndex < anchorBlock, !result)"
        ]
    )
    static func viewHoldIncludesItem(itemIndex: Int, anchorBlock: Int) -> Bool {
        itemIndex >= anchorBlock
    }

    /// Computes the next scrollback offset from `held` rows-from-end when rows at or below the viewport changed by `delta`.
    @Proof(.realizes, .smt2("adjustedScrollback"))
    @Proof(.realizes, .tla("ScrollHold!TopRowPinnedWhenScrolledBack"))
    @Proof(.realizes, .tla("ScrollHold!FollowsEndAtBottom"))
    @Proof(.realizes, .tla("ScrollHold!ScrollbackNonNegative"))
    @Spec(
        requires: [
            "held >= 0", "held <= 10_000_000",
            "delta >= -10_000_000", "delta <= 10_000_000"
        ],
        ensures: [
            "result >= 0",
            "implies(held == 0, result == 0)",
            "implies(held > 0 && held + delta > 0, result == held + delta)",
            "implies(held > 0 && held + delta <= 0, result == 0)"
        ]
    )
    static func adjustedScrollback(held: Int, delta: Int) -> Int {
        guard held > 0 else { return 0 }
        let next = held + delta
        return next > 0 ? next : 0
    }

    /// Runs `change`, then moves the scroll position by the exact wrapped lines added or removed at or below
    /// the top visible block, so the same rows stay pinned on screen across single-block streaming, multi-block
    /// appends, parallel tool results, and streaming above queued messages.
    ///
    /// Only a reader who is scrolled back pays: at the end the screen follows the end, and nothing here runs.
    /// A change that sets the scroll position itself (an approval, a question, or a cleared conversation) is left alone.
    mutating func holdingView(_ change: (inout ScreenController) -> [Effect]) -> [Effect] {
        let held = state.scrollback
        guard held > 0, frame.transcriptColumns > 0 else { return change(&self) }
        let before = state.transcript
        let anchorFloor = Self.viewHoldAnchorFloor(frame: frame, held: held, itemCount: before.items.count)
        let effects = change(&self)
        guard state.scrollback == held else { return effects }
        let after = state.transcript
        guard before.nextRevision != after.nextRevision || before.items.count != after.items.count else {
            return effects
        }
        let delta = Self.viewHoldDelta(
            from: before,
            to: after,
            anchorFloor: anchorFloor,
            columns: frame.transcriptColumns,
            style: state.blocks
        )
        state.scrollback = Self.adjustedScrollback(held: held, delta: delta)
        return effects
    }

    /// Index of the top-most transcript block currently visible on screen when `frame` matches `held`,
    /// or `0` when the frame has not caught up to `held` yet.
    private static func viewHoldAnchorFloor(frame: FrameGeometry, held: Int, itemCount: Int) -> Int {
        guard frame.scrollback == held, frame.transcriptRows > 0, itemCount > 0 else { return 0 }
        for row in 0 ..< frame.transcriptRows {
            if let block = frame.rows.provenance(atRow: row)?.block, block >= 0, block < itemCount {
                return block
            }
            if frame.foldBlocks.indices.contains(row),
                let block = frame.foldBlocks[row], block >= 0, block < itemCount
            {
                return block
            }
        }
        return 0
    }

    /// Exact wrapped-row delta across every transcript item at or below `anchorFloor` that was modified,
    /// appended, or removed between `before` and `after`.
    private static func viewHoldDelta(
        from before: Transcript,
        to after: Transcript,
        anchorFloor: Int,
        columns: Int,
        style: BlockStyle
    ) -> Int {
        let beforeCount = before.items.count
        let afterCount = after.items.count
        let common = Swift.min(beforeCount, afterCount)
        let trimmedHistory = after.history.trimmed > before.history.trimmed
        var delta = 0
        if anchorFloor < common {
            for index in anchorFloor ..< common
            where Self.viewHoldIncludesItem(itemIndex: index, anchorBlock: anchorFloor) {
                let changed = before.revisions[index] != after.revisions[index]
                let neighborChanged = index > 0 && before.revisions[index - 1] != after.revisions[index - 1]
                guard changed || neighborChanged else { continue }
                // History trimming removes old blocks at the top of the session, never below the viewport.
                if trimmedHistory, let boundary = after.history.boundary, index <= boundary { continue }
                let oldRows = ScreenComposer.lines(in: before, at: index, columns: columns, style: style).count
                let newRows = ScreenComposer.lines(in: after, at: index, columns: columns, style: style).count
                delta += newRows - oldRows
            }
        }
        if afterCount > beforeCount {
            let start = Swift.max(anchorFloor, beforeCount)
            for index in start ..< afterCount {
                delta += ScreenComposer.lines(in: after, at: index, columns: columns, style: style).count
            }
        } else if beforeCount > afterCount {
            let start = Swift.max(anchorFloor, afterCount)
            for index in start ..< beforeCount {
                delta -= ScreenComposer.lines(in: before, at: index, columns: columns, style: style).count
            }
        }
        return delta
    }
}
