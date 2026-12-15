; id: encodedSize
; claim: formal contract and trap-freedom proof for ImageReader.encodedSize(_:)
; expect: sat unsat unsat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |count| (_ BitVec 64))

; obligation: encodedSize_non_vacuity (preconditions of `ImageReader.encodedSize(_:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))))
(check-sat)
(pop)

; obligation: encodedSize_trap-freedom_1 (checked `+` does not overflow)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (= (bvadd ((_ sign_extend 1) |count|) ((_ sign_extend 1) (_ bv2 64))) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |count|) ((_ sign_extend 1) (_ bv2 64)))))))))
(check-sat)
(pop)

; obligation: encodedSize_trap-freedom_2 (checked `/` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (and (not (= (_ bv3 64) (_ bv0 64))) (not (and (= (bvadd |count| (_ bv2 64)) #x8000000000000000) (= (_ bv3 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: encodedSize_trap-freedom_3 (checked `*` does not overflow)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (= (bvmul ((_ sign_extend 64) (bvsdiv (bvadd |count| (_ bv2 64)) (_ bv3 64))) ((_ sign_extend 64) (_ bv4 64))) ((_ sign_extend 64) ((_ extract 63 0) (bvmul ((_ sign_extend 64) (bvsdiv (bvadd |count| (_ bv2 64)) (_ bv3 64))) ((_ sign_extend 64) (_ bv4 64)))))))))
(check-sat)
(pop)

; obligation: encodedSize_ensures_1 (postcondition `result >= count` holds on all exit paths)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (bvsge (bvmul (bvsdiv (bvadd |count| (_ bv2 64)) (_ bv3 64)) (_ bv4 64)) |count|))))
(check-sat)
(pop)

; obligation: encodedSize_ensures_2 (postcondition `result % 4 == 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (= (bvsrem (bvmul (bvsdiv (bvadd |count| (_ bv2 64)) (_ bv3 64)) (_ bv4 64)) (_ bv4 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: encodedSize_ensures_3 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (bvsge (bvmul (bvsdiv (bvadd |count| (_ bv2 64)) (_ bv3 64)) (_ bv4 64)) (_ bv0 64)))))
(check-sat)
(pop)

; obligation: encodedSize_trap-freedom_4 (checked `%` has non-zero divisor and no MIN / -1 overflow)
(push)
(assert (and (and (bvsge |count| (_ bv0 64)) (bvsle |count| (_ bv1000000000 64))) (not (and (not (= (_ bv4 64) (_ bv0 64))) (not (and (= (bvmul (bvsdiv (bvadd |count| (_ bv2 64)) (_ bv3 64)) (_ bv4 64)) #x8000000000000000) (= (_ bv4 64) (bvneg (_ bv1 64)))))))))
(check-sat)
(pop)
