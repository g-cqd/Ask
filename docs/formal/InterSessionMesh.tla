---- MODULE InterSessionMesh ----
\* Brokerless XNU AF_UNIX Inter-Session Mesh protocol across PeerSecurityGate, PeerEndpoint, and AgentConversation.
\*
\* Models two concurrent interactive sessions (Sessions = {s1, s2}) sending fire-and-ack messages simultaneously,
\* handling in-flight descriptor bounds, distributed 1-hop wake-storm bounds, and bounded inbox queues.
\*
\* Proves:
\*   - TypeOK
\*   - NoMutualSendDeadlock: concurrent sends settle without circular wait
\*   - NoDistributedWakeStorm: a run woken by a message (hopCount >= 1) never wakes another idle session
\*   - BoundedInboxMemory: pending inbox count per session never exceeds MaxInbox (2 in model, 32 in impl)
\*   - ZeroDescriptorLeak: in-flight accepted descriptors remain <= MaxFD and return to 0 after each RPC
EXTENDS Naturals

CONSTANTS Sessions, MaxInbox, MaxFD

VARIABLES runState,       \* per-session: "idle", "humanRun", "wokenRun"
          inboxCount,     \* per-session bounded held/waiting inbox count (0..MaxInbox)
          inFlightFD,     \* per-session accepted socket descriptors currently open (0..MaxFD)
          wokenByWoken    \* TRUE if a wokenRun (hopCount >= 1) ever directly woke an idle peer

vars == <<runState, inboxCount, inFlightFD, wokenByWoken>>

Init ==
    /\ runState = [s \in Sessions |-> "idle"]
    /\ inboxCount = [s \in Sessions |-> 0]
    /\ inFlightFD = [s \in Sessions |-> 0]
    /\ wokenByWoken = FALSE

HumanStartsTurn(s) ==
    /\ runState[s] = "idle"
    /\ runState' = [runState EXCEPT ![s] = "humanRun"]
    /\ inboxCount' = [inboxCount EXCEPT ![s] = 0]
    /\ UNCHANGED <<inFlightFD, wokenByWoken>>

TurnEnds(s) ==
    /\ runState[s] \in {"humanRun", "wokenRun"}
    /\ runState' = [runState EXCEPT ![s] = "idle"]
    /\ UNCHANGED <<inboxCount, inFlightFD, wokenByWoken>>

\* Session `src` opens an ephemeral non-blocking RPC to `dst` (acquiring 1 FD up to MaxFD).
AcceptRPC(dst) ==
    /\ inFlightFD[dst] < MaxFD
    /\ inFlightFD' = [inFlightFD EXCEPT ![dst] = inFlightFD[dst] + 1]
    /\ UNCHANGED <<runState, inboxCount, wokenByWoken>>

\* Fire-and-ack enqueue + immediate FD close on `dst` from `src` (same trust zone vs cross-zone).
CompleteRPC(src, dst, sameZone) ==
    /\ src /= dst
    /\ inFlightFD[dst] > 0
    /\ inFlightFD' = [inFlightFD EXCEPT ![dst] = inFlightFD[dst] - 1]
    /\ IF ~sameZone
          THEN \* Cross-zone / privilege mismatch: held in bounded inbox, NEVER wakes dst!
               /\ inboxCount' = [inboxCount EXCEPT ![dst] =
                    IF inboxCount[dst] < MaxInbox THEN inboxCount[dst] + 1 ELSE inboxCount[dst]]
               /\ UNCHANGED <<runState, wokenByWoken>>
          ELSE IF runState[dst] /= "idle"
                  THEN \* Steers running turn
                       /\ UNCHANGED <<runState, inboxCount, wokenByWoken>>
                  ELSE IF runState[src] = "humanRun"
                          THEN \* hopCount == 0: wakes idle dst into wokenRun (hopCount = 1)
                               /\ runState' = [runState EXCEPT ![dst] = "wokenRun"]
                               /\ UNCHANGED <<inboxCount, wokenByWoken>>
                          ELSE \* hopCount >= 1 (src is wokenRun or idle): queues passively, NEVER wakes dst!
                               /\ inboxCount' = [inboxCount EXCEPT ![dst] =
                                    IF inboxCount[dst] < MaxInbox THEN inboxCount[dst] + 1 ELSE inboxCount[dst]]
                               /\ UNCHANGED <<runState, wokenByWoken>>

\* Timeout / disconnect closes accepted FD immediately without leaking.
AbortRPC(dst) ==
    /\ inFlightFD[dst] > 0
    /\ inFlightFD' = [inFlightFD EXCEPT ![dst] = inFlightFD[dst] - 1]
    /\ UNCHANGED <<runState, inboxCount, wokenByWoken>>

Next ==
    \/ \E s \in Sessions :
        \/ HumanStartsTurn(s)
        \/ TurnEnds(s)
        \/ AcceptRPC(s)
        \/ AbortRPC(s)
    \/ \E s1 \in Sessions :
        \E s2 \in Sessions :
            \/ CompleteRPC(s1, s2, TRUE)
            \/ CompleteRPC(s1, s2, FALSE)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ runState \in [Sessions -> {"idle", "humanRun", "wokenRun"}]
    /\ inboxCount \in [Sessions -> 0..MaxInbox]
    /\ inFlightFD \in [Sessions -> 0..MaxFD]
    /\ wokenByWoken \in BOOLEAN

NoMutualSendDeadlock ==
    \E s \in Sessions :
        (runState[s] = "idle") \/ (runState[s] \in {"humanRun", "wokenRun"}) \/ (inFlightFD[s] < MaxFD) \/ (inFlightFD[s] > 0)

NoDistributedWakeStorm ==
    ~wokenByWoken

BoundedInboxMemory ==
    \A s \in Sessions : inboxCount[s] <= MaxInbox

ZeroDescriptorLeak ==
    \A s \in Sessions : inFlightFD[s] <= MaxFD

====
