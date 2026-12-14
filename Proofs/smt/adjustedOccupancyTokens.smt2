; id: adjustedOccupancyTokens
; claim: formal contract and trap-freedom proof for ContextOccupancy.adjustedOccupancyTokens(recordedTokens:freedTokens:floorTokens:)
; expect: sat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |recordedTokens| (_ BitVec 64))
(declare-const |freedTokens| (_ BitVec 64))
(declare-const |floorTokens| (_ BitVec 64))

; obligation: adjustedOccupancyTokens_non_vacuity (preconditions of `ContextOccupancy.adjustedOccupancyTokens(recordedTokens:freedTokens:floorTokens:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |recordedTokens| (_ bv0 64)) (bvsle |recordedTokens| (_ bv1000000000 64)) (bvsge |freedTokens| (_ bv0 64)) (bvsle |freedTokens| (_ bv1000000000 64)) (bvsge |floorTokens| (_ bv0 64)) (bvsle |floorTokens| |recordedTokens|)))
(check-sat)
(pop)

; obligation: adjustedOccupancyTokens_trap-freedom_1 (checked `-` does not overflow)
(push)
(assert (and (and (and (bvsge |recordedTokens| (_ bv0 64)) (bvsle |recordedTokens| (_ bv1000000000 64)) (bvsge |freedTokens| (_ bv0 64)) (bvsle |freedTokens| (_ bv1000000000 64)) (bvsge |floorTokens| (_ bv0 64)) (bvsle |floorTokens| |recordedTokens|)) (bvsgt |recordedTokens| |freedTokens|)) (not (= (bvsub ((_ sign_extend 1) |recordedTokens|) ((_ sign_extend 1) |freedTokens|)) ((_ sign_extend 1) ((_ extract 63 0) (bvsub ((_ sign_extend 1) |recordedTokens|) ((_ sign_extend 1) |freedTokens|))))))))
(check-sat)
(pop)

; obligation: adjustedOccupancyTokens_ensures_1 (postcondition `result >= floorTokens` holds on all exit paths)
(push)
(assert (and (and (bvsge |recordedTokens| (_ bv0 64)) (bvsle |recordedTokens| (_ bv1000000000 64)) (bvsge |freedTokens| (_ bv0 64)) (bvsle |freedTokens| (_ bv1000000000 64)) (bvsge |floorTokens| (_ bv0 64)) (bvsle |floorTokens| |recordedTokens|)) (not (bvsge (ite (bvsgt (ite (bvsgt |recordedTokens| |freedTokens|) (bvsub |recordedTokens| |freedTokens|) (_ bv0 64)) |floorTokens|) (ite (bvsgt |recordedTokens| |freedTokens|) (bvsub |recordedTokens| |freedTokens|) (_ bv0 64)) |floorTokens|) |floorTokens|))))
(check-sat)
(pop)

; obligation: adjustedOccupancyTokens_ensures_2 (postcondition `result <= recordedTokens` holds on all exit paths)
(push)
(assert (and (and (bvsge |recordedTokens| (_ bv0 64)) (bvsle |recordedTokens| (_ bv1000000000 64)) (bvsge |freedTokens| (_ bv0 64)) (bvsle |freedTokens| (_ bv1000000000 64)) (bvsge |floorTokens| (_ bv0 64)) (bvsle |floorTokens| |recordedTokens|)) (not (bvsle (ite (bvsgt (ite (bvsgt |recordedTokens| |freedTokens|) (bvsub |recordedTokens| |freedTokens|) (_ bv0 64)) |floorTokens|) (ite (bvsgt |recordedTokens| |freedTokens|) (bvsub |recordedTokens| |freedTokens|) (_ bv0 64)) |floorTokens|) |recordedTokens|))))
(check-sat)
(pop)

; obligation: adjustedOccupancyTokens_ensures_3 (postcondition `implies(freedTokens == 0, result == recordedTokens)` holds on all exit paths)
(push)
(assert (and (and (bvsge |recordedTokens| (_ bv0 64)) (bvsle |recordedTokens| (_ bv1000000000 64)) (bvsge |freedTokens| (_ bv0 64)) (bvsle |freedTokens| (_ bv1000000000 64)) (bvsge |floorTokens| (_ bv0 64)) (bvsle |floorTokens| |recordedTokens|)) (not (=> (= |freedTokens| (_ bv0 64)) (= (ite (bvsgt (ite (bvsgt |recordedTokens| |freedTokens|) (bvsub |recordedTokens| |freedTokens|) (_ bv0 64)) |floorTokens|) (ite (bvsgt |recordedTokens| |freedTokens|) (bvsub |recordedTokens| |freedTokens|) (_ bv0 64)) |floorTokens|) |recordedTokens|)))))
(check-sat)
(pop)
