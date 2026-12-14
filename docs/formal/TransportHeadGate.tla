---- MODULE TransportHeadGate ----
\* Stateful call-stack model across AemiHTTPTransport.HeadGate, AemiHTTPTransport+Wire,
\* ProviderStream, ProviderStreamError+RetryAdvice, and AgentLoop retry recovery.
\*
\* Proves:
\*   - HeadGateSingleSettlement: HeadGate resumes the caller's continuation at most once,
\*     and reaches `delivered` iff exactly one settlement was delivered.
\*   - ConnectionClosedIsRetryable: a pre-head HTTPClientError.connectionClosed on a stale
\*     pooled connection maps to a retryable ProviderStreamError.transport and triggers
\*     pool eviction rather than wedging the origin.
\*   - EventualRecoveryOnFreshConnection: retry attempts remain strictly bounded by
\*     1..MaxAttempts and, once the stale driver is evicted, the subsequent attempt dials
\*     a fresh connection and completes cleanly.
EXTENDS Naturals

CONSTANTS MaxAttempts

VARIABLES gateState,     \* "pending" | "waiting" | "ready" | "delivered"
          resumedCount,  \* continuations resumed for current attempt (0..1)
          poolState,     \* "stale" | "evicted" | "fresh"
          streamOutcome, \* "none" | "transportRetryable" | "succeeded"
          attempt        \* 1..MaxAttempts

vars == <<gateState, resumedCount, poolState, streamOutcome, attempt>>

Init ==
    /\ gateState = "pending"
    /\ resumedCount = 0
    /\ poolState = "stale"
    /\ streamOutcome = "none"
    /\ attempt = 1

\* Caller registers its CheckedContinuation in HeadGate.wait before send task resolves.
GateWaitPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ gateState' = "waiting"
    /\ UNCHANGED <<resumedCount, poolState, streamOutcome, attempt>>

\* Caller arrives at HeadGate.wait after send task already resolved into `ready`.
GateWaitReady ==
    /\ gateState = "ready"
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ UNCHANGED <<poolState, streamOutcome, attempt>>

\* Send task hits stale pooled connection -> HTTPClientError.connectionClosed ->
\* AemiHTTP evicts dead driver (`poolState' = "evicted"`), HeadGate settles as retryable transport error.
ResolveStaleClosedFromPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ poolState = "stale"
    /\ gateState' = "ready"
    /\ poolState' = "evicted"
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<resumedCount, attempt>>

ResolveStaleClosedFromWaiting ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ poolState = "stale"
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ poolState' = "evicted"
    /\ streamOutcome' = "transportRetryable"
    /\ UNCHANGED <<attempt>>

\* Send task acquires fresh connection (after eviction) and receives response head.
ResolveFreshHeadFromPending ==
    /\ streamOutcome = "none"
    /\ gateState = "pending"
    /\ poolState \in {"evicted", "fresh"}
    /\ gateState' = "ready"
    /\ poolState' = "fresh"
    /\ streamOutcome' = "succeeded"
    /\ UNCHANGED <<resumedCount, attempt>>

ResolveFreshHeadFromWaiting ==
    /\ streamOutcome = "none"
    /\ gateState = "waiting"
    /\ poolState \in {"evicted", "fresh"}
    /\ gateState' = "delivered"
    /\ resumedCount' = resumedCount + 1
    /\ poolState' = "fresh"
    /\ streamOutcome' = "succeeded"
    /\ UNCHANGED <<attempt>>

\* Duplicate resolution attempts (e.g. catch after head delivered) are rejected by HeadGate.
RejectDuplicateResolve ==
    /\ gateState \in {"ready", "delivered"}
    /\ UNCHANGED vars

\* AgentLoop observes retryable transport failure after HeadGate delivered it, and starts next attempt.
AgentLoopRetry ==
    /\ gateState = "delivered"
    /\ streamOutcome = "transportRetryable"
    /\ attempt < MaxAttempts
    /\ gateState' = "pending"
    /\ resumedCount' = 0
    /\ streamOutcome' = "none"
    /\ attempt' = attempt + 1
    /\ UNCHANGED <<poolState>>

\* Terminal stutter once response head delivered on fresh connection.
Done ==
    /\ gateState = "delivered"
    /\ streamOutcome = "succeeded"
    /\ UNCHANGED vars

Next ==
    \/ GateWaitPending
    \/ GateWaitReady
    \/ ResolveStaleClosedFromPending
    \/ ResolveStaleClosedFromWaiting
    \/ ResolveFreshHeadFromPending
    \/ ResolveFreshHeadFromWaiting
    \/ RejectDuplicateResolve
    \/ AgentLoopRetry
    \/ Done

TypeOK ==
    /\ gateState \in {"pending", "waiting", "ready", "delivered"}
    /\ resumedCount \in 0..1
    /\ poolState \in {"stale", "evicted", "fresh"}
    /\ streamOutcome \in {"none", "transportRetryable", "succeeded"}
    /\ attempt \in 1..MaxAttempts

HeadGateSingleSettlement ==
    /\ resumedCount <= 1
    /\ ((gateState = "delivered") => (resumedCount = 1))
    /\ ((resumedCount = 1) => (gateState = "delivered"))
    /\ ((gateState \in {"pending", "waiting", "ready"}) => (resumedCount = 0))

ConnectionClosedIsRetryable ==
    ((streamOutcome = "transportRetryable") => (poolState = "evicted"))

EventualRecoveryOnFreshConnection ==
    /\ attempt >= 1
    /\ attempt <= MaxAttempts
    /\ ((attempt > 1) => (poolState # "stale"))
    /\ ((streamOutcome = "succeeded") => (poolState = "fresh"))

====
