; id: authorizesDecision
; claim: formal contract and trap-freedom proof for AskExtensionPolicy.authorizesDecision(isBaseline:declaredInManifest:grantedByUser:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |isBaseline| (_ BitVec 64))
(declare-const |declaredInManifest| (_ BitVec 64))
(declare-const |grantedByUser| (_ BitVec 64))

; obligation: authorizesDecision_non_vacuity (preconditions of `AskExtensionPolicy.authorizesDecision(isBaseline:declaredInManifest:grantedByUser:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))))
(check-sat)
(pop)

; obligation: authorizesDecision_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (= |isBaseline| (_ bv1 64))) (not (bvsge (_ bv1 64) (_ bv0 64)))) (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (not (= |isBaseline| (_ bv1 64)))) (not (bvsge (ite (and (= |declaredInManifest| (_ bv1 64)) (= |grantedByUser| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: authorizesDecision_ensures_2 (postcondition `result <= 1` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (= |isBaseline| (_ bv1 64))) (not (bvsle (_ bv1 64) (_ bv1 64)))) (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (not (= |isBaseline| (_ bv1 64)))) (not (bvsle (ite (and (= |declaredInManifest| (_ bv1 64)) (= |grantedByUser| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv1 64))))))
(check-sat)
(pop)

; obligation: authorizesDecision_ensures_3 (postcondition `implies(isBaseline == 1, result == 1)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (= |isBaseline| (_ bv1 64))) (not (=> (= |isBaseline| (_ bv1 64)) (= (_ bv1 64) (_ bv1 64))))) (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (not (= |isBaseline| (_ bv1 64)))) (not (=> (= |isBaseline| (_ bv1 64)) (= (ite (and (= |declaredInManifest| (_ bv1 64)) (= |grantedByUser| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv1 64)))))))
(check-sat)
(pop)

; obligation: authorizesDecision_ensures_4 (postcondition `implies(isBaseline == 0 && declaredInManifest == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (= |isBaseline| (_ bv1 64))) (not (=> (and (= |isBaseline| (_ bv0 64)) (= |declaredInManifest| (_ bv0 64))) (= (_ bv1 64) (_ bv0 64))))) (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (not (= |isBaseline| (_ bv1 64)))) (not (=> (and (= |isBaseline| (_ bv0 64)) (= |declaredInManifest| (_ bv0 64))) (= (ite (and (= |declaredInManifest| (_ bv1 64)) (= |grantedByUser| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: authorizesDecision_ensures_5 (postcondition `implies(isBaseline == 0 && grantedByUser == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (= |isBaseline| (_ bv1 64))) (not (=> (and (= |isBaseline| (_ bv0 64)) (= |grantedByUser| (_ bv0 64))) (= (_ bv1 64) (_ bv0 64))))) (and (and (and (bvsge |isBaseline| (_ bv0 64)) (bvsle |isBaseline| (_ bv1 64)) (bvsge |declaredInManifest| (_ bv0 64)) (bvsle |declaredInManifest| (_ bv1 64)) (bvsge |grantedByUser| (_ bv0 64)) (bvsle |grantedByUser| (_ bv1 64))) (not (= |isBaseline| (_ bv1 64)))) (not (=> (and (= |isBaseline| (_ bv0 64)) (= |grantedByUser| (_ bv0 64))) (= (ite (and (= |declaredInManifest| (_ bv1 64)) (= |grantedByUser| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64)))))))
(check-sat)
(pop)
