; id: clampedFirstLine
; claim: formal contract and trap-freedom proof for ReadTool.clampedFirstLine(_:)
; expect: sat unsat
(set-logic QF_BV)
(declare-const |offset| (_ BitVec 64))

; obligation: clampedFirstLine_non_vacuity (preconditions of `ReadTool.clampedFirstLine(_:)` are satisfiable (non-vacuous))
(push)
(assert true)
(check-sat)
(pop)

; obligation: clampedFirstLine_ensures_1 (postcondition `result >= 1` holds on all exit paths)
(push)
(assert (and true (not (bvsge (ite (bvslt |offset| (_ bv1 64)) (_ bv1 64) |offset|) (_ bv1 64)))))
(check-sat)
(pop)
