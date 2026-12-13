; id: clampedLastLine
; claim: formal contract and trap-freedom proof for ReadTool.clampedLastLine(first:limit:totalLines:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |first| (_ BitVec 64))
(declare-const |limit| (_ BitVec 64))
(declare-const |totalLines| (_ BitVec 64))

; obligation: clampedLastLine_non_vacuity (preconditions of `ReadTool.clampedLastLine(first:limit:totalLines:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |totalLines| (_ bv1 64)) (bvsle |totalLines| (_ bv1000000000 64)) (bvsge |first| (_ bv1 64)) (bvsle |first| |totalLines|) (bvsge |limit| (_ bv1 64)) (bvsle |limit| (_ bv1000000000 64))))
(check-sat)
(pop)

; obligation: clampedLastLine_trap-freedom_1 (checked `+` does not overflow)
(push)
(assert (and (and (bvsge |totalLines| (_ bv1 64)) (bvsle |totalLines| (_ bv1000000000 64)) (bvsge |first| (_ bv1 64)) (bvsle |first| |totalLines|) (bvsge |limit| (_ bv1 64)) (bvsle |limit| (_ bv1000000000 64))) (not (= (bvadd ((_ sign_extend 1) |first|) ((_ sign_extend 1) |limit|)) ((_ sign_extend 1) ((_ extract 63 0) (bvadd ((_ sign_extend 1) |first|) ((_ sign_extend 1) |limit|))))))))
(check-sat)
(pop)

; obligation: clampedLastLine_trap-freedom_2 (checked `-` does not overflow)
(push)
(assert (and (and (bvsge |totalLines| (_ bv1 64)) (bvsle |totalLines| (_ bv1000000000 64)) (bvsge |first| (_ bv1 64)) (bvsle |first| |totalLines|) (bvsge |limit| (_ bv1 64)) (bvsle |limit| (_ bv1000000000 64))) (not (= (bvsub ((_ sign_extend 1) (bvadd |first| |limit|)) ((_ sign_extend 1) (_ bv1 64))) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) (bvadd |first| |limit|)) ((_ sign_extend 1) (_ bv1 64)))))))))
(check-sat)
(pop)

; obligation: clampedLastLine_ensures_1 (postcondition `result >= first` holds on all exit paths)
(push)
(assert (and (and (bvsge |totalLines| (_ bv1 64)) (bvsle |totalLines| (_ bv1000000000 64)) (bvsge |first| (_ bv1 64)) (bvsle |first| |totalLines|) (bvsge |limit| (_ bv1 64)) (bvsle |limit| (_ bv1000000000 64))) (not (bvsge (ite (bvslt (bvsub (bvadd |first| |limit|) (_ bv1 64)) |totalLines|) (bvsub (bvadd |first| |limit|) (_ bv1 64)) |totalLines|) |first|))))
(check-sat)
(pop)

; obligation: clampedLastLine_ensures_2 (postcondition `result <= totalLines` holds on all exit paths)
(push)
(assert (and (and (bvsge |totalLines| (_ bv1 64)) (bvsle |totalLines| (_ bv1000000000 64)) (bvsge |first| (_ bv1 64)) (bvsle |first| |totalLines|) (bvsge |limit| (_ bv1 64)) (bvsle |limit| (_ bv1000000000 64))) (not (bvsle (ite (bvslt (bvsub (bvadd |first| |limit|) (_ bv1 64)) |totalLines|) (bvsub (bvadd |first| |limit|) (_ bv1 64)) |totalLines|) |totalLines|))))
(check-sat)
(pop)
