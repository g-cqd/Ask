---- MODULE ModelLimitPersistence ----
\* Stateful lifecycle model across ModelCatalogFile (stale-while-revalidate),
\* ModelDiscovery+Limits, RunSettings.preservingKnownLimits, ThinkingDiscovery.lookup,
\* and AgentLoop.learnContextWindow across 24-hour catalog TTL expiration and model switches.
\*
\* Proves:
\*   - StaleCachePreservesKnownWindow: once a model's window has been cached or observed,
\*     crossing the 24h catalog TTL never drops the model's knownWindow to 0 or its compaction
\*     tier to the 150k fallback.
\*   - NoPremature150kAmnesia: an active turn on a model whose cache was populated never
\*     triggers a premature 150k fallback compaction due to 24h TTL expiration.
\*   - FreshCacheAlwaysFullBudget: once a deferred catalog lookup refreshes the cache,
\*     the active loop immediately adopts the full window budget without waiting for a new run.
EXTENDS Naturals

VARIABLES cacheState,           \* "empty" | "fresh" | "stale"
          activeModel,          \* "neon" | "other"
          knownWindow,          \* 0 (unknown) | 1 (known 1M/target window)
          thinkingPending,      \* BOOLEAN: fresh thinking lookup scheduled for next request
          effectiveCompactTier, \* "fallback150k" | "fullWindow"
          prematureCompaction   \* BOOLEAN: whether a 24h-expired cache triggered 150k fallback

vars == <<cacheState, activeModel, knownWindow, thinkingPending, effectiveCompactTier, prematureCompaction>>

Init ==
    /\ cacheState = "fresh"
    /\ activeModel = "neon"
    /\ knownWindow = 1
    /\ thinkingPending = FALSE
    /\ effectiveCompactTier = "fullWindow"
    /\ prematureCompaction = FALSE

\* 24 hours elapse: on-disk catalog crosses the 86,400s TTL boundary.
CacheExpires24h ==
    /\ cacheState = "fresh"
    /\ cacheState' = "stale"
    /\ UNCHANGED <<activeModel, knownWindow, thinkingPending, effectiveCompactTier, prematureCompaction>>

\* Prompt starts -> refreshSettings reloads configuration for the SAME model.
\* ModelDiscovery+Limits reads with allowStale=true, and RunSettings.preservingKnownLimits
\* preserves knownWindow even if the cache were transiently empty; thinkingPending becomes TRUE
\* when cache is not fresh so the next request silently refreshes the catalog.
RefreshSettingsSameModelWithKnown ==
    /\ (cacheState \in {"fresh", "stale"} \/ knownWindow = 1)
    /\ knownWindow' = 1
    /\ thinkingPending' = (cacheState # "fresh")
    /\ effectiveCompactTier' = "fullWindow"
    /\ UNCHANGED <<cacheState, activeModel, prematureCompaction>>

RefreshSettingsSameModelUnknown ==
    /\ cacheState = "empty"
    /\ knownWindow = 0
    /\ knownWindow' = 0
    /\ thinkingPending' = TRUE
    /\ effectiveCompactTier' = "fallback150k"
    /\ UNCHANGED <<cacheState, activeModel, prematureCompaction>>

\* User switches to another model: previous model's window is never leaked across models.
\* If the new model is present in the fresh or stale cache, its own window is loaded.
SwitchModelWithCachedLimits ==
    /\ cacheState \in {"fresh", "stale"}
    /\ activeModel' = IF activeModel = "neon" THEN "other" ELSE "neon"
    /\ knownWindow' = 1
    /\ thinkingPending' = (cacheState # "fresh")
    /\ effectiveCompactTier' = "fullWindow"
    /\ UNCHANGED <<cacheState, prematureCompaction>>

SwitchModelWithoutCache ==
    /\ cacheState = "empty"
    /\ activeModel' = IF activeModel = "neon" THEN "other" ELSE "neon"
    /\ knownWindow' = 0
    /\ thinkingPending' = TRUE
    /\ effectiveCompactTier' = "fallback150k"
    /\ UNCHANGED <<cacheState, prematureCompaction>>

\* DeferredThinkingProvider runs ThinkingDiscovery.lookupWithDescriptor on the first request:
\* writes a fresh catalog to disk and immediately propagates contextWindow via learnContextWindow.
DeferredCatalogRefresh ==
    /\ thinkingPending
    /\ cacheState' = "fresh"
    /\ knownWindow' = 1
    /\ thinkingPending' = FALSE
    /\ effectiveCompactTier' = "fullWindow"
    /\ UNCHANGED <<activeModel, prematureCompaction>>

\* Pre-turn compaction check: would record prematureCompaction if a cached model fell back to 150k.
CheckCompactionBeforeTurn ==
    /\ prematureCompaction' =
        (prematureCompaction \/ (cacheState \in {"fresh", "stale"} /\ effectiveCompactTier = "fallback150k"))
    /\ UNCHANGED <<cacheState, activeModel, knownWindow, thinkingPending, effectiveCompactTier>>

Next ==
    \/ CacheExpires24h
    \/ RefreshSettingsSameModelWithKnown
    \/ RefreshSettingsSameModelUnknown
    \/ SwitchModelWithCachedLimits
    \/ SwitchModelWithoutCache
    \/ DeferredCatalogRefresh
    \/ CheckCompactionBeforeTurn

TypeOK ==
    /\ cacheState \in {"empty", "fresh", "stale"}
    /\ activeModel \in {"neon", "other"}
    /\ knownWindow \in 0..1
    /\ thinkingPending \in BOOLEAN
    /\ effectiveCompactTier \in {"fallback150k", "fullWindow"}
    /\ prematureCompaction \in BOOLEAN

StaleCachePreservesKnownWindow ==
    (cacheState = "stale") => (knownWindow = 1 /\ effectiveCompactTier = "fullWindow")

NoPremature150kAmnesia ==
    ~prematureCompaction

FreshCacheAlwaysFullBudget ==
    (cacheState = "fresh" /\ ~thinkingPending) => (knownWindow = 1 /\ effectiveCompactTier = "fullWindow")

====
