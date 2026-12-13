; id: uncachedPromptTokens
; claim: formal contract and trap-freedom proof for TokenUsage.uncachedPromptTokens(prompt:cached:)
; expect: sat unsat unsat unsat
(set-logic QF_BV)
(declare-const |prompt| (_ BitVec 64))
(declare-const |cached| (_ BitVec 64))

; obligation: uncachedPromptTokens_non_vacuity (preconditions of `TokenUsage.uncachedPromptTokens(prompt:cached:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |prompt| (_ bv0 64)) (bvsle |prompt| (_ bv1000000000 64)) (bvsge |cached| (_ bv0 64)) (bvsle |cached| (_ bv1000000000 64))))
(check-sat)
(pop)

; obligation: uncachedPromptTokens_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (and (bvsge |prompt| (_ bv0 64)) (bvsle |prompt| (_ bv1000000000 64)) (bvsge |cached| (_ bv0 64)) (bvsle |cached| (_ bv1000000000 64))) (bvsgt |prompt| |cached|)) (not (= (bvsub ((_ sign_extend 1) |prompt|) ((_ sign_extend 1) |cached|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |prompt|) ((_ sign_extend 1) |cached|))))))))
(check-sat)
(pop)

; obligation: uncachedPromptTokens_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |prompt| (_ bv0 64)) (bvsle |prompt| (_ bv1000000000 64)) (bvsge |cached| (_ bv0 64)) (bvsle |cached| (_ bv1000000000 64))) (not (bvsge (ite (bvsgt |prompt| |cached|) (bvsub |prompt| |cached|) (_ bv0 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: uncachedPromptTokens_ensures_2 (postcondition `result <= prompt` holds on all exit paths)
(push)
(assert (and (and (bvsge |prompt| (_ bv0 64)) (bvsle |prompt| (_ bv1000000000 64)) (bvsge |cached| (_ bv0 64)) (bvsle |cached| (_ bv1000000000 64))) (not (bvsle (ite (bvsgt |prompt| |cached|) (bvsub |prompt| |cached|) (_ bv0 64)) |prompt|))))
(check-sat)
(pop)
