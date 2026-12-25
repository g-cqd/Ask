; id: shouldReplayThinkingBlock
; claim: formal contract and trap-freedom proof for SessionReplay.shouldReplayThinkingBlock(hasVisibleContent:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |hasVisibleContent| (_ BitVec 64))

; obligation: shouldReplayThinkingBlock_non_vacuity (preconditions of `SessionReplay.shouldReplayThinkingBlock(hasVisibleContent:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |hasVisibleContent| (_ bv0 64)) (bvsle |hasVisibleContent| (_ bv1 64))))
(check-sat)
(pop)

; obligation: shouldReplayThinkingBlock_ensures_1 (postcondition `implies(hasVisibleContent == 1, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |hasVisibleContent| (_ bv0 64)) (bvsle |hasVisibleContent| (_ bv1 64))) (not (=> (= |hasVisibleContent| (_ bv1 64)) (= |hasVisibleContent| (_ bv1 64))))))
(check-sat)
(pop)

; obligation: shouldReplayThinkingBlock_ensures_2 (postcondition `implies(hasVisibleContent == 0, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |hasVisibleContent| (_ bv0 64)) (bvsle |hasVisibleContent| (_ bv1 64))) (not (=> (= |hasVisibleContent| (_ bv0 64)) (not (= |hasVisibleContent| (_ bv1 64)))))))
(check-sat)
(pop)
