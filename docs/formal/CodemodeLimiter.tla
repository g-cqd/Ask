---- MODULE CodemodeLimiter ----
\* Concurrency and cancellation protocol of CodemodeLimiter (ADR-0156), hand-written from
\* Sources/AskTools/CodemodeLimiter.swift.
\*
\* Models the exact Mutex-protected state (`free`, FIFO `waiting` queue) together with Swift Concurrency's
\* `withTaskCancellationHandler` + `withCheckedContinuation` interleavings:
\*   - cancellation arriving BEFORE `withCheckedContinuation` acquires the mutex (`allocId` -> `OnCancel` -> `EnterLock`)
\*   - cancellation arriving WHILE queued (`waiting` -> `OnCancel`)
\*   - cancellation racing with `release()` handing off a permit (`waiting` -> `Release` vs `OnCancel`)
\*
\* Proves permit conservation (no leak, no over-allocation), mutual exclusion of continuation resumes
\* (no fatal `CheckedContinuation` double-resume), non-starvation of free permits (`Len(waiting) > 0 => free = 0`),
\* and absence of orphaned cancelled waiters.
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS Tasks, Capacity

VARIABLES free,         \* number of currently unheld permits (0..Capacity)
          waiting,      \* FIFO queue of waiting tasks
          pc,           \* per-task control state
          cancelled,    \* per-task Task.isCancelled flag
          cancelFired,  \* whether onCancel has already executed for the task
          resumes       \* number of times the task's CheckedContinuation was resumed

vars == <<free, waiting, pc, cancelled, cancelFired, resumes>>

Init ==
    /\ free = Capacity
    /\ waiting = <<>>
    /\ pc = [t \in Tasks |-> "idle"]
    /\ cancelled = [t \in Tasks |-> FALSE]
    /\ cancelFired = [t \in Tasks |-> FALSE]
    /\ resumes = [t \in Tasks |-> 0]

\* Helper: membership in a sequence.
InQueue(q, x) == \E i \in 1..Len(q) : q[i] = x

\* Task calls acquire(), allocates an id, and enters withTaskCancellationHandler before locking inside withCheckedContinuation.
StartAcquire(t) ==
    /\ pc[t] = "idle"
    /\ pc' = [pc EXCEPT ![t] = "allocId"]
    /\ UNCHANGED <<free, waiting, cancelled, cancelFired, resumes>>

\* External task cancellation sets Task.isCancelled = true before onCancel runs.
RequestCancel(t) ==
    /\ pc[t] \in {"allocId", "waiting", "holding"}
    /\ ~cancelled[t]
    /\ cancelled' = [cancelled EXCEPT ![t] = TRUE]
    /\ UNCHANGED <<free, waiting, pc, cancelFired, resumes>>

\* withCheckedContinuation acquires state.withLock:
\*   if Task.isCancelled { return false }
\*   if state.free > 0 { state.free -= 1; return true }
\*   state.waiting.append((id, resume))
EnterContinuationLock(t) ==
    /\ pc[t] = "allocId"
    /\ IF cancelled[t]
          THEN /\ pc' = [pc EXCEPT ![t] = "done"]
               /\ resumes' = [resumes EXCEPT ![t] = resumes[t] + 1]
               /\ UNCHANGED <<free, waiting>>
          ELSE IF free > 0
                  THEN /\ free' = free - 1
                       /\ pc' = [pc EXCEPT ![t] = "holding"]
                       /\ resumes' = [resumes EXCEPT ![t] = resumes[t] + 1]
                       /\ UNCHANGED waiting
                  ELSE /\ waiting' = Append(waiting, t)
                       /\ pc' = [pc EXCEPT ![t] = "waiting"]
                       /\ UNCHANGED <<free, resumes>>
    /\ UNCHANGED <<cancelled, cancelFired>>

\* onCancel closure acquires state.withLock and removes id from waiting if present, resuming with false.
OnCancel(t) ==
    /\ cancelled[t]
    /\ ~cancelFired[t]
    /\ cancelFired' = [cancelFired EXCEPT ![t] = TRUE]
    /\ IF InQueue(waiting, t)
          THEN \E i \in 1..Len(waiting) :
               /\ waiting[i] = t
               /\ waiting' = SubSeq(waiting, 1, i - 1) \o SubSeq(waiting, i + 1, Len(waiting))
               /\ pc' = [pc EXCEPT ![t] = "done"]
               /\ resumes' = [resumes EXCEPT ![t] = resumes[t] + 1]
          ELSE /\ UNCHANGED <<waiting, pc, resumes>>
    /\ UNCHANGED <<free, cancelled>>

\* Caller holding a permit runs defer { limiter.release() }:
\* hands the permit directly to Head(waiting) if any, otherwise increments free.
Release(t) ==
    /\ pc[t] = "holding"
    /\ IF Len(waiting) > 0
          THEN LET w == Head(waiting) IN
               /\ waiting' = Tail(waiting)
               /\ pc' = [x \in Tasks |-> IF x = t THEN "done" ELSE IF x = w THEN "holding" ELSE pc[x]]
               /\ resumes' = [resumes EXCEPT ![w] = resumes[w] + 1]
               /\ UNCHANGED free
          ELSE /\ free' = free + 1
               /\ pc' = [pc EXCEPT ![t] = "done"]
               /\ UNCHANGED <<waiting, resumes>>
    /\ UNCHANGED <<cancelled, cancelFired>>

DoneStutter ==
    /\ \A t \in Tasks : pc[t] = "done"
    /\ UNCHANGED <<free, waiting, pc, cancelled, cancelFired, resumes>>

Next ==
    \/ DoneStutter
    \/ \E t \in Tasks :
        \/ StartAcquire(t)
        \/ RequestCancel(t)
        \/ EnterContinuationLock(t)
        \/ OnCancel(t)
        \/ Release(t)

Spec == Init /\ [][Next]_vars

Holders == {t \in Tasks : pc[t] = "holding"}

TypeOK ==
    /\ free \in 0..Capacity
    /\ pc \in [Tasks -> {"idle", "allocId", "waiting", "holding", "done"}]
    /\ cancelled \in [Tasks -> BOOLEAN]
    /\ cancelFired \in [Tasks -> BOOLEAN]
    /\ resumes \in [Tasks -> 0..2]
    /\ Len(waiting) <= Cardinality(Tasks)

\* Exact conservation of permits: free + held always equals Capacity (no leaks, no over-allocation).
PermitConservation ==
    free + Cardinality(Holders) = Capacity

\* No CheckedContinuation is ever resumed more than once (prevents fatal Swift runtime trap).
NoDoubleResume ==
    \A t \in Tasks : resumes[t] <= 1

\* No waiter sits in the queue while a permit is free, and every queued task is in "waiting" with 0 resumes.
QueueConsistency ==
    /\ (Len(waiting) > 0 => free = 0)
    /\ (\A i \in 1..Len(waiting) : pc[waiting[i]] = "waiting" /\ resumes[waiting[i]] = 0)
    /\ (\A t \in Tasks : pc[t] = "waiting" => InQueue(waiting, t))

\* A task whose onCancel already ran can never remain stranded in the waiting queue.
NoOrphanedWaiter ==
    \A t \in Tasks : pc[t] = "waiting" => ~cancelFired[t]

\* Every completed or holding task resumed its continuation exactly once.
ExactlyOnceOnExit ==
    \A t \in Tasks : (pc[t] \in {"holding", "done"}) => resumes[t] = 1

====
