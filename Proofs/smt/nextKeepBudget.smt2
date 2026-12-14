; id: nextKeepBudget
; claim: formal contract and trap-freedom proof for Compaction.nextKeepBudget(_:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |keep| (_ BitVec 64))

; obligation: nextKeepBudget_non_vacuity (preconditions of `Compaction.nextKeepBudget(_:)` are satisfiable (non-vacuous))
(push)
(assert (bvsge |keep| (_ bv1 64)))
(check-sat)
(pop)

; obligation: nextKeepBudget_trap-freedom_1 (checked `/` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (and (bvsge |keep| (_ bv1 64)) (bvsgt |keep| (_ bv1 64))) (not (and (not (= (_ bv2 64) (_ bv0 64))) (not (and (= |keep| #x8000000000000000) (= (_ bv2 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: nextKeepBudget_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (bvsge |keep| (_ bv1 64)) (not (bvsge (ite (bvsgt |keep| (_ bv1 64)) (bvsdiv |keep| (_ bv2 64)) (_ bv0 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: nextKeepBudget_ensures_2 (postcondition `result < keep` holds on all exit paths)
(push)
(assert (and (bvsge |keep| (_ bv1 64)) (not (bvslt (ite (bvsgt |keep| (_ bv1 64)) (bvsdiv |keep| (_ bv2 64)) (_ bv0 64)) |keep|))))
(check-sat)
(pop)

; obligation: nextKeepBudget_ensures_3 (postcondition `implies(keep == 1, result == 0)` holds on all exit paths)
(push)
(assert (and (bvsge |keep| (_ bv1 64)) (not (=> (= |keep| (_ bv1 64)) (= (ite (bvsgt |keep| (_ bv1 64)) (bvsdiv |keep| (_ bv2 64)) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: nextKeepBudget_ensures_4 (postcondition `implies(keep > 1, result >= 1)` holds on all exit paths)
(push)
(assert (and (bvsge |keep| (_ bv1 64)) (not (=> (bvsgt |keep| (_ bv1 64)) (bvsge (ite (bvsgt |keep| (_ bv1 64)) (bvsdiv |keep| (_ bv2 64)) (_ bv0 64)) (_ bv1 64))))))
(check-sat)
(pop)
