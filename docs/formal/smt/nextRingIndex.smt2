; id: nextRingIndex
; claim: formal contract and trap-freedom proof for OutputBuffer.nextRingIndex(current:keeping:)
; expect: sat unsat unsat unsat
(set-logic QF_BV)
(declare-const |current| (_ BitVec 64))
(declare-const |keeping| (_ BitVec 64))

; obligation: nextRingIndex_non_vacuity (preconditions of `OutputBuffer.nextRingIndex(current:keeping:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |keeping| (_ bv1 64)) (bvsle |keeping| (_ bv1000000000 64)) (bvsge |current| (_ bv0 64)) (bvslt |current| |keeping|)))
(check-sat)
(pop)

; obligation: nextRingIndex_trap-freedom_1 (checked `+` does not overflow)
(push)
(assert (and (and (bvsge |keeping| (_ bv1 64)) (bvsle |keeping| (_ bv1000000000 64)) (bvsge |current| (_ bv0 64)) (bvslt |current| |keeping|)) (not (= (bvadd ((_ sign_extend 1) |current|) ((_ sign_extend 1) (_ bv1 64))) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |current|) ((_ sign_extend 1) (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: nextRingIndex_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |keeping| (_ bv1 64)) (bvsle |keeping| (_ bv1000000000 64)) (bvsge |current| (_ bv0 64)) (bvslt |current| |keeping|)) (not (bvsge (ite (= (bvadd |current| (_ bv1 64)) |keeping|) (_ bv0 64) (bvadd |current| (_ bv1 64))) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: nextRingIndex_ensures_2 (postcondition `result < keeping` holds on all exit paths)
(push)
(assert (and (and (bvsge |keeping| (_ bv1 64)) (bvsle |keeping| (_ bv1000000000 64)) (bvsge |current| (_ bv0 64)) (bvslt |current| |keeping|)) (not (bvslt (ite (= (bvadd |current| (_ bv1 64)) |keeping|) (_ bv0 64) (bvadd |current| (_ bv1 64))) |keeping|))))
(check-sat)
(pop)
