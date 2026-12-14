; id: headGateAcceptsResolution
; claim: formal contract and trap-freedom proof for AemiHTTPTransport.HeadGate.headGateAcceptsResolution(stateTag:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |stateTag| (_ BitVec 64))

; obligation: headGateAcceptsResolution_non_vacuity (preconditions of `AemiHTTPTransport.HeadGate.headGateAcceptsResolution(stateTag:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |stateTag| (_ bv0 64)) (bvsle |stateTag| (_ bv3 64))))
(check-sat)
(pop)

; obligation: headGateAcceptsResolution_ensures_1 (postcondition `implies(stateTag <= 1, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |stateTag| (_ bv0 64)) (bvsle |stateTag| (_ bv3 64))) (not (=> (bvsle |stateTag| (_ bv1 64)) (bvsle |stateTag| (_ bv1 64))))))
(check-sat)
(pop)

; obligation: headGateAcceptsResolution_ensures_2 (postcondition `implies(stateTag >= 2, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |stateTag| (_ bv0 64)) (bvsle |stateTag| (_ bv3 64))) (not (=> (bvsge |stateTag| (_ bv2 64)) (not (bvsle |stateTag| (_ bv1 64)))))))
(check-sat)
(pop)
