; id: headRemainingCapacity
; claim: formal contract and trap-freedom proof for OutputBuffer.headRemainingCapacity(headCount:keeping:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |headCount| (_ BitVec 64))
(declare-const |keeping| (_ BitVec 64))

; obligation: headRemainingCapacity_non_vacuity (preconditions of `OutputBuffer.headRemainingCapacity(headCount:keeping:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |keeping| (_ bv0 64)) (bvsge |headCount| (_ bv0 64)) (bvsle |headCount| |keeping|)))
(check-sat)
(pop)

; obligation: headRemainingCapacity_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (bvsge |keeping| (_ bv0 64)) (bvsge |headCount| (_ bv0 64)) (bvsle |headCount| |keeping|)) (not (= (bvsub ((_ sign_extend 1) |keeping|) ((_ sign_extend 1) |headCount|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |keeping|) ((_ sign_extend 1) |headCount|))))))))
(check-sat)
(pop)

; obligation: headRemainingCapacity_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |keeping| (_ bv0 64)) (bvsge |headCount| (_ bv0 64)) (bvsle |headCount| |keeping|)) (not (bvsge (bvsub |keeping| |headCount|) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: headRemainingCapacity_ensures_2 (postcondition `result <= keeping` holds on all exit paths)
(push)
(assert (and (and (bvsge |keeping| (_ bv0 64)) (bvsge |headCount| (_ bv0 64)) (bvsle |headCount| |keeping|)) (not (bvsle (bvsub |keeping| |headCount|) |keeping|))))
(check-sat)
(pop)

; obligation: headRemainingCapacity_ensures_3 (postcondition `headCount + result == keeping` holds on all exit paths)
(push)
(assert (and (and (bvsge |keeping| (_ bv0 64)) (bvsge |headCount| (_ bv0 64)) (bvsle |headCount| |keeping|)) (not (= (bvadd |headCount| (bvsub |keeping| |headCount|)) |keeping|))))
(check-sat)
(pop)

; obligation: headRemainingCapacity_trap-freedom_2 (checked `+` does not overflow)
(push)
(assert (and (and (bvsge |keeping| (_ bv0 64)) (bvsge |headCount| (_ bv0 64)) (bvsle |headCount| |keeping|)) (not (= (bvadd ((_ sign_extend 1) |headCount|) ((_ sign_extend 1) (bvsub |keeping| |headCount|))) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |headCount|) ((_ sign_extend 1) (bvsub |keeping| |headCount|)))))))))
(check-sat)
(pop)
