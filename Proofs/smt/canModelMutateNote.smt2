; id: canModelMutateNote
; claim: formal contract and trap-freedom proof for Idea.canModelMutateNote(isPersonAuthor:isContentMutation:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |isPersonAuthor| (_ BitVec 64))
(declare-const |isContentMutation| (_ BitVec 64))

; obligation: canModelMutateNote_non_vacuity (preconditions of `Idea.canModelMutateNote(isPersonAuthor:isContentMutation:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |isPersonAuthor| (_ bv0 64)) (bvsle |isPersonAuthor| (_ bv1 64)) (bvsge |isContentMutation| (_ bv0 64)) (bvsle |isContentMutation| (_ bv1 64))))
(check-sat)
(pop)

; obligation: canModelMutateNote_ensures_1 (postcondition `implies(isPersonAuthor == 1 && isContentMutation == 1, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |isPersonAuthor| (_ bv0 64)) (bvsle |isPersonAuthor| (_ bv1 64)) (bvsge |isContentMutation| (_ bv0 64)) (bvsle |isContentMutation| (_ bv1 64))) (not (=> (and (= |isPersonAuthor| (_ bv1 64)) (= |isContentMutation| (_ bv1 64))) (not (or (= |isPersonAuthor| (_ bv0 64)) (= |isContentMutation| (_ bv0 64))))))))
(check-sat)
(pop)

; obligation: canModelMutateNote_ensures_2 (postcondition `implies(isPersonAuthor == 0 || isContentMutation == 0, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |isPersonAuthor| (_ bv0 64)) (bvsle |isPersonAuthor| (_ bv1 64)) (bvsge |isContentMutation| (_ bv0 64)) (bvsle |isContentMutation| (_ bv1 64))) (not (=> (or (= |isPersonAuthor| (_ bv0 64)) (= |isContentMutation| (_ bv0 64))) (or (= |isPersonAuthor| (_ bv0 64)) (= |isContentMutation| (_ bv0 64)))))))
(check-sat)
(pop)
