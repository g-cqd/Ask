; id: droppedByteCount
; claim: formal contract and trap-freedom proof for OutputBuffer.droppedByteCount(omitted:keptCount:shown:)
; expect: sat unsat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |omitted| (_ BitVec 64))
(declare-const |keptCount| (_ BitVec 64))
(declare-const |shown| (_ BitVec 64))

; obligation: droppedByteCount_non_vacuity (preconditions of `OutputBuffer.droppedByteCount(omitted:keptCount:shown:)` are satisfiable (non-vacuous))
(push)
(assert (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))))
(check-sat)
(pop)

; obligation: droppedByteCount_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))) (not (= (bvsub ((_ sign_extend 1) |keptCount|) ((_ sign_extend 1) |shown|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |keptCount|) ((_ sign_extend 1) |shown|))))))))
(check-sat)
(pop)

; obligation: droppedByteCount_trap-freedom_2 (checked `+` does not overflow)
(push)
(assert (and (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))) (not (= (bvadd ((_ sign_extend 1) |omitted|) ((_ sign_extend 1) (bvsub |keptCount| |shown|))) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |omitted|) ((_ sign_extend 1) (bvsub |keptCount| |shown|)))))))))
(check-sat)
(pop)

; obligation: droppedByteCount_ensures_1 (postcondition `result >= omitted` holds on all exit paths)
(push)
(assert (and (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))) (not (bvsge (bvadd |omitted| (bvsub |keptCount| |shown|)) |omitted|))))
(check-sat)
(pop)

; obligation: droppedByteCount_ensures_2 (postcondition `result + shown == omitted + keptCount` holds on all exit paths)
(push)
(assert (and (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))) (not (= (bvadd (bvadd |omitted| (bvsub |keptCount| |shown|)) |shown|) (bvadd |omitted| |keptCount|)))))
(check-sat)
(pop)

; obligation: droppedByteCount_trap-freedom_3 (checked `+` does not overflow)
(push)
(assert (and (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))) (not (= (bvadd ((_ sign_extend 1) (bvadd |omitted| (bvsub |keptCount| |shown|))) ((_ sign_extend 1) |shown|)) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) (bvadd |omitted| (bvsub |keptCount| |shown|))) ((_ sign_extend 1) |shown|))))))))
(check-sat)
(pop)

; obligation: droppedByteCount_trap-freedom_4 (checked `+` does not overflow)
(push)
(assert (and (and (and (bvsge |omitted| (_ bv0 64)) (bvsle |omitted| (_ bv1000000000 64))) (and (bvsge |keptCount| (_ bv0 64)) (bvsle |keptCount| (_ bv1000000000 64))) (and (bvsge |shown| (_ bv0 64)) (bvsle |shown| |keptCount|))) (not (= (bvadd ((_ sign_extend 1) |omitted|) ((_ sign_extend 1) |keptCount|)) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |omitted|) ((_ sign_extend 1) |keptCount|))))))))
(check-sat)
(pop)
