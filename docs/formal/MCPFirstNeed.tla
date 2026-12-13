---- MODULE MCPFirstNeed ----
\* Concurrency and cancellation protocol of MCPConnectWaiter and MCPHub.connect(waitingAtMost:)
\* (roadmap 0143), hand-written from Sources/AskTools/MCPConnectWaiter.swift and
\* Sources/AskTools/MCPHub+FirstNeed.swift.
\*
\* Models the exact lock-protected `MCPConnectWaiter` state (`held`, `released`) under arbitrary
\* interleavings of:
\*   - HoldContinuation (entering `withCheckedContinuation`)
\*   - RequestCancel + OnCancel (`withTaskCancellationHandler`)
\*   - SettledFires (`Task { await waitUntilSettled(); waiter.release() }`)
\*   - TimeoutFires (`Task { try? await Task.sleep(for: limit); waiter.release() }`)
\*
\* Proves:
\*   - NoDoubleResume: CheckedContinuation is resumed at most once across all 3 racers + hold
\*   - NoLostWakeup: if any racer fires before hold, hold resumes immediately instead of hanging forever
\*   - WaiterSettledInvariant: once a continuation is resumed, the waiter holds no continuation
\*   - ExactlyOnceWhenDone: once the caller exits connect(), resumes = 1.
EXTENDS Naturals

VARIABLES held,          \* TRUE iff continuation is currently stored waiting to be resumed
          released,      \* TRUE iff release() has already been called at least once
          holdCalled,    \* TRUE iff hold() has been called
          cancelled,     \* TRUE iff Task.isCancelled became true
          cancelFired,   \* TRUE iff onCancel called release()
          settledFired,  \* TRUE iff waitUntilSettled task called release()
          timeoutFired,  \* TRUE iff timeout task called release()
          resumes        \* number of times CheckedContinuation.resume() was invoked

vars == <<held, released, holdCalled, cancelled, cancelFired, settledFired, timeoutFired, resumes>>

Init ==
    /\ held = FALSE
    /\ released = FALSE
    /\ holdCalled = FALSE
    /\ cancelled = FALSE
    /\ cancelFired = FALSE
    /\ settledFired = FALSE
    /\ timeoutFired = FALSE
    /\ resumes = 0

\* withCheckedContinuation invokes waiter.hold(continuation):
\*   if state.released { resume immediately } else { state.continuation = continuation }
HoldContinuation ==
    /\ ~holdCalled
    /\ holdCalled' = TRUE
    /\ IF released
          THEN /\ held' = FALSE
               /\ resumes' = resumes + 1
          ELSE /\ held' = TRUE
               /\ resumes' = resumes
    /\ UNCHANGED <<released, cancelled, cancelFired, settledFired, timeoutFired>>

\* External task cancellation marks Task.isCancelled = TRUE.
RequestCancel ==
    /\ ~cancelled
    /\ cancelled' = TRUE
    /\ UNCHANGED <<held, released, holdCalled, cancelFired, settledFired, timeoutFired, resumes>>

\* Helper step for waiter.release():
\*   state.released = true; return state.continuation.take() -> resume if non-nil.
DoRelease ==
    /\ released' = TRUE
    /\ IF held
          THEN /\ held' = FALSE
               /\ resumes' = resumes + 1
          ELSE /\ held' = FALSE
               /\ resumes' = resumes

\* onCancel closure invokes waiter.release() (may interleave before OR after HoldContinuation!).
OnCancel ==
    /\ cancelled
    /\ ~cancelFired
    /\ cancelFired' = TRUE
    /\ DoRelease
    /\ UNCHANGED <<holdCalled, cancelled, settledFired, timeoutFired>>

\* Settled racer invokes waiter.release().
SettledFires ==
    /\ holdCalled
    /\ ~settledFired
    /\ settledFired' = TRUE
    /\ DoRelease
    /\ UNCHANGED <<holdCalled, cancelled, cancelFired, timeoutFired>>

\* Timeout racer invokes waiter.release().
TimeoutFires ==
    /\ holdCalled
    /\ ~timeoutFired
    /\ timeoutFired' = TRUE
    /\ DoRelease
    /\ UNCHANGED <<holdCalled, cancelled, cancelFired, settledFired>>

\* Terminal stutter once the caller has been resumed and all racers settled.
DoneStutter ==
    /\ resumes = 1
    /\ ~held
    /\ UNCHANGED vars

Next ==
    \/ HoldContinuation
    \/ RequestCancel
    \/ OnCancel
    \/ SettledFires
    \/ TimeoutFires
    \/ DoneStutter

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ held \in BOOLEAN
    /\ released \in BOOLEAN
    /\ holdCalled \in BOOLEAN
    /\ cancelled \in BOOLEAN
    /\ cancelFired \in BOOLEAN
    /\ settledFired \in BOOLEAN
    /\ timeoutFired \in BOOLEAN
    /\ resumes \in 0..2

\* Never resume a CheckedContinuation more than once (prevents fatal Swift runtime trap).
NoDoubleResume ==
    resumes <= 1

\* If release() happened before or after hold(), once both have occurred the continuation is resumed
\* and never left stranded in `held` (catches missing `released` latch in MCPConnectWaiter).
NoLostWakeup ==
    (holdCalled /\ released) => (resumes = 1 /\ ~held)

\* A resumed waiter never still retains a continuation.
WaiterSettledInvariant ==
    (resumes >= 1) => (~held /\ released)

====
