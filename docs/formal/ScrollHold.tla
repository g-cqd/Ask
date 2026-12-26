---- MODULE ScrollHold ----
\* Stateful model of ScreenController.holdingView scroll preservation across:
\*   - streaming into the last block (single-block append)
\*   - streaming into a block above a queued user message
\*   - parallel tool calls where an earlier tool block expands below the viewport
\*   - multi-block `.batch` appends
\*   - updates strictly above the viewport (must not shift scrollback)
\*
\* Proves:
\*   - TopRowPinnedWhenScrolledBack: whenever scrolledBack > 0, the row offset from the
\*     start of the anchor block (rowsBelowTop = totalRowsBelowAnchor - scrolledBack) stays
\*     invariant across appends and updates at or below the anchor block, AND stays invariant
\*     across updates strictly above the anchor block.
\*   - FollowsEndAtBottom: when scrolledBack = 0, appends keep scrolledBack = 0.
\*   - ScrollbackNonNegative: scrolledBack >= 0 always.
EXTENDS Naturals

CONSTANTS ViewportRows, MaxExtraRows

VARIABLES rowsAboveAnchor, \* rows in blocks strictly above the top visible block
          rowsFromAnchor,  \* rows in blocks at or below the top visible block
          scrolledBack,    \* rowsFromEnd (0 = following end)
          pinnedTopInAnchor \* rowsFromAnchor - scrolledBack when scrolledBack > 0 (0 when live)

vars == <<rowsAboveAnchor, rowsFromAnchor, scrolledBack, pinnedTopInAnchor>>

Init ==
    /\ rowsAboveAnchor = 4
    /\ rowsFromAnchor = 10
    /\ scrolledBack = 0
    /\ pinnedTopInAnchor = 0

\* User scrolls up into history so scrolledBack > 0.
ScrollUp ==
    /\ scrolledBack = 0
    /\ rowsFromAnchor > ViewportRows
    /\ scrolledBack' = 3
    /\ pinnedTopInAnchor' = rowsFromAnchor - 3
    /\ UNCHANGED <<rowsAboveAnchor, rowsFromAnchor>>

\* User returns to bottom (live).
ScrollToBottom ==
    /\ scrolledBack > 0
    /\ scrolledBack' = 0
    /\ pinnedTopInAnchor' = 0
    /\ UNCHANGED <<rowsAboveAnchor, rowsFromAnchor>>

\* Content is appended to the tail block, a block above a queued message, an earlier parallel
\* tool block at/below anchor, or multiple blocks in one batch (+1..+3 rows).
AppendAtOrBelowAnchor(delta) ==
    /\ rowsFromAnchor + delta <= 10 + MaxExtraRows
    /\ rowsFromAnchor' = rowsFromAnchor + delta
    /\ scrolledBack' = IF scrolledBack > 0 THEN scrolledBack + delta ELSE 0
    /\ UNCHANGED <<rowsAboveAnchor, pinnedTopInAnchor>>

\* An item strictly above the top visible block changes height (e.g. background job or history trim).
\* viewHoldIncludesItem(itemIndex, anchorBlock) is FALSE, so scrolledBack is unchanged and
\* rowsFromAnchor is unchanged -> visible window stays pinned.
MutateAboveAnchor(delta) ==
    /\ rowsAboveAnchor + delta <= 4 + MaxExtraRows
    /\ rowsAboveAnchor' = rowsAboveAnchor + delta
    /\ UNCHANGED <<rowsFromAnchor, scrolledBack, pinnedTopInAnchor>>

Next ==
    \/ ScrollUp
    \/ ScrollToBottom
    \/ AppendAtOrBelowAnchor(1)
    \/ AppendAtOrBelowAnchor(2)
    \/ AppendAtOrBelowAnchor(3)
    \/ MutateAboveAnchor(1)
    \/ MutateAboveAnchor(2)

TypeOK ==
    /\ rowsAboveAnchor \in 0..(4 + MaxExtraRows)
    /\ rowsFromAnchor \in 0..(10 + MaxExtraRows)
    /\ scrolledBack \in 0..(10 + MaxExtraRows)
    /\ pinnedTopInAnchor \in 0..(10 + MaxExtraRows)

ScrollbackNonNegative ==
    scrolledBack >= 0

FollowsEndAtBottom ==
    (pinnedTopInAnchor = 0) => (scrolledBack = 0)

TopRowPinnedWhenScrolledBack ==
    (scrolledBack > 0) => (rowsFromAnchor - scrolledBack = pinnedTopInAnchor)

====
