; id: deadlineMilliseconds
; claim: formal contract and trap-freedom proof for CodemodeLimits.deadlineMilliseconds(maxSeconds:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |maxSeconds| (_ BitVec 64))

; obligation: deadlineMilliseconds_non_vacuity (preconditions of `CodemodeLimits.deadlineMilliseconds(maxSeconds:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |maxSeconds| (_ bv1 64)) (bvsle |maxSeconds| (_ bv3600 64))))
(check-sat)
(pop)

; obligation: deadlineMilliseconds_trap-freedom_1 (checked `*` does not overflow)
(push)
(assert (and (and (bvsge |maxSeconds| (_ bv1 64)) (bvsle |maxSeconds| (_ bv3600 64))) (not (= (bvmul ((_ sign_extend 64) |maxSeconds|) ((_ sign_extend 64) (_ bv1000 64))) ((_ sign_extend 64) ((_ extract 63 0) (bvmul ((_ sign_extend 64) |maxSeconds|) ((_ sign_extend 64) (_ bv1000 64)))))))))
(check-sat)
(pop)

; obligation: deadlineMilliseconds_ensures_1 (postcondition `result == maxSeconds * 1000` holds on all exit paths)
(push)
(assert (and (and (bvsge |maxSeconds| (_ bv1 64)) (bvsle |maxSeconds| (_ bv3600 64))) (not (= (bvmul |maxSeconds| (_ bv1000 64)) (bvmul |maxSeconds| (_ bv1000 64))))))
(check-sat)
(pop)

; obligation: deadlineMilliseconds_ensures_2 (postcondition `result >= 1000` holds on all exit paths)
(push)
(assert (and (and (bvsge |maxSeconds| (_ bv1 64)) (bvsle |maxSeconds| (_ bv3600 64))) (not (bvsge (bvmul |maxSeconds| (_ bv1000 64)) (_ bv1000 64)))))
(check-sat)
(pop)

; obligation: deadlineMilliseconds_ensures_3 (postcondition `result <= 3_600_000` holds on all exit paths)
(push)
(assert (and (and (bvsge |maxSeconds| (_ bv1 64)) (bvsle |maxSeconds| (_ bv3600 64))) (not (bvsle (bvmul |maxSeconds| (_ bv1000 64)) (_ bv3600000 64)))))
(check-sat)
(pop)

; obligation: deadlineMilliseconds_trap-freedom_2 (checked `*` does not overflow)
(push)
(assert (and (and (bvsge |maxSeconds| (_ bv1 64)) (bvsle |maxSeconds| (_ bv3600 64))) (not (= (bvmul ((_ sign_extend 64) |maxSeconds|) ((_ sign_extend 64) (_ bv1000 64))) ((_ sign_extend 64) ((_ extract 63 0) (bvmul ((_ sign_extend 64) |maxSeconds|) ((_ sign_extend 64) (_ bv1000 64)))))))))
(check-sat)
(pop)
