---- MODULE JobLifecycle ----
\* Concurrency, waiter, cancellation, and teardown protocol of Job (roadmap 0031, ADR-0027),
\* hand-written from Sources/AskTools/Job.swift, Job+Waiting.swift, and Job+Stopping.swift.
\*
\* Models a running Job with two concurrent tool waiters (`Waiters = {w1, w2}`) racing against:
\*   - output arrival matching a waiter's needle (`OutputMatches`)
\*   - task cancellation (`RequestCancel` -> `OnCancel`)
\*   - job termination (`FinishJob`, resuming all remaining waiters and setting `endReported`)
\*
\* Proves:
\*   - NoDoubleResume: no waiter's CheckedContinuation is ever resumed more than once
\*   - NoOrphanedWaiter: no waiter stays in `inMap` after `onCancel` or after `FinishJob`
\*   - EndedImpliesCleanState: once the job ends, `inMap` is empty and `taskHeld` is FALSE
\*   - EndReportedConsistency: if a waiter returned `.ended` on a nil-needle wait, `endReported` is TRUE
\*   - ExactlyOnceOnExit: every waiter that exited (`pc = "done"`) resumed its continuation exactly once.
EXTENDS Naturals

CONSTANTS Waiters

VARIABLES status,        \* "running" or "ended"
          taskHeld,      \* TRUE while state.task != nil
          endReported,   \* state.endReported
          pc,            \* per-waiter: "idle", "preLock", "waiting", "done"
          inMap,         \* per-waiter: TRUE iff key is currently stored in state.waiters
          hasNeedle,     \* per-waiter: TRUE (wait for needle) or FALSE (wait for end)
          cancelled,     \* per-waiter: Task.isCancelled
          cancelFired,   \* per-waiter: onCancel has executed
          outcome,       \* per-waiter: "none", "found", "ended", "cancelled"
          resumes        \* per-waiter: number of CheckedContinuation resumes

vars == <<status, taskHeld, endReported, pc, inMap, hasNeedle, cancelled, cancelFired, outcome, resumes>>

Init ==
    /\ status = "running"
    /\ taskHeld = TRUE
    /\ endReported = FALSE
    /\ pc = [w \in Waiters |-> "idle"]
    /\ inMap = [w \in Waiters |-> FALSE]
    /\ hasNeedle = [w \in Waiters |-> FALSE]
    /\ cancelled = [w \in Waiters |-> FALSE]
    /\ cancelFired = [w \in Waiters |-> FALSE]
    /\ outcome = [w \in Waiters |-> "none"]
    /\ resumes = [w \in Waiters |-> 0]

\* Waiter calls wait(for: needle) (either with or without needle) and allocates key before locking.
StartWait(w, wantNeedle) ==
    /\ pc[w] = "idle"
    /\ pc' = [pc EXCEPT ![w] = "preLock"]
    /\ hasNeedle' = [hasNeedle EXCEPT ![w] = wantNeedle]
    /\ UNCHANGED <<status, taskHeld, endReported, inMap, cancelled, cancelFired, outcome, resumes>>

\* External task cancellation sets Task.isCancelled.
RequestCancel(w) ==
    /\ pc[w] \in {"preLock", "waiting"}
    /\ ~cancelled[w]
    /\ cancelled' = [cancelled EXCEPT ![w] = TRUE]
    /\ UNCHANGED <<status, taskHeld, endReported, pc, inMap, hasNeedle, cancelFired, outcome, resumes>>

\* Waiter acquires state.withLock inside withCheckedContinuation:
\*   if status != .running -> immediate .ended (and if needle == nil, endReported = true)
\*   else if Task.isCancelled -> immediate .cancelled
\*   else -> insert into state.waiters[key]
WaitEnterLock(w) ==
    /\ pc[w] = "preLock"
    /\ IF status /= "running"
          THEN /\ pc' = [pc EXCEPT ![w] = "done"]
               /\ outcome' = [outcome EXCEPT ![w] = "ended"]
               /\ resumes' = [resumes EXCEPT ![w] = resumes[w] + 1]
               /\ endReported' = IF ~hasNeedle[w] THEN TRUE ELSE endReported
               /\ UNCHANGED inMap
          ELSE IF cancelled[w]
                  THEN /\ pc' = [pc EXCEPT ![w] = "done"]
                       /\ outcome' = [outcome EXCEPT ![w] = "cancelled"]
                       /\ resumes' = [resumes EXCEPT ![w] = resumes[w] + 1]
                       /\ UNCHANGED <<inMap, endReported>>
                  ELSE /\ pc' = [pc EXCEPT ![w] = "waiting"]
                       /\ inMap' = [inMap EXCEPT ![w] = TRUE]
                       /\ UNCHANGED <<outcome, resumes, endReported>>
    /\ UNCHANGED <<status, taskHeld, hasNeedle, cancelled, cancelFired>>

