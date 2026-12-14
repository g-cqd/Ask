; id: hasRemainingRetryAttempt
; claim: formal contract and trap-freedom proof for RetryPolicy.hasRemainingRetryAttempt(attempt:maximumAttempts:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |attempt| (_ BitVec 64))
(declare-const |maximumAttempts| (_ BitVec 64))

; obligation: hasRemainingRetryAttempt_non_vacuity (preconditions of `RetryPolicy.hasRemainingRetryAttempt(attempt:maximumAttempts:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |attempt| (_ bv1 64)) (bvsge |maximumAttempts| (_ bv1 64))))
(check-sat)
(pop)

; obligation: hasRemainingRetryAttempt_ensures_1 (postcondition `implies(attempt < maximumAttempts, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |attempt| (_ bv1 64)) (bvsge |maximumAttempts| (_ bv1 64))) (not (=> (bvslt |attempt| |maximumAttempts|) (bvslt |attempt| |maximumAttempts|)))))
(check-sat)
(pop)

; obligation: hasRemainingRetryAttempt_ensures_2 (postcondition `implies(attempt >= maximumAttempts, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |attempt| (_ bv1 64)) (bvsge |maximumAttempts| (_ bv1 64))) (not (=> (bvsge |attempt| |maximumAttempts|) (not (bvslt |attempt| |maximumAttempts|))))))
(check-sat)
(pop)
