; id: initialPlaces
; claim: formal contract and trap-freedom proof for CodemodeLimiter.initialPlaces(_:)
; expect: unsat
(set-logic QF_BV)
(declare-const |places| (_ BitVec 64))

; obligation: initialPlaces_ensures_1 (postcondition `result >= 1` holds on all exit paths)
(push)
(assert (and true (not (bvsge (ite (bvslt |places| (_ bv1 64)) (_ bv1 64) |places|) (_ bv1 64)))))
(check-sat)
(pop)
