; id: clampedTimeoutMs
; claim: formal contract and trap-freedom proof for AskExtensionPolicy.clampedTimeoutMs(requestedMs:maxMs:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |requestedMs| (_ BitVec 64))
(declare-const |maxMs| (_ BitVec 64))

; obligation: clampedTimeoutMs_non_vacuity (preconditions of `AskExtensionPolicy.clampedTimeoutMs(requestedMs:maxMs:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))))
(check-sat)
(pop)

; obligation: clampedTimeoutMs_ensures_1 (postcondition `result >= 100` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (bvslt |requestedMs| (_ bv100 64))) (not (bvsge (_ bv100 64) (_ bv100 64)))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (bvsgt |requestedMs| |maxMs|)) (not (bvsge |maxMs| (_ bv100 64)))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (not (bvsgt |requestedMs| |maxMs|))) (not (bvsge |requestedMs| (_ bv100 64))))))
(check-sat)
(pop)

; obligation: clampedTimeoutMs_ensures_2 (postcondition `result <= maxMs` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (bvslt |requestedMs| (_ bv100 64))) (not (bvsle (_ bv100 64) |maxMs|))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (bvsgt |requestedMs| |maxMs|)) (not (bvsle |maxMs| |maxMs|))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (not (bvsgt |requestedMs| |maxMs|))) (not (bvsle |requestedMs| |maxMs|)))))
(check-sat)
(pop)

; obligation: clampedTimeoutMs_ensures_3 (postcondition `implies(requestedMs < 100, result == 100)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (bvslt |requestedMs| (_ bv100 64))) (not (=> (bvslt |requestedMs| (_ bv100 64)) (= (_ bv100 64) (_ bv100 64))))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (bvsgt |requestedMs| |maxMs|)) (not (=> (bvslt |requestedMs| (_ bv100 64)) (= |maxMs| (_ bv100 64))))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (not (bvsgt |requestedMs| |maxMs|))) (not (=> (bvslt |requestedMs| (_ bv100 64)) (= |requestedMs| (_ bv100 64)))))))
(check-sat)
(pop)

; obligation: clampedTimeoutMs_ensures_4 (postcondition `implies(requestedMs > maxMs, result == maxMs)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (bvslt |requestedMs| (_ bv100 64))) (not (=> (bvsgt |requestedMs| |maxMs|) (= (_ bv100 64) |maxMs|)))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (bvsgt |requestedMs| |maxMs|)) (not (=> (bvsgt |requestedMs| |maxMs|) (= |maxMs| |maxMs|)))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (not (bvsgt |requestedMs| |maxMs|))) (not (=> (bvsgt |requestedMs| |maxMs|) (= |requestedMs| |maxMs|))))))
(check-sat)
(pop)

; obligation: clampedTimeoutMs_ensures_5 (postcondition `implies(requestedMs >= 100 && requestedMs <= maxMs, result == requestedMs)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (bvslt |requestedMs| (_ bv100 64))) (not (=> (and (bvsge |requestedMs| (_ bv100 64)) (bvsle |requestedMs| |maxMs|)) (= (_ bv100 64) |requestedMs|)))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (bvsgt |requestedMs| |maxMs|)) (not (=> (and (bvsge |requestedMs| (_ bv100 64)) (bvsle |requestedMs| |maxMs|)) (= |maxMs| |requestedMs|)))) (and (and (and (and (bvsge |requestedMs| (bvneg (_ bv1000000 64))) (bvsle |requestedMs| (_ bv1000000 64)) (bvsge |maxMs| (_ bv100 64)) (bvsle |maxMs| (_ bv60000 64))) (not (bvslt |requestedMs| (_ bv100 64)))) (not (bvsgt |requestedMs| |maxMs|))) (not (=> (and (bvsge |requestedMs| (_ bv100 64)) (bvsle |requestedMs| |maxMs|)) (= |requestedMs| |requestedMs|))))))
(check-sat)
(pop)
