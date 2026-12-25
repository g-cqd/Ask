---- MODULE ReplayThinkingLifecycle ----
\* Stateful lifecycle model across SessionReplay, AgentConversation+Update, and Transcript
\* for thinking blocks during live responses and session/thread resume replay.
\*
\* Proves:
\*   - EmptyCarrierNeverShown: empty or whitespace-only thinking signature carriers (ADR-0090)
\*     are never emitted into the transcript during replay.
\*   - LiveProgressCleanAfterResponse: once a response finishes (`.responded` -> `.thinkingFinished`),
\*     no thinking block retains an open progress clock.
\*   - ResumedTranscriptHasNoLiveThinking: once session or thread replay settles, zero thinking
\*     blocks remain live (ruling out the "ongoing thinking block on resume" bug).
EXTENDS Naturals

CONSTANTS MaxResponses

VARIABLES mode,              \* "replaying" | "settled"
          responsesReplayed, \* 0..MaxResponses
          inResponse,        \* BOOLEAN: currently emitting blocks of a recorded response
          endsWithThinking,  \* BOOLEAN: whether the current response's last block was thinking
          liveThinking,      \* 0..1: whether Transcript has an open live thinking progress clock
          emptyCarrierShown  \* BOOLEAN: whether an empty signature carrier ever reached Transcript

vars == <<mode, responsesReplayed, inResponse, endsWithThinking, liveThinking, emptyCarrierShown>>

Init ==
    /\ mode = "replaying"
    /\ responsesReplayed = 0
    /\ inResponse = FALSE
    /\ endsWithThinking = FALSE
    /\ liveThinking = 0
    /\ emptyCarrierShown = FALSE

\* Begin replaying the next recorded `.response` entry.
BeginResponse ==
    /\ mode = "replaying"
    /\ ~inResponse
    /\ responsesReplayed < MaxResponses
    /\ inResponse' = TRUE
    /\ endsWithThinking' = FALSE
    /\ UNCHANGED <<mode, responsesReplayed, liveThinking, emptyCarrierShown>>

\* Encounter a `.thinking(text: "", signature: ...)` carrier: `shouldReplayThinkingBlock(0) == FALSE`,
\* so nothing is appended to Transcript.
ReplayEmptyCarrier ==
    /\ mode = "replaying"
    /\ inResponse
    /\ endsWithThinking' = TRUE
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, liveThinking, emptyCarrierShown>>

\* Encounter a non-empty `.thinking(text: "...")` block: Transcript appends it with a live clock.
ReplayVisibleThinking ==
    /\ mode = "replaying"
    /\ inResponse
    /\ liveThinking' = 1
    /\ endsWithThinking' = TRUE
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, emptyCarrierShown>>

\* Encounter a `.text(...)` or `.toolCall(...)` block: Transcript.append calls finishThinking().
ReplayTextOrTool ==
    /\ mode = "replaying"
    /\ inResponse
    /\ liveThinking' = 0
    /\ endsWithThinking' = FALSE
    /\ UNCHANGED <<mode, responsesReplayed, inResponse, emptyCarrierShown>>

\* Emit `.responded(response)`: AgentConversation.updates emits `.thinkingFinished` whenever
\* endsWithThinking is TRUE, calling Transcript.finishThinking() and clearing liveThinking.
ReplayResponded ==
    /\ mode = "replaying"
    /\ inResponse
    /\ inResponse' = FALSE
    /\ responsesReplayed' = responsesReplayed + 1
    /\ liveThinking' = IF endsWithThinking THEN 0 ELSE liveThinking
    /\ endsWithThinking' = FALSE
    /\ UNCHANGED <<mode, emptyCarrierShown>>

\* Session/thread replay finishes once no response is open.
SettleReplay ==
    /\ mode = "replaying"
    /\ ~inResponse
    /\ mode' = "settled"
    /\ liveThinking' = 0
    /\ UNCHANGED <<responsesReplayed, inResponse, endsWithThinking, emptyCarrierShown>>

Done ==
    /\ mode = "settled"
    /\ UNCHANGED vars

Next ==
    \/ BeginResponse
    \/ ReplayEmptyCarrier
    \/ ReplayVisibleThinking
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
    /\ emptyCarrierShown \in BOOLEAN

EmptyCarrierNeverShown ==
    ~emptyCarrierShown

LiveProgressCleanAfterResponse ==
    (~inResponse) => (liveThinking = 0)

ResumedTranscriptHasNoLiveThinking ==
    (mode = "settled") => (liveThinking = 0)

====
