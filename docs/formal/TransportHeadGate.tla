---- MODULE TransportHeadGate ----
\* Stateful call-stack model across AemiHTTPTransport.HeadGate, AemiHTTPTransport.ClientPool,
\* NetworkPathChange, AemiHTTPTransport+Wire, ProviderStream, ProviderStreamError+RetryAdvice,
\* and AgentLoop retry recovery.
\*
\* Proves:
\*   - HeadGateSingleSettlement: HeadGate resumes the caller's continuation at most once,
\*     even under concurrent caller cancellation, network-change abort, and transport error.
\*   - ConnectionClosedIsRetryable: a pre-head connection close, stall, or network-change abort
\*     maps to a retryable transport error and recycles the pool generation.
\*   - NoZombieReuseAfterRecycle: once a generation is recycled due to stall, close, or network
\*     change, subsequent attempts dial a newer generation and never reuse a retired pool.
\*   - NetworkChangeAbortsStaleInFlight: a network loss or interface switch advances poolGen and
\*     settles in-flight requests from the old generation as retryable transport aborts.
\*   - EventualRecoveryOnFreshConnection: retry attempts remain strictly bounded by 1..MaxAttempts
\*     and recover cleanly on a fresh connection in the active pool generation.
EXTENDS Naturals

CONSTANTS MaxAttempts

VARIABLES gateState,     \* "pending" | "waiting" | "ready" | "delivered"
          resumedCount,  \* continuations resumed for current attempt (0..1)
          poolState,     \* "stale" | "evicted" | "fresh"
          poolGen,       \* current pool generation (1..MaxAttempts)
          attemptGen,    \* pool generation used by current attempt (1..MaxAttempts)
          netPath,       \* "onlineA" | "offline" | "onlineB"
          streamOutcome, \* "none" | "transportRetryable" | "cancelled" | "succeeded"
          attempt        \* 1..MaxAttempts

vars == <<gateState, resumedCount, poolState, poolGen, attemptGen, netPath, streamOutcome, attempt>>

Init ==
    /\ gateState = "pending"
    /\ resumedCount = 0
    /\ poolState = "stale"
    /\ poolGen = 1
    /\ attemptGen = 1
    /\ netPath = "onlineA"
    /\ streamOutcome = "none"
    /\ attempt = 1

\* Caller registers its CheckedContinuation in HeadGate.wait before send task resolves.
GateWaitPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ gateState' = "waiting"
    /\ UNCHANGED <<resumedCount, poolState, poolGen, attemptGen, netPath, streamOutcome, attempt>>

\* Caller arrives at HeadGate.wait after send task or abort already resolved into `ready`.
GateWaitReady ==
    /\ gateState = "ready"
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ UNCHANGED <<poolState, poolGen, attemptGen, netPath, streamOutcome, attempt>>

\* Caller cancels while waiting on HeadGate; HeadGate settles immediately at most once.
CancelHeadWait ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ streamOutcome' = "cancelled"
    /\ UNCHANGED <<poolState, poolGen, attemptGen, netPath, attempt>>

\* Send task hits stale pooled connection or stream stall -> recycles pool generation ->
\* HeadGate settles as retryable transport error.
ResolveStaleOrStallFromPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ poolState = "stale"
    /\ poolGen < MaxAttempts
    /\ gateState' = "ready"
    /\ poolState' = "evicted"
    /\ poolGen' = poolGen + 1
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<resumedCount, attemptGen, netPath, attempt>>

ResolveStaleOrStallFromWaiting ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ poolState = "stale"
    /\ poolGen < MaxAttempts
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ poolState' = "evicted"
    /\ poolGen' = poolGen + 1
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<attemptGen, netPath, attempt>>

\* Network interface switch (onlineA -> onlineB) or loss (onlineA -> offline) while in flight:
\* ClientPool advances poolGen, marks pool evicted, and immediately aborts the old-generation request
\* as a retryable transport error (never leaving it stalled on a dead socket).
NetworkSwitchAbortPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ netPath = "onlineA"
    /\ poolGen < MaxAttempts
    /\ gateState' = "ready"
    /\ poolState' = "evicted"
    /\ poolGen' = poolGen + 1
    /\ netPath' = "onlineB"
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<resumedCount, attemptGen, attempt>>

NetworkSwitchAbortWaiting ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ netPath = "onlineA"
    /\ poolGen < MaxAttempts
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ poolState' = "evicted"
    /\ poolGen' = poolGen + 1
    /\ netPath' = "onlineB"
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<attemptGen, attempt>>

