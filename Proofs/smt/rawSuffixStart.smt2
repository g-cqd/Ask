; id: rawSuffixStart
; claim: formal contract and trap-freedom proof for OutputCap.rawSuffixStart(totalBytes:maximumBytes:)
; expect: sat unsat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |totalBytes| (_ BitVec 64))
(declare-const |maximumBytes| (_ BitVec 64))

; obligation: rawSuffixStart_non_vacuity (preconditions of `OutputCap.rawSuffixStart(totalBytes:maximumBytes:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)))
(check-sat)
(pop)

; obligation: rawSuffixStart_trap-freedom_1 (checked `/` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)) (not (and (not (= (_ bv2 64) (_ bv0 64))) (not (and (= |maximumBytes| #x8000000000000000) (= (_ bv2 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: rawSuffixStart_trap-freedom_2 (checked `-` does not overflow)
(push)
(assert (and (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)) (not (= (bvsub ((_ sign_extend 1) |totalBytes|) ((_ sign_extend 1) (bvsdiv |maximumBytes| (_ bv2 64)))) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |totalBytes|) ((_ sign_extend 1) (bvsdiv |maximumBytes| (_ bv2 64))))))))))
(check-sat)
(pop)

; obligation: rawSuffixStart_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)) (not (bvsge (ite (bvsgt (bvsub |totalBytes| (bvsdiv |maximumBytes| (_ bv2 64))) (ite (bvslt (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|) (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|)) (bvsub |totalBytes| (bvsdiv |maximumBytes| (_ bv2 64))) (ite (bvslt (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|) (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: rawSuffixStart_ensures_2 (postcondition `result <= totalBytes` holds on all exit paths)
(push)
(assert (and (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)) (not (bvsle (ite (bvsgt (bvsub |totalBytes| (bvsdiv |maximumBytes| (_ bv2 64))) (ite (bvslt (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|) (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|)) (bvsub |totalBytes| (bvsdiv |maximumBytes| (_ bv2 64))) (ite (bvslt (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|) (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|)) |totalBytes|))))
(check-sat)
(pop)

; obligation: rawSuffixStart_ensures_3 (postcondition `result >= maximumBytes / 2` holds on all exit paths)
(push)
(assert (and (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)) (not (bvsge (ite (bvsgt (bvsub |totalBytes| (bvsdiv |maximumBytes| (_ bv2 64))) (ite (bvslt (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|) (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|)) (bvsub |totalBytes| (bvsdiv |maximumBytes| (_ bv2 64))) (ite (bvslt (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|) (bvsdiv |maximumBytes| (_ bv2 64)) |totalBytes|)) (bvsdiv |maximumBytes| (_ bv2 64))))))
(check-sat)
(pop)

; obligation: rawSuffixStart_trap-freedom_3 (checked `/` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (and (bvsge |maximumBytes| (_ bv2 64)) (bvsgt |totalBytes| |maximumBytes|)) (not (and (not (= (_ bv2 64) (_ bv0 64))) (not (and (= |maximumBytes| #x8000000000000000) (= (_ bv2 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)
