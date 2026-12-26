; id: viewHoldIncludesItem
; claim: formal contract and trap-freedom proof for ScreenController.viewHoldIncludesItem(itemIndex:anchorBlock:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |itemIndex| (_ BitVec 64))
(declare-const |anchorBlock| (_ BitVec 64))

; obligation: viewHoldIncludesItem_non_vacuity (preconditions of `ScreenController.viewHoldIncludesItem(itemIndex:anchorBlock:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |itemIndex| (_ bv0 64)) (bvsge |anchorBlock| (_ bv0 64))))
(check-sat)
(pop)

; obligation: viewHoldIncludesItem_ensures_1 (postcondition `implies(itemIndex >= anchorBlock, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |itemIndex| (_ bv0 64)) (bvsge |anchorBlock| (_ bv0 64))) (not (=> (bvsge |itemIndex| |anchorBlock|) (bvsge |itemIndex| |anchorBlock|)))))
(check-sat)
(pop)

; obligation: viewHoldIncludesItem_ensures_2 (postcondition `implies(itemIndex < anchorBlock, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |itemIndex| (_ bv0 64)) (bvsge |anchorBlock| (_ bv0 64))) (not (=> (bvslt |itemIndex| |anchorBlock|) (not (bvsge |itemIndex| |anchorBlock|))))))
(check-sat)
(pop)
