; id: statusOwnerThread
; claim: formal contract and trap-freedom proof for LaneRouting.statusOwnerThread(laneKind:threadID:parentThreadID:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |laneKind| (_ BitVec 64))
(declare-const |threadID| (_ BitVec 64))
(declare-const |parentThreadID| (_ BitVec 64))

; obligation: statusOwnerThread_non_vacuity (preconditions of `LaneRouting.statusOwnerThread(laneKind:threadID:parentThreadID:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))))
(check-sat)
(pop)

; obligation: statusOwnerThread_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (= |laneKind| (_ bv2 64))) (not (bvsge |threadID| (_ bv0 64)))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (= |laneKind| (_ bv1 64))) (not (bvsge |parentThreadID| (_ bv0 64)))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (not (= |laneKind| (_ bv1 64)))) (not (bvsge (_ bv0 64) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: statusOwnerThread_ensures_2 (postcondition `implies(laneKind == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (= |laneKind| (_ bv2 64))) (not (=> (= |laneKind| (_ bv0 64)) (= |threadID| (_ bv0 64))))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (= |laneKind| (_ bv1 64))) (not (=> (= |laneKind| (_ bv0 64)) (= |parentThreadID| (_ bv0 64))))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (not (= |laneKind| (_ bv1 64)))) (not (=> (= |laneKind| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: statusOwnerThread_ensures_3 (postcondition `implies(laneKind == 2, result == threadID)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (= |laneKind| (_ bv2 64))) (not (=> (= |laneKind| (_ bv2 64)) (= |threadID| |threadID|)))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (= |laneKind| (_ bv1 64))) (not (=> (= |laneKind| (_ bv2 64)) (= |parentThreadID| |threadID|)))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (not (= |laneKind| (_ bv1 64)))) (not (=> (= |laneKind| (_ bv2 64)) (= (_ bv0 64) |threadID|))))))
(check-sat)
(pop)

; obligation: statusOwnerThread_ensures_4 (postcondition `implies(laneKind == 1 && parentThreadID > 0, result == parentThreadID)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (= |laneKind| (_ bv2 64))) (not (=> (and (= |laneKind| (_ bv1 64)) (bvsgt |parentThreadID| (_ bv0 64))) (= |threadID| |parentThreadID|)))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (= |laneKind| (_ bv1 64))) (not (=> (and (= |laneKind| (_ bv1 64)) (bvsgt |parentThreadID| (_ bv0 64))) (= |parentThreadID| |parentThreadID|)))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (not (= |laneKind| (_ bv1 64)))) (not (=> (and (= |laneKind| (_ bv1 64)) (bvsgt |parentThreadID| (_ bv0 64))) (= (_ bv0 64) |parentThreadID|))))))
(check-sat)
(pop)

; obligation: statusOwnerThread_ensures_5 (postcondition `implies(laneKind == 1 && parentThreadID == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (= |laneKind| (_ bv2 64))) (not (=> (and (= |laneKind| (_ bv1 64)) (= |parentThreadID| (_ bv0 64))) (= |threadID| (_ bv0 64))))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (= |laneKind| (_ bv1 64))) (not (=> (and (= |laneKind| (_ bv1 64)) (= |parentThreadID| (_ bv0 64))) (= |parentThreadID| (_ bv0 64))))) (and (and (and (and (bvsge |laneKind| (_ bv0 64)) (bvsle |laneKind| (_ bv2 64)) (bvsge |threadID| (_ bv0 64)) (bvsge |parentThreadID| (_ bv0 64)) (=> (= |laneKind| (_ bv2 64)) (bvsgt |threadID| (_ bv0 64)))) (not (= |laneKind| (_ bv2 64)))) (not (= |laneKind| (_ bv1 64)))) (not (=> (and (= |laneKind| (_ bv1 64)) (= |parentThreadID| (_ bv0 64))) (= (_ bv0 64) (_ bv0 64)))))))
(check-sat)
(pop)
