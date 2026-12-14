---- MODULE ThreadMergeTree ----
\* Hierarchical subagent waiter and bottom-up merge protocol of ThreadTable and AgentConversation+Merge.swift.
\*
\* Models parent subagent p1 and child subagent c1 (parent[c1] = p1), with concurrent:
\*   - normal completion & bottom-up settle/merge
\*   - parent/child stop or session switch (`releaseWaiters` / `isQuitting`)
\*
\* Proves:
\*   - TypeOK
\*   - BottomUpMergeOrder: p1 never reaches "merged" while child c1 is unmerged (unless session reset cleared all)
\*   - NoDoubleWaiterResume: no subagent CheckedContinuation is ever resumed more than once
\*   - WaiterReleasedWhenSettled: once a subagent is merged or session-reset, no waiter remains stranded
EXTENDS Naturals

VARIABLES pState,     \* "running", "held", "merged", "reset"
          cState,     \* "running", "done", "merged", "reset"
          pWaiter,    \* TRUE while caller awaits p1's CheckedContinuation
          cWaiter,    \* TRUE while caller awaits c1's CheckedContinuation
          pResumes,   \* count of resumes of p1's CheckedContinuation
          cResumes    \* count of resumes of c1's CheckedContinuation

vars == <<pState, cState, pWaiter, cWaiter, pResumes, cResumes>>

Init ==
    /\ pState = "running"
    /\ cState = "running"
    /\ pWaiter = TRUE
    /\ cWaiter = TRUE
    /\ pResumes = 0
    /\ cResumes = 0

\* Child finishes and merges first, releasing cWaiter. If parent was held waiting on child, parent merges too.
ChildMerges ==
    /\ cState = "running"
    /\ cState' = "merged"
    /\ cWaiter' = FALSE
    /\ cResumes' = IF cWaiter THEN cResumes + 1 ELSE cResumes
    /\ IF pState = "held"
          THEN /\ pState' = "merged"
               /\ pWaiter' = FALSE
               /\ pResumes' = IF pWaiter THEN pResumes + 1 ELSE pResumes
          ELSE /\ UNCHANGED <<pState, pWaiter, pResumes>>

\* Parent run finishes while child is still unmerged -> parent enters "held" until child merges; if child already merged -> parent merges.
ParentSettles ==
    /\ pState = "running"
    /\ IF cState /= "merged"
          THEN /\ pState' = "held"
               /\ UNCHANGED <<pWaiter, pResumes>>
          ELSE /\ pState' = "merged"
               /\ pWaiter' = FALSE
               /\ pResumes' = IF pWaiter THEN pResumes + 1 ELSE pResumes
    /\ UNCHANGED <<cState, cWaiter, cResumes>>

\* Session switch / quit calls reset() -> releaseWaiters() atomically drains remaining waiters once.
SessionReset ==
    /\ pState /= "reset"
    /\ pState' = "reset"
    /\ cState' = "reset"
    /\ pWaiter' = FALSE
    /\ cWaiter' = FALSE
    /\ pResumes' = IF pWaiter THEN pResumes + 1 ELSE pResumes
    /\ cResumes' = IF cWaiter THEN cResumes + 1 ELSE cResumes

StutterDone ==
    /\ (pState \in {"merged", "reset"} /\ cState \in {"merged", "reset"})
    /\ UNCHANGED vars

Next ==
    \/ ChildMerges
    \/ ParentSettles
    \/ SessionReset
    \/ StutterDone

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ pState \in {"running", "held", "merged", "reset"}
    /\ cState \in {"running", "merged", "reset"}
    /\ pWaiter \in BOOLEAN
    /\ cWaiter \in BOOLEAN
    /\ pResumes \in 0..2
    /\ cResumes \in 0..2

BottomUpMergeOrder ==
    (pState = "merged") => (cState = "merged")

NoDoubleWaiterResume ==
    /\ pResumes <= 1
    /\ cResumes <= 1

WaiterReleasedWhenSettled ==
    /\ (pState \in {"merged", "reset"} => (~pWaiter /\ pResumes = 1))
    /\ (cState \in {"merged", "reset"} => (~cWaiter /\ cResumes = 1))

====
