; id: preservedModelLimit
; claim: formal contract and trap-freedom proof for RunSettings.preservedModelLimit(fresh:previous:sameModel:)
; expect: sat unsat unsat unsat
(set-logic QF_BV)
(declare-const |fresh| (_ BitVec 64))
(declare-const |previous| (_ BitVec 64))
(declare-const |sameModel| (_ BitVec 64))

; obligation: preservedModelLimit_non_vacuity (preconditions of `RunSettings.preservedModelLimit(fresh:previous:sameModel:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))))
(check-sat)
(pop)

; obligation: preservedModelLimit_ensures_1 (postcondition `implies(fresh > 0, result == fresh)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))) (bvsgt |fresh| (_ bv0 64))) (not (=> (bvsgt |fresh| (_ bv0 64)) (= |fresh| |fresh|)))) (and (and (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))) (not (bvsgt |fresh| (_ bv0 64)))) (not (=> (bvsgt |fresh| (_ bv0 64)) (= (ite (= |sameModel| (_ bv1 64)) |previous| (_ bv0 64)) |fresh|))))))
(check-sat)
(pop)

; obligation: preservedModelLimit_ensures_2 (postcondition `implies(fresh == 0 && sameModel == 1, result == previous)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))) (bvsgt |fresh| (_ bv0 64))) (not (=> (and (= |fresh| (_ bv0 64)) (= |sameModel| (_ bv1 64))) (= |fresh| |previous|)))) (and (and (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))) (not (bvsgt |fresh| (_ bv0 64)))) (not (=> (and (= |fresh| (_ bv0 64)) (= |sameModel| (_ bv1 64))) (= (ite (= |sameModel| (_ bv1 64)) |previous| (_ bv0 64)) |previous|))))))
(check-sat)
(pop)

; obligation: preservedModelLimit_ensures_3 (postcondition `implies(fresh == 0 && sameModel == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))) (bvsgt |fresh| (_ bv0 64))) (not (=> (and (= |fresh| (_ bv0 64)) (= |sameModel| (_ bv0 64))) (= |fresh| (_ bv0 64))))) (and (and (and (bvsge |fresh| (_ bv0 64)) (bvsge |previous| (_ bv0 64)) (bvsge |sameModel| (_ bv0 64)) (bvsle |sameModel| (_ bv1 64))) (not (bvsgt |fresh| (_ bv0 64)))) (not (=> (and (= |fresh| (_ bv0 64)) (= |sameModel| (_ bv0 64))) (= (ite (= |sameModel| (_ bv1 64)) |previous| (_ bv0 64)) (_ bv0 64)))))))
(check-sat)
(pop)
