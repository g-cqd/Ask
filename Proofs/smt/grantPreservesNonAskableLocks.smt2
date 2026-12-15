; id: grantPreservesNonAskableLocks
; claim: formal contract and trap-freedom proof for SandboxProofs.grantPreservesNonAskableLocks(wasDenied:isAskable:requestedLift:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |wasDenied| (_ BitVec 64))
(declare-const |isAskable| (_ BitVec 64))
(declare-const |requestedLift| (_ BitVec 64))

; obligation: grantPreservesNonAskableLocks_non_vacuity (preconditions of `SandboxProofs.grantPreservesNonAskableLocks(wasDenied:isAskable:requestedLift:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))))
(check-sat)
(pop)

; obligation: grantPreservesNonAskableLocks_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (= |wasDenied| (_ bv0 64))) (not (bvsge (_ bv0 64) (_ bv0 64)))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64)))) (not (bvsge (_ bv0 64) (_ bv0 64)))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (not (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64))))) (not (bvsge (_ bv1 64) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: grantPreservesNonAskableLocks_ensures_2 (postcondition `result <= 1` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (= |wasDenied| (_ bv0 64))) (not (bvsle (_ bv0 64) (_ bv1 64)))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64)))) (not (bvsle (_ bv0 64) (_ bv1 64)))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (not (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64))))) (not (bvsle (_ bv1 64) (_ bv1 64))))))
(check-sat)
(pop)

; obligation: grantPreservesNonAskableLocks_ensures_3 (postcondition `implies(wasDenied == 1 && isAskable == 0, result == 1)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (= |wasDenied| (_ bv0 64))) (not (=> (and (= |wasDenied| (_ bv1 64)) (= |isAskable| (_ bv0 64))) (= (_ bv0 64) (_ bv1 64))))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64)))) (not (=> (and (= |wasDenied| (_ bv1 64)) (= |isAskable| (_ bv0 64))) (= (_ bv0 64) (_ bv1 64))))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (not (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64))))) (not (=> (and (= |wasDenied| (_ bv1 64)) (= |isAskable| (_ bv0 64))) (= (_ bv1 64) (_ bv1 64)))))))
(check-sat)
(pop)

; obligation: grantPreservesNonAskableLocks_ensures_4 (postcondition `implies(wasDenied == 1 && requestedLift == 0, result == 1)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (= |wasDenied| (_ bv0 64))) (not (=> (and (= |wasDenied| (_ bv1 64)) (= |requestedLift| (_ bv0 64))) (= (_ bv0 64) (_ bv1 64))))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64)))) (not (=> (and (= |wasDenied| (_ bv1 64)) (= |requestedLift| (_ bv0 64))) (= (_ bv0 64) (_ bv1 64))))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (not (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64))))) (not (=> (and (= |wasDenied| (_ bv1 64)) (= |requestedLift| (_ bv0 64))) (= (_ bv1 64) (_ bv1 64)))))))
(check-sat)
(pop)

; obligation: grantPreservesNonAskableLocks_ensures_5 (postcondition `implies(wasDenied == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (= |wasDenied| (_ bv0 64))) (not (=> (= |wasDenied| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64)))) (not (=> (= |wasDenied| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (and (bvsge |wasDenied| (_ bv0 64)) (bvsle |wasDenied| (_ bv1 64)) (bvsge |isAskable| (_ bv0 64)) (bvsle |isAskable| (_ bv1 64)) (bvsge |requestedLift| (_ bv0 64)) (bvsle |requestedLift| (_ bv1 64))) (not (= |wasDenied| (_ bv0 64)))) (not (and (= |isAskable| (_ bv1 64)) (= |requestedLift| (_ bv1 64))))) (not (=> (= |wasDenied| (_ bv0 64)) (= (_ bv1 64) (_ bv0 64)))))))
(check-sat)
(pop)
