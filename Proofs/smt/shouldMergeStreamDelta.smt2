; id: shouldMergeStreamDelta
; claim: formal contract and trap-freedom proof for Transcript.shouldMergeStreamDelta(targetKind:lastKind:lastThinkingLive:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |targetKind| (_ BitVec 64))
(declare-const |lastKind| (_ BitVec 64))
(declare-const |lastThinkingLive| (_ BitVec 64))

; obligation: shouldMergeStreamDelta_non_vacuity (preconditions of `Transcript.shouldMergeStreamDelta(targetKind:lastKind:lastThinkingLive:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))))
(check-sat)
(pop)

; obligation: shouldMergeStreamDelta_ensures_1 (postcondition `implies(targetKind == 0 && lastKind == 0, result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64)))) (not (=> (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))) true))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64)))) (not (=> (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))) true))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (not (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))))) (not (=> (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))) false)))))
(check-sat)
(pop)

; obligation: shouldMergeStreamDelta_ensures_2 (postcondition `implies(targetKind == 1 && lastKind == 1 && lastThinkingLive == 1, result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64)))) (not (=> (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))) true))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64)))) (not (=> (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))) true))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (not (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))))) (not (=> (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))) false)))))
(check-sat)
(pop)

; obligation: shouldMergeStreamDelta_ensures_3 (postcondition `implies(targetKind == 1 && lastKind == 1 && lastThinkingLive == 0, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64)))) (not (=> (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv0 64))) (not true)))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64)))) (not (=> (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv0 64))) (not true)))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (not (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))))) (not (=> (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv0 64))) (not false))))))
(check-sat)
(pop)

; obligation: shouldMergeStreamDelta_ensures_4 (postcondition `implies(targetKind != lastKind, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64)))) (not (=> (not (= |targetKind| |lastKind|)) (not true)))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64)))) (not (=> (not (= |targetKind| |lastKind|)) (not true)))) (and (and (and (and (bvsge |targetKind| (_ bv0 64)) (bvsle |targetKind| (_ bv1 64)) (bvsge |lastKind| (_ bv0 64)) (bvsle |lastKind| (_ bv2 64)) (bvsge |lastThinkingLive| (_ bv0 64)) (bvsle |lastThinkingLive| (_ bv1 64))) (not (and (= |targetKind| (_ bv0 64)) (= |lastKind| (_ bv0 64))))) (not (and (and (= |targetKind| (_ bv1 64)) (= |lastKind| (_ bv1 64))) (= |lastThinkingLive| (_ bv1 64))))) (not (=> (not (= |targetKind| |lastKind|)) (not false))))))
(check-sat)
(pop)
