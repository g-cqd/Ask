; id: mcpEffectiveNetworkLevel
; claim: formal contract and trap-freedom proof for SandboxProofs.mcpEffectiveNetworkLevel(sessionNetwork:serverSandboxed:)
; expect: sat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |sessionNetwork| (_ BitVec 64))
(declare-const |serverSandboxed| (_ BitVec 64))

; obligation: mcpEffectiveNetworkLevel_non_vacuity (preconditions of `SandboxProofs.mcpEffectiveNetworkLevel(sessionNetwork:serverSandboxed:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))))
(check-sat)
(pop)

; obligation: mcpEffectiveNetworkLevel_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (= |serverSandboxed| (_ bv0 64))) (not (bvsge (_ bv3 64) (_ bv0 64)))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (bvsle |sessionNetwork| (_ bv1 64))) (not (bvsge |sessionNetwork| (_ bv0 64)))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (not (bvsle |sessionNetwork| (_ bv1 64)))) (not (bvsge (_ bv3 64) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: mcpEffectiveNetworkLevel_ensures_2 (postcondition `result <= 3` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (= |serverSandboxed| (_ bv0 64))) (not (bvsle (_ bv3 64) (_ bv3 64)))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (bvsle |sessionNetwork| (_ bv1 64))) (not (bvsle |sessionNetwork| (_ bv3 64)))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (not (bvsle |sessionNetwork| (_ bv1 64)))) (not (bvsle (_ bv3 64) (_ bv3 64))))))
(check-sat)
(pop)

; obligation: mcpEffectiveNetworkLevel_ensures_3 (postcondition `implies(serverSandboxed == 1 && sessionNetwork <= 1, result == sessionNetwork)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (= |serverSandboxed| (_ bv0 64))) (not (=> (and (= |serverSandboxed| (_ bv1 64)) (bvsle |sessionNetwork| (_ bv1 64))) (= (_ bv3 64) |sessionNetwork|)))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (bvsle |sessionNetwork| (_ bv1 64))) (not (=> (and (= |serverSandboxed| (_ bv1 64)) (bvsle |sessionNetwork| (_ bv1 64))) (= |sessionNetwork| |sessionNetwork|)))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (not (bvsle |sessionNetwork| (_ bv1 64)))) (not (=> (and (= |serverSandboxed| (_ bv1 64)) (bvsle |sessionNetwork| (_ bv1 64))) (= (_ bv3 64) |sessionNetwork|))))))
(check-sat)
(pop)

; obligation: mcpEffectiveNetworkLevel_ensures_4 (postcondition `implies(serverSandboxed == 1 && sessionNetwork >= 2, result == 3)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (= |serverSandboxed| (_ bv0 64))) (not (=> (and (= |serverSandboxed| (_ bv1 64)) (bvsge |sessionNetwork| (_ bv2 64))) (= (_ bv3 64) (_ bv3 64))))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (bvsle |sessionNetwork| (_ bv1 64))) (not (=> (and (= |serverSandboxed| (_ bv1 64)) (bvsge |sessionNetwork| (_ bv2 64))) (= |sessionNetwork| (_ bv3 64))))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (not (bvsle |sessionNetwork| (_ bv1 64)))) (not (=> (and (= |serverSandboxed| (_ bv1 64)) (bvsge |sessionNetwork| (_ bv2 64))) (= (_ bv3 64) (_ bv3 64)))))))
(check-sat)
(pop)

; obligation: mcpEffectiveNetworkLevel_ensures_5 (postcondition `implies(serverSandboxed == 0, result == 3)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (= |serverSandboxed| (_ bv0 64))) (not (=> (= |serverSandboxed| (_ bv0 64)) (= (_ bv3 64) (_ bv3 64))))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (bvsle |sessionNetwork| (_ bv1 64))) (not (=> (= |serverSandboxed| (_ bv0 64)) (= |sessionNetwork| (_ bv3 64))))) (and (and (and (and (bvsge |sessionNetwork| (_ bv0 64)) (bvsle |sessionNetwork| (_ bv3 64)) (bvsge |serverSandboxed| (_ bv0 64)) (bvsle |serverSandboxed| (_ bv1 64))) (not (= |serverSandboxed| (_ bv0 64)))) (not (bvsle |sessionNetwork| (_ bv1 64)))) (not (=> (= |serverSandboxed| (_ bv0 64)) (= (_ bv3 64) (_ bv3 64)))))))
(check-sat)
(pop)