\* onCancel removes key from state.waiters and resumes with .cancelled if present.
OnCancel(w) ==
    /\ cancelled[w]
    /\ ~cancelFired[w]
    /\ cancelFired' = [cancelFired EXCEPT ![w] = TRUE]
    /\ IF inMap[w]
          THEN /\ inMap' = [inMap EXCEPT ![w] = FALSE]
               /\ pc' = [pc EXCEPT ![w] = "done"]
               /\ outcome' = [outcome EXCEPT ![w] = "cancelled"]
               /\ resumes' = [resumes EXCEPT ![w] = resumes[w] + 1]
          ELSE /\ UNCHANGED <<inMap, pc, outcome, resumes>>
    /\ UNCHANGED <<status, taskHeld, endReported, hasNeedle, cancelled>>

\* Job.received(_:) matches a queued needle waiter, removes it from state.waiters, and resumes with .found.
OutputMatches(w) ==
    /\ status = "running"
    /\ inMap[w]
    /\ hasNeedle[w]
    /\ inMap' = [inMap EXCEPT ![w] = FALSE]
    /\ pc' = [pc EXCEPT ![w] = "done"]
    /\ outcome' = [outcome EXCEPT ![w] = "found"]
    /\ resumes' = [resumes EXCEPT ![w] = resumes[w] + 1]
    /\ UNCHANGED <<status, taskHeld, endReported, hasNeedle, cancelled, cancelFired>>

\* Job.finish(_:) sets status = ended, drops task, marks endReported if any reporting waiter was queued,
\* removes all queued waiters, and resumes each with .ended.
FinishJob ==
    /\ status = "running"
    /\ status' = "ended"
    /\ taskHeld' = FALSE
    /\ endReported' = IF \E w \in Waiters : inMap[w] THEN TRUE ELSE endReported
    /\ inMap' = [w \in Waiters |-> FALSE]
    /\ pc' = [w \in Waiters |-> IF inMap[w] THEN "done" ELSE pc[w]]
    /\ outcome' = [w \in Waiters |-> IF inMap[w] THEN "ended" ELSE outcome[w]]
    /\ resumes' = [w \in Waiters |-> IF inMap[w] THEN resumes[w] + 1 ELSE resumes[w]]
    /\ UNCHANGED <<hasNeedle, cancelled, cancelFired>>

DoneStutter ==
    /\ status = "ended"
    /\ \A w \in Waiters : pc[w] \in {"idle", "done"}
    /\ UNCHANGED vars

Next ==
    \/ FinishJob
    \/ DoneStutter
    \/ \E w \in Waiters :
        \/ StartWait(w, FALSE)
        \/ StartWait(w, TRUE)
        \/ RequestCancel(w)
        \/ WaitEnterLock(w)
        \/ OnCancel(w)
        \/ OutputMatches(w)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ status \in {"running", "ended"}
    /\ taskHeld \in BOOLEAN
    /\ endReported \in BOOLEAN
    /\ pc \in [Waiters -> {"idle", "preLock", "waiting", "done"}]
    /\ inMap \in [Waiters -> BOOLEAN]
    /\ hasNeedle \in [Waiters -> BOOLEAN]
    /\ cancelled \in [Waiters -> BOOLEAN]
    /\ cancelFired \in [Waiters -> BOOLEAN]
    /\ outcome \in [Waiters -> {"none", "found", "ended", "cancelled"}]
    /\ resumes \in [Waiters -> 0..2]

NoDoubleResume ==
    \A w \in Waiters : resumes[w] <= 1

NoOrphanedWaiter ==
    \A w \in Waiters :
        /\ (inMap[w] => (pc[w] = "waiting" /\ status = "running" /\ ~cancelFired[w]))
        /\ (pc[w] = "waiting" => inMap[w])

EndedImpliesCleanState ==
    (status = "ended") => (~taskHeld /\ \A w \in Waiters : ~inMap[w])

EndReportedConsistency ==
    \A w \in Waiters : (outcome[w] = "ended" /\ ~hasNeedle[w]) => endReported

ExactlyOnceOnExit ==
    \A w \in Waiters : (pc[w] = "done") => resumes[w] = 1

====
