; id: clampedImageCount
; claim: formal contract and trap-freedom proof for ReadTool.clampedImageCount(_:maximum:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |asked| (_ BitVec 64))
(declare-const |maximum| (_ BitVec 64))

; obligation: clampedImageCount_non_vacuity (preconditions of `ReadTool.clampedImageCount(_:maximum:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))))
(check-sat)
(pop)

; obligation: clampedImageCount_ensures_1 (postcondition `result >= 1` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))) (bvslt |asked| (_ bv1 64))) (not (bvsge (_ bv1 64) (_ bv1 64)))) (and (and (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))) (not (bvslt |asked| (_ bv1 64)))) (bvsgt |asked| |maximum|)) (not (bvsge |maximum| (_ bv1 64)))) (and (and (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))) (not (bvslt |asked| (_ bv1 64)))) (not (bvsgt |asked| |maximum|))) (not (bvsge |asked| (_ bv1 64))))))
(check-sat)
(pop)

; obligation: clampedImageCount_ensures_2 (postcondition `result <= maximum` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))) (bvslt |asked| (_ bv1 64))) (not (bvsle (_ bv1 64) |maximum|))) (and (and (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))) (not (bvslt |asked| (_ bv1 64)))) (bvsgt |asked| |maximum|)) (not (bvsle |maximum| |maximum|))) (and (and (and (and (bvsge |maximum| (_ bv1 64)) (bvsle |maximum| (_ bv1000 64))) (not (bvslt |asked| (_ bv1 64)))) (not (bvsgt |asked| |maximum|))) (not (bvsle |asked| |maximum|)))))
(check-sat)
(pop)