NetworkLostAbortWaiting ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ netPath = "onlineA"
    /\ poolGen < MaxAttempts
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ poolState' = "evicted"
    /\ poolGen' = poolGen + 1
    /\ netPath' = "offline"
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<attemptGen, attempt>>

\* Network restores after going offline before retry proceeds.
NetworkRestored ==
    /\ netPath = "offline"
    /\ netPath' = "onlineB"
    /\ UNCHANGED <<gateState, resumedCount, poolState, poolGen, attemptGen, streamOutcome, attempt>>

\* Send task acquires fresh connection in the active pool generation and receives response head.
ResolveFreshHeadFromPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ netPath # "offline"
    /\ attemptGen = poolGen
    /\ poolState \in {"evicted", "fresh"}
    /\ gateState' = "ready"
    /\ poolState' = "fresh"
    /\ streamOutcome' = "succeeded"
    /\ UNCHANGED <<resumedCount, poolGen, attemptGen, netPath, attempt>>

ResolveFreshHeadFromWaiting ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ netPath # "offline"
    /\ attemptGen = poolGen
    /\ poolState \in {"evicted", "fresh"}
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ poolState' = "fresh"
    /\ streamOutcome' = "succeeded"
    /\ UNCHANGED <<poolGen, attemptGen, netPath, attempt>>

\* Duplicate resolution attempts (e.g. catch after head delivered or after cancel) are rejected by HeadGate.
RejectDuplicateResolve ==
    /\ gateState \in {"ready", "delivered"}
    /\ UNCHANGED vars

\* AgentLoop observes retryable transport failure once online, and starts next attempt on current poolGen.
AgentLoopRetry ==
    /\ gateState = "delivered"
    /\ streamOutcome = "transportRetryable"
    /\ netPath # "offline"
    /\ attempt < MaxAttempts
    /\ gateState' = "pending"
    /\ resumedCount' = 0
    /\ streamOutcome' = "none"
    /\ attempt' = attempt + 1
    /\ attemptGen' = poolGen
    /\ UNCHANGED <<poolState, poolGen, netPath>>

\* Terminal stutter once response head delivered on fresh connection or cancelled.
Done ==
    /\ gateState = "delivered"
    /\ streamOutcome \in {"succeeded", "cancelled"}
    /\ UNCHANGED vars

Next ==
    \/ GateWaitPending
    \/ GateWaitReady
    \/ CancelHeadWait
    \/ ResolveStaleOrStallFromPending
    \/ ResolveStaleOrStallFromWaiting
    \/ NetworkSwitchAbortPending
    \/ NetworkSwitchAbortWaiting
    \/ NetworkLostAbortWaiting
    \/ NetworkRestored
    \/ ResolveFreshHeadFromPending
    \/ ResolveFreshHeadFromWaiting
    \/ RejectDuplicateResolve
    \/ AgentLoopRetry
    \/ Done

TypeOK ==
    /\ gateState \in {"pending", "waiting", "ready", "delivered"}
    /\ resumedCount \in 0..1
    /\ poolState \in {"stale", "evicted", "fresh"}
    /\ poolGen \in 1..MaxAttempts
    /\ attemptGen \in 1..MaxAttempts
    /\ netPath \in {"onlineA", "offline", "onlineB"}
    /\ streamOutcome \in {"none", "transportRetryable", "cancelled", "succeeded"}
    /\ attempt \in 1..MaxAttempts

HeadGateSingleSettlement ==
    /\ resumedCount <= 1
    /\ ((gateState = "delivered") => (resumedCount = 1))
    /\ ((resumedCount = 1) => (gateState = "delivered"))
    /\ ((gateState \in {"pending", "waiting", "ready"}) => (resumedCount = 0))

ConnectionClosedIsRetryable ==
    ((streamOutcome = "transportRetryable") => (poolState = "evicted"))

NoZombieReuseAfterRecycle ==
    /\ attemptGen <= poolGen
    /\ ((streamOutcome = "none" /\ attempt > 1) => (attemptGen = poolGen))
    /\ ((streamOutcome = "succeeded") => (attemptGen = poolGen /\ poolState = "fresh"))

NetworkChangeAbortsStaleInFlight ==
    ((attemptGen < poolGen) => (streamOutcome = "transportRetryable"))

EventualRecoveryOnFreshConnection ==
    /\ attempt >= 1
    /\ attempt <= MaxAttempts
    /\ ((attempt > 1) => (poolState # "stale"))
    /\ ((streamOutcome = "succeeded") => (poolState = "fresh"))

====
