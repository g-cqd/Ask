; id: titleSplitCut
; claim: formal contract and trap-freedom proof for TaskPlanner.titleSplitCut(length:limit:lastSpace:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |length| (_ BitVec 64))
(declare-const |limit| (_ BitVec 64))
(declare-const |lastSpace| (_ BitVec 64))

; obligation: titleSplitCut_non_vacuity (preconditions of `TaskPlanner.titleSplitCut(length:limit:lastSpace:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |limit| (_ bv1 64)) (bvsgt |length| |limit|) (bvsge |lastSpace| (_ bv0 64)) (bvsle |lastSpace| |limit|)))
(check-sat)
(pop)

; obligation: titleSplitCut_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |limit| (_ bv1 64)) (bvsgt |length| |limit|) (bvsge |lastSpace| (_ bv0 64)) (bvsle |lastSpace| |limit|)) (not (bvsge (ite (and (and (bvsgt |length| |limit|) (bvsgt |lastSpace| (_ bv0 64))) (bvsle |lastSpace| |limit|)) |lastSpace| (_ bv0 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: titleSplitCut_ensures_2 (postcondition `result <= limit` holds on all exit paths)
(push)
(assert (and (and (bvsge |limit| (_ bv1 64)) (bvsgt |length| |limit|) (bvsge |lastSpace| (_ bv0 64)) (bvsle |lastSpace| |limit|)) (not (bvsle (ite (and (and (bvsgt |length| |limit|) (bvsgt |lastSpace| (_ bv0 64))) (bvsle |lastSpace| |limit|)) |lastSpace| (_ bv0 64)) |limit|))))
(check-sat)
(pop)

; obligation: titleSplitCut_ensures_3 (postcondition `implies(lastSpace == 0, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |limit| (_ bv1 64)) (bvsgt |length| |limit|) (bvsge |lastSpace| (_ bv0 64)) (bvsle |lastSpace| |limit|)) (not (=> (= |lastSpace| (_ bv0 64)) (= (ite (and (and (bvsgt |length| |limit|) (bvsgt |lastSpace| (_ bv0 64))) (bvsle |lastSpace| |limit|)) |lastSpace| (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: titleSplitCut_ensures_4 (postcondition `implies(lastSpace > 0, result == lastSpace)` holds on all exit paths)
(push)
(assert (and (and (bvsge |limit| (_ bv1 64)) (bvsgt |length| |limit|) (bvsge |lastSpace| (_ bv0 64)) (bvsle |lastSpace| |limit|)) (not (=> (bvsgt |lastSpace| (_ bv0 64)) (= (ite (and (and (bvsgt |length| |limit|) (bvsgt |lastSpace| (_ bv0 64))) (bvsle |lastSpace| |limit|)) |lastSpace| (_ bv0 64)) |lastSpace|)))))
(check-sat)
(pop)
