; id: taskProofHasEvidence
; claim: formal contract and trap-freedom proof for TaskProof.taskProofHasEvidence(hasCommand:hasPath:hasNote:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |hasCommand| (_ BitVec 64))
(declare-const |hasPath| (_ BitVec 64))
(declare-const |hasNote| (_ BitVec 64))

; obligation: taskProofHasEvidence_non_vacuity (preconditions of `TaskProof.taskProofHasEvidence(hasCommand:hasPath:hasNote:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |hasCommand| (_ bv0 64)) (bvsle |hasCommand| (_ bv1 64)) (bvsge |hasPath| (_ bv0 64)) (bvsle |hasPath| (_ bv1 64)) (bvsge |hasNote| (_ bv0 64)) (bvsle |hasNote| (_ bv1 64))))
(check-sat)
(pop)

; obligation: taskProofHasEvidence_ensures_1 (postcondition `implies(hasCommand == 0 && hasPath == 0 && hasNote == 0, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |hasCommand| (_ bv0 64)) (bvsle |hasCommand| (_ bv1 64)) (bvsge |hasPath| (_ bv0 64)) (bvsle |hasPath| (_ bv1 64)) (bvsge |hasNote| (_ bv0 64)) (bvsle |hasNote| (_ bv1 64))) (not (=> (and (and (= |hasCommand| (_ bv0 64)) (= |hasPath| (_ bv0 64))) (= |hasNote| (_ bv0 64))) (not (or (or (= |hasCommand| (_ bv1 64)) (= |hasPath| (_ bv1 64))) (= |hasNote| (_ bv1 64))))))))
(check-sat)
(pop)

; obligation: taskProofHasEvidence_ensures_2 (postcondition `implies(hasCommand == 1 || hasPath == 1 || hasNote == 1, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |hasCommand| (_ bv0 64)) (bvsle |hasCommand| (_ bv1 64)) (bvsge |hasPath| (_ bv0 64)) (bvsle |hasPath| (_ bv1 64)) (bvsge |hasNote| (_ bv0 64)) (bvsle |hasNote| (_ bv1 64))) (not (=> (or (or (= |hasCommand| (_ bv1 64)) (= |hasPath| (_ bv1 64))) (= |hasNote| (_ bv1 64))) (or (or (= |hasCommand| (_ bv1 64)) (= |hasPath| (_ bv1 64))) (= |hasNote| (_ bv1 64)))))))
(check-sat)
(pop)
