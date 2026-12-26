; id: acceptsCacheAge
; claim: formal contract and trap-freedom proof for ModelCatalogFile.acceptsCacheAge(ageSeconds:maxAgeSeconds:allowStale:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |ageSeconds| (_ BitVec 64))
(declare-const |maxAgeSeconds| (_ BitVec 64))
(declare-const |allowStale| (_ BitVec 64))

; obligation: acceptsCacheAge_non_vacuity (preconditions of `ModelCatalogFile.acceptsCacheAge(ageSeconds:maxAgeSeconds:allowStale:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))))
(check-sat)
(pop)

; obligation: acceptsCacheAge_ensures_1 (postcondition `implies(ageSeconds < 0, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (bvslt |ageSeconds| (_ bv0 64))) (not (=> (bvslt |ageSeconds| (_ bv0 64)) (not false)))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (= |allowStale| (_ bv1 64))) (not (=> (bvslt |ageSeconds| (_ bv0 64)) (not true)))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (not (= |allowStale| (_ bv1 64)))) (not (=> (bvslt |ageSeconds| (_ bv0 64)) (not (bvslt |ageSeconds| |maxAgeSeconds|)))))))
(check-sat)
(pop)

; obligation: acceptsCacheAge_ensures_2 (postcondition `implies(ageSeconds >= 0 && allowStale == 1, result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (bvslt |ageSeconds| (_ bv0 64))) (not (=> (and (bvsge |ageSeconds| (_ bv0 64)) (= |allowStale| (_ bv1 64))) false))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (= |allowStale| (_ bv1 64))) (not (=> (and (bvsge |ageSeconds| (_ bv0 64)) (= |allowStale| (_ bv1 64))) true))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (not (= |allowStale| (_ bv1 64)))) (not (=> (and (bvsge |ageSeconds| (_ bv0 64)) (= |allowStale| (_ bv1 64))) (bvslt |ageSeconds| |maxAgeSeconds|))))))
(check-sat)
(pop)

; obligation: acceptsCacheAge_ensures_3 (postcondition `implies(ageSeconds >= 0 && ageSeconds < maxAgeSeconds && allowStale == 0, result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (bvslt |ageSeconds| (_ bv0 64))) (not (=> (and (and (bvsge |ageSeconds| (_ bv0 64)) (bvslt |ageSeconds| |maxAgeSeconds|)) (= |allowStale| (_ bv0 64))) false))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (= |allowStale| (_ bv1 64))) (not (=> (and (and (bvsge |ageSeconds| (_ bv0 64)) (bvslt |ageSeconds| |maxAgeSeconds|)) (= |allowStale| (_ bv0 64))) true))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (not (= |allowStale| (_ bv1 64)))) (not (=> (and (and (bvsge |ageSeconds| (_ bv0 64)) (bvslt |ageSeconds| |maxAgeSeconds|)) (= |allowStale| (_ bv0 64))) (bvslt |ageSeconds| |maxAgeSeconds|))))))
(check-sat)
(pop)

; obligation: acceptsCacheAge_ensures_4 (postcondition `implies(ageSeconds >= maxAgeSeconds && allowStale == 0, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (bvslt |ageSeconds| (_ bv0 64))) (not (=> (and (bvsge |ageSeconds| |maxAgeSeconds|) (= |allowStale| (_ bv0 64))) (not false)))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (= |allowStale| (_ bv1 64))) (not (=> (and (bvsge |ageSeconds| |maxAgeSeconds|) (= |allowStale| (_ bv0 64))) (not true)))) (and (and (and (and (bvsge |maxAgeSeconds| (_ bv1 64)) (bvsge |allowStale| (_ bv0 64)) (bvsle |allowStale| (_ bv1 64))) (not (bvslt |ageSeconds| (_ bv0 64)))) (not (= |allowStale| (_ bv1 64)))) (not (=> (and (bvsge |ageSeconds| |maxAgeSeconds|) (= |allowStale| (_ bv0 64))) (not (bvslt |ageSeconds| |maxAgeSeconds|)))))))
(check-sat)
(pop)
