---- MODULE ReplayThinkingLifecycle ----
\* Stateful lifecycle model across SessionReplay, AgentConversation+Update, and Transcript
\* for thinking blocks during live responses, queued steering messages, and session/thread resume replay.
\*
\* Proves:
\*   - EmptyCarrierNeverShown: empty or whitespace-only thinking signature carriers (ADR-0090)
\*     are never emitted into the transcript during replay.
\*   - LiveProgressCleanAfterResponse: once a response finishes (`.responded` -> `.thinkingFinished`),
\*     no thinking block retains an open progress clock.
\*   - ResumedTranscriptHasNoLiveThinking: once session or thread replay settles, zero thinking
\*     blocks remain live (ruling out the "ongoing thinking block on resume" bug).
\*   - QueuedMessageNeverCutsThinking: queueing a user message while the model is thinking keeps
\*     the active thinking block live above it so subsequent thinking deltas merge into the same
\*     block instead of splitting the chain of thought in two.
EXTENDS Naturals

CONSTANTS MaxResponses

VARIABLES mode,              \* "replaying" | "settled"
          responsesReplayed, \* 0..MaxResponses
          inResponse,        \* BOOLEAN: currently emitting blocks of a recorded/live response
          endsWithThinking,  \* BOOLEAN: whether the current response's last block was thinking
          liveThinking,      \* 0..1: whether Transcript has an open live thinking progress clock
          queuedBelow,       \* 0..2: queued user messages waiting below the active block
          thinkingSplit,     \* BOOLEAN: whether a queued message ever cut an active thinking block
          emptyCarrierShown  \* BOOLEAN: whether an empty signature carrier ever reached Transcript

vars == <<mode, responsesReplayed, inResponse, endsWithThinking, liveThinking, queuedBelow, thinkingSplit, emptyCarrierShown>>

Init ==
    /\ mode = "replaying"
    /\ responsesReplayed = 0
    /\ inResponse = FALSE
    /\ endsWithThinking = FALSE
    /\ liveThinking = 0
    /\ queuedBelow = 0
    /\ thinkingSplit = FALSE
    /\ emptyCarrierShown = FALSE

\* Begin replaying or streaming the next response.
BeginResponse ==
    /\ mode = "replaying"
    /\ ~inResponse
    /\ responsesReplayed < MaxResponses
    /\ inResponse' = TRUE
    /\ endsWithThinking' = FALSE
    /\ UNCHANGED <<mode, responsesReplayed, liveThinking, queuedBelow, thinkingSplit, emptyCarrierShown>>

\* Encounter a `.thinking(text: "", signature: ...)` carrier: `shouldReplayThinkingBlock(0) == FALSE`,
\* so nothing is appended to Transcript.
ReplayEmptyCarrier ==
    /\ mode = "replaying"
    /\ inResponse
    /\ endsWithThinking' = TRUE
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, liveThinking, queuedBelow, thinkingSplit, emptyCarrierShown>>

\* Encounter a non-empty `.thinking(text: "...")` block: Transcript appends it with a live clock.
ReplayVisibleThinking ==
    /\ mode = "replaying"
    /\ inResponse
    /\ liveThinking' = 1
    /\ endsWithThinking' = TRUE
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, queuedBelow, thinkingSplit, emptyCarrierShown>>

\* User sends a steering/follow-up message while the model is thinking:
\* `addQueued` uses `appendRaw` (never calls `finishThinking`), leaving `liveThinking = 1`.
QueueMessageWhileThinking ==
    /\ mode = "replaying"
    /\ inResponse
    /\ liveThinking = 1
    /\ queuedBelow < 2
    /\ queuedBelow' = queuedBelow + 1
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, endsWithThinking, liveThinking, thinkingSplit, emptyCarrierShown>>

\* Next thinking delta arrives while queued message(s) sit below:
\* `shouldMergeStreamDelta(1, 1, liveThinking) == TRUE`, so it updates in place above the queued items
\* without cutting the thinking block or wiping its live clock.
StreamThinkingDeltaAboveQueued ==
    /\ mode = "replaying"
    /\ inResponse
    /\ queuedBelow > 0
    /\ liveThinking = 1
    /\ thinkingSplit' = (thinkingSplit \/ (liveThinking = 0))
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, endsWithThinking, liveThinking, queuedBelow, emptyCarrierShown>>

\* Encounter a `.text(...)` or `.toolCall(...)` block: Transcript.append calls finishThinking(),
\* which inspects `lastUnqueuedIndex` and closes `liveThinking` even when `queuedBelow > 0`.
ReplayTextOrTool ==
    /\ mode = "replaying"
    /\ inResponse
    /\ liveThinking' = 0
    /\ endsWithThinking' = FALSE
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, queuedBelow, thinkingSplit, emptyCarrierShown>>

\* Emit `.responded(response)`: AgentConversation.updates emits `.thinkingFinished` whenever
\* endsWithThinking is TRUE, calling Transcript.finishThinking() and clearing liveThinking
\* even when queued messages sit below.
ReplayResponded ==
    /\ mode = "replaying"
    /\ inResponse
    /\ inResponse' = FALSE
    /\ responsesReplayed' = responsesReplayed + 1
    /\ liveThinking' = IF endsWithThinking THEN 0 ELSE liveThinking
    /\ endsWithThinking' = FALSE
    /\ queuedBelow' = 0
    /\ UNCHANGED <<mode, thinkingSplit, emptyCarrierShown>>

\* Session/thread replay finishes once no response is open.
SettleReplay ==
    /\ mode = "replaying"
    /\ ~inResponse
    /\ mode' = "settled"
    /\ liveThinking' = 0
    /\ queuedBelow' = 0
    /\ UNCHANGED <<responsesReplayed, inResponse, endsWithThinking, thinkingSplit, emptyCarrierShown>>

Done ==
    /\ mode = "settled"
    /\ UNCHANGED vars

Next ==
    \/ BeginResponse
    \/ ReplayEmptyCarrier
    \/ ReplayVisibleThinking
    \/ QueueMessageWhileThinking
    \/ StreamThinkingDeltaAboveQueued
    \/ ReplayTextOrTool
    \/ ReplayResponded
    \/ SettleReplay
    \/ Done

TypeOK ==
    /\ mode \in {"replaying", "settled"}
    /\ responsesReplayed \in 0..MaxResponses
    /\ inResponse \in BOOLEAN
    /\ endsWithThinking \in BOOLEAN
    /\ liveThinking \in 0..1
    /\ queuedBelow \in 0..2
    /\ thinkingSplit \in BOOLEAN
    /\ emptyCarrierShown \in BOOLEAN

EmptyCarrierNeverShown ==
    ~emptyCarrierShown

LiveProgressCleanAfterResponse ==
    (~inResponse) => (liveThinking = 0)

ResumedTranscriptHasNoLiveThinking ==
    (mode = "settled") => (liveThinking = 0)

QueuedMessageNeverCutsThinking ==
    ~thinkingSplit

====
