; id: isPeerBoundaryCleared
; claim: formal contract and trap-freedom proof for PeerSecurityGate.isPeerBoundaryCleared(sameBoundary:peerAccepted:acceptAllAskPeers:peerVerifiedAsk:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |sameBoundary| (_ BitVec 64))
(declare-const |peerAccepted| (_ BitVec 64))
(declare-const |acceptAllAskPeers| (_ BitVec 64))
(declare-const |peerVerifiedAsk| (_ BitVec 64))

; obligation: isPeerBoundaryCleared_non_vacuity (preconditions of `PeerSecurityGate.isPeerBoundaryCleared(sameBoundary:peerAccepted:acceptAllAskPeers:peerVerifiedAsk:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))))
(check-sat)
(pop)

; obligation: isPeerBoundaryCleared_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (not (= |peerVerifiedAsk| (_ bv1 64)))) (not (bvsge (_ bv0 64) (_ bv0 64)))) (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (= |peerVerifiedAsk| (_ bv1 64))) (not (bvsge (ite (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: isPeerBoundaryCleared_ensures_2 (postcondition `result <= 1` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (not (= |peerVerifiedAsk| (_ bv1 64)))) (not (bvsle (_ bv0 64) (_ bv1 64)))) (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (= |peerVerifiedAsk| (_ bv1 64))) (not (bvsle (ite (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv1 64))))))
(check-sat)
(pop)

; obligation: isPeerBoundaryCleared_ensures_3 (postcondition `implies(peerVerifiedAsk == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (not (= |peerVerifiedAsk| (_ bv1 64)))) (not (=> (= |peerVerifiedAsk| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (= |peerVerifiedAsk| (_ bv1 64))) (not (=> (= |peerVerifiedAsk| (_ bv0 64)) (= (ite (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: isPeerBoundaryCleared_ensures_4 (postcondition `implies(peerVerifiedAsk == 1 && (sameBoundary == 1 || peerAccepted == 1 || acceptAllAskPeers == 1), result == 1)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (not (= |peerVerifiedAsk| (_ bv1 64)))) (not (=> (and (= |peerVerifiedAsk| (_ bv1 64)) (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64)))) (= (_ bv0 64) (_ bv1 64))))) (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (= |peerVerifiedAsk| (_ bv1 64))) (not (=> (and (= |peerVerifiedAsk| (_ bv1 64)) (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64)))) (= (ite (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv1 64)))))))
(check-sat)
(pop)

; obligation: isPeerBoundaryCleared_ensures_5 (postcondition `implies(peerVerifiedAsk == 1 && sameBoundary == 0 && peerAccepted == 0 && acceptAllAskPeers == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (not (= |peerVerifiedAsk| (_ bv1 64)))) (not (=> (and (and (and (= |peerVerifiedAsk| (_ bv1 64)) (= |sameBoundary| (_ bv0 64))) (= |peerAccepted| (_ bv0 64))) (= |acceptAllAskPeers| (_ bv0 64))) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |sameBoundary| (_ bv0 64)) (bvsle |sameBoundary| (_ bv1 64)) (bvsge |peerAccepted| (_ bv0 64)) (bvsle |peerAccepted| (_ bv1 64)) (bvsge |acceptAllAskPeers| (_ bv0 64)) (bvsle |acceptAllAskPeers| (_ bv1 64)) (bvsge |peerVerifiedAsk| (_ bv0 64)) (bvsle |peerVerifiedAsk| (_ bv1 64))) (= |peerVerifiedAsk| (_ bv1 64))) (not (=> (and (and (and (= |peerVerifiedAsk| (_ bv1 64)) (= |sameBoundary| (_ bv0 64))) (= |peerAccepted| (_ bv0 64))) (= |acceptAllAskPeers| (_ bv0 64))) (= (ite (or (or (= |sameBoundary| (_ bv1 64)) (= |peerAccepted| (_ bv1 64))) (= |acceptAllAskPeers| (_ bv1 64))) (_ bv1 64) (_ bv0 64)) (_ bv0 64)))))))
(check-sat)
(pop)
