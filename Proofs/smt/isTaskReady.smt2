; id: isTaskReady
; claim: formal contract and trap-freedom proof for TaskQuery.isTaskReady(isDone:hasOpenBlocker:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |isDone| (_ BitVec 64))
(declare-const |hasOpenBlocker| (_ BitVec 64))

; obligation: isTaskReady_non_vacuity (preconditions of `TaskQuery.isTaskReady(isDone:hasOpenBlocker:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |isDone| (_ bv0 64)) (bvsle |isDone| (_ bv1 64)) (bvsge |hasOpenBlocker| (_ bv0 64)) (bvsle |hasOpenBlocker| (_ bv1 64))))
(check-sat)
(pop)

; obligation: isTaskReady_ensures_1 (postcondition `implies(isDone == 1 || hasOpenBlocker == 1, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |isDone| (_ bv0 64)) (bvsle |isDone| (_ bv1 64)) (bvsge |hasOpenBlocker| (_ bv0 64)) (bvsle |hasOpenBlocker| (_ bv1 64))) (not (=> (or (= |isDone| (_ bv1 64)) (= |hasOpenBlocker| (_ bv1 64))) (not (and (= |isDone| (_ bv0 64)) (= |hasOpenBlocker| (_ bv0 64))))))))
(check-sat)
(pop)

; obligation: isTaskReady_ensures_2 (postcondition `implies(isDone == 0 && hasOpenBlocker == 0, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |isDone| (_ bv0 64)) (bvsle |isDone| (_ bv1 64)) (bvsge |hasOpenBlocker| (_ bv0 64)) (bvsle |hasOpenBlocker| (_ bv1 64))) (not (=> (and (= |isDone| (_ bv0 64)) (= |hasOpenBlocker| (_ bv0 64))) (and (= |isDone| (_ bv0 64)) (= |hasOpenBlocker| (_ bv0 64)))))))
(check-sat)
(pop)
