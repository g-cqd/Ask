; id: shouldArchiveSession
; claim: formal contract and trap-freedom proof for SessionArchival.shouldArchiveSession(ageDays:thresholdDays:isAlreadyFramed:isLocked:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |ageDays| (_ BitVec 64))
(declare-const |thresholdDays| (_ BitVec 64))
(declare-const |isAlreadyFramed| (_ BitVec 64))
(declare-const |isLocked| (_ BitVec 64))

; obligation: shouldArchiveSession_non_vacuity (preconditions of `SessionArchival.shouldArchiveSession(ageDays:thresholdDays:isAlreadyFramed:isLocked:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))))
(check-sat)
(pop)

; obligation: shouldArchiveSession_ensures_1 (postcondition `implies(thresholdDays == 0, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (not (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64))))) (not (=> (= |thresholdDays| (_ bv0 64)) (not false)))) (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64)))) (not (=> (= |thresholdDays| (_ bv0 64)) (not (bvsge |ageDays| |thresholdDays|)))))))
(check-sat)
(pop)

; obligation: shouldArchiveSession_ensures_2 (postcondition `implies(isAlreadyFramed == 1, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (not (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64))))) (not (=> (= |isAlreadyFramed| (_ bv1 64)) (not false)))) (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64)))) (not (=> (= |isAlreadyFramed| (_ bv1 64)) (not (bvsge |ageDays| |thresholdDays|)))))))
(check-sat)
(pop)

; obligation: shouldArchiveSession_ensures_3 (postcondition `implies(isLocked == 1, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (not (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64))))) (not (=> (= |isLocked| (_ bv1 64)) (not false)))) (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64)))) (not (=> (= |isLocked| (_ bv1 64)) (not (bvsge |ageDays| |thresholdDays|)))))))
(check-sat)
(pop)

; obligation: shouldArchiveSession_ensures_4 (postcondition `implies(thresholdDays >= 1 && isAlreadyFramed == 0 && isLocked == 0 && ageDays >= thresholdDays, result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (not (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64))))) (not (=> (and (and (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64))) (= |isLocked| (_ bv0 64))) (bvsge |ageDays| |thresholdDays|)) false))) (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64)))) (not (=> (and (and (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64))) (= |isLocked| (_ bv0 64))) (bvsge |ageDays| |thresholdDays|)) (bvsge |ageDays| |thresholdDays|))))))
(check-sat)
(pop)

; obligation: shouldArchiveSession_ensures_5 (postcondition `implies(thresholdDays >= 1 && ageDays < thresholdDays, !result)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (not (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64))))) (not (=> (and (bvsge |thresholdDays| (_ bv1 64)) (bvslt |ageDays| |thresholdDays|)) (not false)))) (and (and (and (bvsge |ageDays| (_ bv0 64)) (bvsge |thresholdDays| (_ bv0 64)) (bvsge |isAlreadyFramed| (_ bv0 64)) (bvsle |isAlreadyFramed| (_ bv1 64)) (bvsge |isLocked| (_ bv0 64)) (bvsle |isLocked| (_ bv1 64))) (and (bvsge |thresholdDays| (_ bv1 64)) (= |isAlreadyFramed| (_ bv0 64)) (= |isLocked| (_ bv0 64)))) (not (=> (and (bvsge |thresholdDays| (_ bv1 64)) (bvslt |ageDays| |thresholdDays|)) (not (bvsge |ageDays| |thresholdDays|)))))))
(check-sat)
(pop)
