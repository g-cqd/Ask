; id: targetLane
; claim: formal contract and trap-freedom proof for LaneRouting.targetLane(currentLane:commandScope:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |currentLane| (_ BitVec 64))
(declare-const |commandScope| (_ BitVec 64))

; obligation: targetLane_non_vacuity (preconditions of `LaneRouting.targetLane(currentLane:commandScope:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))))
(check-sat)
(pop)

; obligation: targetLane_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64)))) (not (bvsge (_ bv0 64) (_ bv0 64)))) (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (not (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64))))) (not (bvsge |currentLane| (_ bv0 64))))))
(check-sat)
(pop)

; obligation: targetLane_ensures_2 (postcondition `implies(currentLane == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64)))) (not (=> (= |currentLane| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (not (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64))))) (not (=> (= |currentLane| (_ bv0 64)) (= |currentLane| (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: targetLane_ensures_3 (postcondition `implies(currentLane > 0 && commandScope == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64)))) (not (=> (and (bvsgt |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64))) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (not (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64))))) (not (=> (and (bvsgt |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64))) (= |currentLane| (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: targetLane_ensures_4 (postcondition `implies(currentLane > 0 && commandScope != 0, result == currentLane)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64)))) (not (=> (and (bvsgt |currentLane| (_ bv0 64)) (not (= |commandScope| (_ bv0 64)))) (= (_ bv0 64) |currentLane|)))) (and (and (and (bvsge |currentLane| (_ bv0 64)) (bvsge |commandScope| (_ bv0 64)) (bvsle |commandScope| (_ bv2 64))) (not (or (= |currentLane| (_ bv0 64)) (= |commandScope| (_ bv0 64))))) (not (=> (and (bvsgt |currentLane| (_ bv0 64)) (not (= |commandScope| (_ bv0 64)))) (= |currentLane| |currentLane|))))))
(check-sat)
(pop)
