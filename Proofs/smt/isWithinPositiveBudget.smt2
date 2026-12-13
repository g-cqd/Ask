; id: isWithinPositiveBudget
; claim: formal contract and trap-freedom proof for CodemodeLimits.isWithinPositiveBudget(_:maximum:)
; expect: sat unsat
(set-logic QF_BV)
(declare-const |value| (_ BitVec 64))
(declare-const |maximum| (_ BitVec 64))

; obligation: isWithinPositiveBudget_non_vacuity (preconditions of `CodemodeLimits.isWithinPositiveBudget(_:maximum:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv3600000 64))))
(check-sat)
(pop)

; obligation: isWithinPositiveBudget_ensures_1 (postcondition `result == (value >= 1 && value <= maximum)` holds on all exit paths)
(push)
(assert (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv3600000 64))) (not (= (and (bvsge |value| (_ bv1 64)) (bvsle |value| |maximum|)) (and (bvsge |value| (_ bv1 64)) (bvsle |value| |maximum|))))))
(check-sat)
(pop)
