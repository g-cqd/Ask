; id: admitsExecution
; claim: formal contract and trap-freedom proof for AskExtensionPolicy.admitsExecution(enabled:hashMatches:crashesInWindow:maxCrashes:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |enabled| (_ BitVec 64))
(declare-const |hashMatches| (_ BitVec 64))
(declare-const |crashesInWindow| (_ BitVec 64))
(declare-const |maxCrashes| (_ BitVec 64))

; obligation: admitsExecution_non_vacuity (preconditions of `AskExtensionPolicy.admitsExecution(enabled:hashMatches:crashesInWindow:maxCrashes:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |enabled| (_ bv0 64)) (bvsle |enabled| (_ bv1 64)) (bvsge |hashMatches| (_ bv0 64)) (bvsle |hashMatches| (_ bv1 64)) (bvsge |crashesInWindow| (_ bv0 64)) (bvsge |maxCrashes| (_ bv1 64)) (bvsle |maxCrashes| (_ bv100 64))))
(check-sat)
(pop)

; obligation: admitsExecution_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |enabled| (_ bv0 64)) (bvsle |enabled| (_ bv1 64)) (bvsge |hashMatches| (_ bv0 64)) (bvsle |hashMatches| (_ bv1 64)) (bvsge |crashesInWindow| (_ bv0 64)) (bvsge |maxCrashes| (_ bv1 64)) (bvsle |maxCrashes| (_ bv100 64))) (not (bvsge (ite (and (and (= |enabled| (_ bv1 64)) (= |hashMatches| (_ bv1 64))) (bvslt |crashesInWindow| |maxCrashes|)) (_ bv1 64) (_ bv0 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: admitsExecution_ensures_2 (postcondition `result <= 1` holds on all exit paths)
(push)
(assert (and (and (bvsge |enabled| (_ bv0 64)) (bvsle |enabled| (_ bv1 64)) (bvsge |hashMatches| (_ bv0 64)) (bvsle |hashMatches| (_ bv1 64)) (bvsge |crashesInWindow| (_ bv0 64)) (bvsge |maxCrashes| (_ bv1 64)) (bvsle |maxCrashes| (_ bv100 64))) (not (bvsle (ite (and (and (= |enabled| (_ bv1 64)) (= |hashMatches| (_ bv1 64))) (bvslt |crashesInWindow| |maxCrashes|)) (_ bv1 64) (_ bv0 64)) (_ bv1 64)))))
(check-sat)
(pop)

; obligation: admitsExecution_ensures_3 (postcondition `implies(enabled == 0, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |enabled| (_ bv0 64)) (bvsle |enabled| (_ bv1 64)) (bvsge |hashMatches| (_ bv0 64)) (bvsle |hashMatches| (_ bv1 64)) (bvsge |crashesInWindow| (_ bv0 64)) (bvsge |maxCrashes| (_ bv1 64)) (bvsle |maxCrashes| (_ bv100 64))) (not (=> (= |enabled| (_ bv0 64)) (= (ite (and (and (= |enabled| (_ bv1 64)) (= |hashMatches| (_ bv1 64))) (bvslt |crashesInWindow| |maxCrashes|)) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: admitsExecution_ensures_4 (postcondition `implies(hashMatches == 0, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |enabled| (_ bv0 64)) (bvsle |enabled| (_ bv1 64)) (bvsge |hashMatches| (_ bv0 64)) (bvsle |hashMatches| (_ bv1 64)) (bvsge |crashesInWindow| (_ bv0 64)) (bvsge |maxCrashes| (_ bv1 64)) (bvsle |maxCrashes| (_ bv100 64))) (not (=> (= |hashMatches| (_ bv0 64)) (= (ite (and (and (= |enabled| (_ bv1 64)) (= |hashMatches| (_ bv1 64))) (bvslt |crashesInWindow| |maxCrashes|)) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: admitsExecution_ensures_5 (postcondition `implies(crashesInWindow >= maxCrashes, result == 0)` holds on all exit paths)
(push)
(assert (and (and (bvsge |enabled| (_ bv0 64)) (bvsle |enabled| (_ bv1 64)) (bvsge |hashMatches| (_ bv0 64)) (bvsle |hashMatches| (_ bv1 64)) (bvsge |crashesInWindow| (_ bv0 64)) (bvsge |maxCrashes| (_ bv1 64)) (bvsle |maxCrashes| (_ bv100 64))) (not (=> (bvsge |crashesInWindow| |maxCrashes|) (= (ite (and (and (= |enabled| (_ bv1 64)) (= |hashMatches| (_ bv1 64))) (bvslt |crashesInWindow| |maxCrashes|)) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)
