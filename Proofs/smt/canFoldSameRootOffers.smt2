; id: canFoldSameRootOffers
; claim: formal contract and trap-freedom proof for ModelChoices.canFoldSameRootOffers(accountCount:sameThinking:sameWindow:)
; expect: sat unsat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |accountCount| (_ BitVec 64))
(declare-const |sameThinking| (_ BitVec 64))
(declare-const |sameWindow| (_ BitVec 64))

; obligation: canFoldSameRootOffers_non_vacuity (preconditions of `ModelChoices.canFoldSameRootOffers(accountCount:sameThinking:sameWindow:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))))
(check-sat)
(pop)

; obligation: canFoldSameRootOffers_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))) (not (bvsge (ite (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: canFoldSameRootOffers_ensures_2 (postcondition `result <= 1` holds on all exit paths)
(push)
(assert (and (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))) (not (bvsle (ite (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv1 64)))))
(check-sat)
(pop)

; obligation: canFoldSameRootOffers_ensures_3 (postcondition `implies(accountCount == 1, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))) (not (=> (= |accountCount| (_ bv1 64)) (= (ite (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: canFoldSameRootOffers_ensures_4 (postcondition `implies(sameThinking == 0, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))) (not (=> (= |sameThinking| (_ bv0 64)) (= (ite (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: canFoldSameRootOffers_ensures_5 (postcondition `implies(sameWindow == 0, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))) (not (=> (= |sameWindow| (_ bv0 64)) (= (ite (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: canFoldSameRootOffers_ensures_6 (postcondition `implies(accountCount > 1 && sameThinking == 1 && sameWindow == 1, result == 1)` holds on all exit paths)
(push)
(assert (and (and (bvsge |accountCount| (_ bv1 64)) (bvsge |sameThinking| (_ bv0 64)) (bvsle |sameThinking| (_ bv1 64)) (bvsge |sameWindow| (_ bv0 64)) (bvsle |sameWindow| (_ bv1 64))) (not (=> (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (= (ite (and (and (bvsgt |accountCount| (_ bv1 64)) (= |sameThinking| (_ bv1 64))) (= |sameWindow| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv1 64))))))
(check-sat)
(pop)
