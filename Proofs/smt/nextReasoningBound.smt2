; id: nextReasoningBound
; claim: formal contract and trap-freedom proof for ContextClearing.nextReasoningBound(previousReasoning:responseIndex:cut:contextCount:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |previousReasoning| (_ BitVec 64))
(declare-const |responseIndex| (_ BitVec 64))
(declare-const |cut| (_ BitVec 64))
(declare-const |contextCount| (_ BitVec 64))

; obligation: nextReasoningBound_non_vacuity (preconditions of `ContextClearing.nextReasoningBound(previousReasoning:responseIndex:cut:contextCount:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |contextCount| (_ bv1 64)) (bvsle |contextCount| (_ bv1000000000 64)) (bvsge |responseIndex| (_ bv0 64)) (bvslt |responseIndex| |contextCount|) (bvsgt |cut| (_ bv0 64)) (bvsle |cut| (bvadd |responseIndex| (_ bv1 64))) (bvsge |previousReasoning| (_ bv0 64)) (bvsle |previousReasoning| |contextCount|)))
(check-sat)
(pop)

; obligation: nextReasoningBound_trap-freedom_1 (checked `+` does not overflow)
(push)
(assert (and (and (bvsge |contextCount| (_ bv1 64)) (bvsle |contextCount| (_ bv1000000000 64)) (bvsge |responseIndex| (_ bv0 64)) (bvslt |responseIndex| |contextCount|) (bvsgt |cut| (_ bv0 64)) (bvsle |cut| (bvadd |responseIndex| (_ bv1 64))) (bvsge |previousReasoning| (_ bv0 64)) (bvsle |previousReasoning| |contextCount|)) (not (= (bvadd ((_ sign_extend 1) |responseIndex|) ((_ sign_extend 1) (_ bv1 64))) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |responseIndex|) ((_ sign_extend 1) (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: nextReasoningBound_ensures_1 (postcondition `result >= cut` holds on all exit paths)
(push)
(assert (and (and (bvsge |contextCount| (_ bv1 64)) (bvsle |contextCount| (_ bv1000000000 64)) (bvsge |responseIndex| (_ bv0 64)) (bvslt |responseIndex| |contextCount|) (bvsgt |cut| (_ bv0 64)) (bvsle |cut| (bvadd |responseIndex| (_ bv1 64))) (bvsge |previousReasoning| (_ bv0 64)) (bvsle |previousReasoning| |contextCount|)) (not (bvsge (ite (bvsgt (ite (bvslt (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |cut|) |cut| (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64)))) |contextCount|) |contextCount| (ite (bvslt (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |cut|) |cut| (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))))) |cut|))))
(check-sat)
(pop)

; obligation: nextReasoningBound_ensures_2 (postcondition `result >= previousReasoning` holds on all exit paths)
(push)
(assert (and (and (bvsge |contextCount| (_ bv1 64)) (bvsle |contextCount| (_ bv1000000000 64)) (bvsge |responseIndex| (_ bv0 64)) (bvslt |responseIndex| |contextCount|) (bvsgt |cut| (_ bv0 64)) (bvsle |cut| (bvadd |responseIndex| (_ bv1 64))) (bvsge |previousReasoning| (_ bv0 64)) (bvsle |previousReasoning| |contextCount|)) (not (bvsge (ite (bvsgt (ite (bvslt (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |cut|) |cut| (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64)))) |contextCount|) |contextCount| (ite (bvslt (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |cut|) |cut| (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))))) |previousReasoning|))))
(check-sat)
(pop)

; obligation: nextReasoningBound_ensures_3 (postcondition `result <= contextCount` holds on all exit paths)
(push)
(assert (and (and (bvsge |contextCount| (_ bv1 64)) (bvsle |contextCount| (_ bv1000000000 64)) (bvsge |responseIndex| (_ bv0 64)) (bvslt |responseIndex| |contextCount|) (bvsgt |cut| (_ bv0 64)) (bvsle |cut| (bvadd |responseIndex| (_ bv1 64))) (bvsge |previousReasoning| (_ bv0 64)) (bvsle |previousReasoning| |contextCount|)) (not (bvsle (ite (bvsgt (ite (bvslt (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |cut|) |cut| (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64)))) |contextCount|) |contextCount| (ite (bvslt (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |cut|) |cut| (ite (bvsge |previousReasoning| (bvadd |responseIndex| (_ bv1 64))) |previousReasoning| (bvadd |responseIndex| (_ bv1 64))))) |contextCount|))))
(check-sat)
(pop)
