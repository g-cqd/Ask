; id: summaryCacheHitMatches
; claim: formal contract and trap-freedom proof for SessionSummaryCache.summaryCacheHitMatches(sizeMatches:mtimeMatches:isEncrypted:)
; expect: sat unsat unsat unsat
(set-logic QF_BV)
(declare-const |sizeMatches| (_ BitVec 64))
(declare-const |mtimeMatches| (_ BitVec 64))
(declare-const |isEncrypted| (_ BitVec 64))

; obligation: summaryCacheHitMatches_non_vacuity (preconditions of `SessionSummaryCache.summaryCacheHitMatches(sizeMatches:mtimeMatches:isEncrypted:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))))
(check-sat)
(pop)

; obligation: summaryCacheHitMatches_ensures_1 (postcondition `implies(isEncrypted == 1, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))) (not (= |isEncrypted| (_ bv0 64)))) (not (=> (= |isEncrypted| (_ bv1 64)) (not false)))) (and (and (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))) (= |isEncrypted| (_ bv0 64))) (not (=> (= |isEncrypted| (_ bv1 64)) (not (and (= |sizeMatches| (_ bv1 64)) (= |mtimeMatches| (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: summaryCacheHitMatches_ensures_2 (postcondition `implies(isEncrypted == 0 && sizeMatches == 1 && mtimeMatches == 1, result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))) (not (= |isEncrypted| (_ bv0 64)))) (not (=> (and (and (= |isEncrypted| (_ bv0 64)) (= |sizeMatches| (_ bv1 64))) (= |mtimeMatches| (_ bv1 64))) false))) (and (and (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))) (= |isEncrypted| (_ bv0 64))) (not (=> (and (and (= |isEncrypted| (_ bv0 64)) (= |sizeMatches| (_ bv1 64))) (= |mtimeMatches| (_ bv1 64))) (and (= |sizeMatches| (_ bv1 64)) (= |mtimeMatches| (_ bv1 64))))))))
(check-sat)
(pop)

; obligation: summaryCacheHitMatches_ensures_3 (postcondition `implies(sizeMatches == 0 || mtimeMatches == 0, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))) (not (= |isEncrypted| (_ bv0 64)))) (not (=> (or (= |sizeMatches| (_ bv0 64)) (= |mtimeMatches| (_ bv0 64))) (not false)))) (and (and (and (bvsge |sizeMatches| (_ bv0 64)) (bvsle |sizeMatches| (_ bv1 64)) (bvsge |mtimeMatches| (_ bv0 64)) (bvsle |mtimeMatches| (_ bv1 64)) (bvsge |isEncrypted| (_ bv0 64)) (bvsle |isEncrypted| (_ bv1 64))) (= |isEncrypted| (_ bv0 64))) (not (=> (or (= |sizeMatches| (_ bv0 64)) (= |mtimeMatches| (_ bv0 64))) (not (and (= |sizeMatches| (_ bv1 64)) (= |mtimeMatches| (_ bv1 64)))))))))
(check-sat)
(pop)
