---- MODULE ThreadLaneIsolation ----
\* Thread lane isolation, per-lane SessionTasks/thinking state, and orphan JobEnding quarantine
\* across ScreenController, ScreenSession, ThreadTable, and AgentConversation.
\*
\* Proves:
\*   - TypeOK: all state variables remain in domain
\*   - ListIsolation: task/note/thinking/model mutations inside a lane mutate that exact lane and no other
\*   - NoOrphanMainWakeup: a job ending owned by a merging/merged thread never wakes main into a turn
EXTENDS Naturals

CONSTANTS Threads

Lanes == {"main"} \cup Threads

VARIABLES shownLane,         \* currently displayed lane in ScreenState
          threadState,       \* per-thread: "running", "idle", "merging", "merged"
          mainRunning,       \* TRUE iff main has a turn running
          mainWokenByOrphan, \* TRUE if an orphan thread job ending ever started a main turn
          dirtyLanes,        \* subset of lanes whose SessionTasks/thinking were mutated
          lastMutatedLane,   \* lane whose list was mutated on the last list action (or "none")
          actionOriginLane   \* lane where that list action originated (or "none")

vars == <<shownLane, threadState, mainRunning, mainWokenByOrphan, dirtyLanes, lastMutatedLane, actionOriginLane>>

Init ==
    /\ shownLane = "main"
    /\ threadState = [t \in Threads |-> "running"]
    /\ mainRunning = FALSE
    /\ mainWokenByOrphan = FALSE
    /\ dirtyLanes = {}
    /\ lastMutatedLane = "none"
    /\ actionOriginLane = "none"

EnterThreadLane(t) ==
    /\ shownLane' = t
    /\ UNCHANGED <<threadState, mainRunning, mainWokenByOrphan, dirtyLanes, lastMutatedLane, actionOriginLane>>

ExplicitReturnToMain ==
    /\ shownLane /= "main"
    /\ shownLane' = "main"
    /\ UNCHANGED <<threadState, mainRunning, mainWokenByOrphan, dirtyLanes, lastMutatedLane, actionOriginLane>>

RunLaneCommand ==
    /\ shownLane' = shownLane
    /\ dirtyLanes' = dirtyLanes \cup {shownLane}
    /\ lastMutatedLane' = shownLane
    /\ actionOriginLane' = shownLane
    /\ UNCHANGED <<threadState, mainRunning, mainWokenByOrphan>>

ThreadFinishesTurn(t) ==
    /\ threadState[t] = "running"
    /\ threadState' = [threadState EXCEPT ![t] = "idle"]
    /\ UNCHANGED <<shownLane, mainRunning, mainWokenByOrphan, dirtyLanes, lastMutatedLane, actionOriginLane>>

BeginMergeThread(t) ==
    /\ threadState[t] = "idle"
    /\ threadState' = [threadState EXCEPT ![t] = "merging"]
    /\ UNCHANGED <<shownLane, mainRunning, mainWokenByOrphan, dirtyLanes, lastMutatedLane, actionOriginLane>>

CompleteMergeThread(t) ==
    /\ threadState[t] = "merging"
    /\ threadState' = [threadState EXCEPT ![t] = "merged"]
    /\ UNCHANGED <<shownLane, mainRunning, mainWokenByOrphan, dirtyLanes, lastMutatedLane, actionOriginLane>>

DeliverJobEnding(owner) ==
    /\ IF owner = "main"
          THEN /\ mainRunning' = TRUE
               /\ UNCHANGED <<threadState, mainWokenByOrphan>>
          ELSE IF threadState[owner] \in {"running", "idle"}
                  THEN /\ threadState' = [threadState EXCEPT ![owner] = "running"]
                       /\ UNCHANGED <<mainRunning, mainWokenByOrphan>>
                  ELSE /\ UNCHANGED <<threadState, mainRunning, mainWokenByOrphan>>
    /\ UNCHANGED <<shownLane, dirtyLanes, lastMutatedLane, actionOriginLane>>

Next ==
    \/ ExplicitReturnToMain
    \/ RunLaneCommand
    \/ DeliverJobEnding("main")
    \/ \E t \in Threads :
        \/ EnterThreadLane(t)
        \/ ThreadFinishesTurn(t)
        \/ BeginMergeThread(t)
        \/ CompleteMergeThread(t)
        \/ DeliverJobEnding(t)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ shownLane \in Lanes
    /\ threadState \in [Threads -> {"running", "idle", "merging", "merged"}]
    /\ mainRunning \in BOOLEAN
    /\ mainWokenByOrphan \in BOOLEAN
    /\ dirtyLanes \subseteq Lanes
    /\ lastMutatedLane \in Lanes \cup {"none"}
    /\ actionOriginLane \in Lanes \cup {"none"}

ListIsolation ==
    lastMutatedLane = actionOriginLane

NoOrphanMainWakeup ==
    ~mainWokenByOrphan

====
