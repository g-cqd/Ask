; id: shouldRecyclePoolGeneration
; claim: formal contract and trap-freedom proof for AemiHTTPTransport.ClientPool.shouldRecyclePoolGeneration(requestGeneration:currentGeneration:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |requestGeneration| (_ BitVec 64))
(declare-const |currentGeneration| (_ BitVec 64))

; obligation: shouldRecyclePoolGeneration_non_vacuity (preconditions of `AemiHTTPTransport.ClientPool.shouldRecyclePoolGeneration(requestGeneration:currentGeneration:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |requestGeneration| (_ bv1 64)) (bvsge |currentGeneration| (_ bv1 64)) (bvsle |requestGeneration| |currentGeneration|)))
(check-sat)
(pop)

; obligation: shouldRecyclePoolGeneration_ensures_1 (postcondition `implies(requestGeneration == currentGeneration, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |requestGeneration| (_ bv1 64)) (bvsge |currentGeneration| (_ bv1 64)) (bvsle |requestGeneration| |currentGeneration|)) (not (=> (= |requestGeneration| |currentGeneration|) (= |requestGeneration| |currentGeneration|)))))
(check-sat)
(pop)

; obligation: shouldRecyclePoolGeneration_ensures_2 (postcondition `implies(requestGeneration < currentGeneration, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |requestGeneration| (_ bv1 64)) (bvsge |currentGeneration| (_ bv1 64)) (bvsle |requestGeneration| |currentGeneration|)) (not (=> (bvslt |requestGeneration| |currentGeneration|) (not (= |requestGeneration| |currentGeneration|))))))
(check-sat)
(pop)
