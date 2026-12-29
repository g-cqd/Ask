; id: shouldAutoNotifyWaker
; claim: formal contract and trap-freedom proof for RunMessage.shouldAutoNotifyWaker(hasWaker:alreadyReplied:isTerminalOutcome:isSubagent:wokenByAutoNotice:)
; expect: sat unsat unsat
(set-logic QF_BV)
(declare-const |hasWaker| (_ BitVec 64))
(declare-const |alreadyReplied| (_ BitVec 64))
(declare-const |isTerminalOutcome| (_ BitVec 64))
(declare-const |isSubagent| (_ BitVec 64))
(declare-const |wokenByAutoNotice| (_ BitVec 64))

; obligation: shouldAutoNotifyWaker_non_vacuity (preconditions of `RunMessage.shouldAutoNotifyWaker(hasWaker:alreadyReplied:isTerminalOutcome:isSubagent:wokenByAutoNotice:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |hasWaker| (_ bv0 64)) (bvsle |hasWaker| (_ bv1 64)) (bvsge |alreadyReplied| (_ bv0 64)) (bvsle |alreadyReplied| (_ bv1 64)) (bvsge |isTerminalOutcome| (_ bv0 64)) (bvsle |isTerminalOutcome| (_ bv1 64)) (bvsge |isSubagent| (_ bv0 64)) (bvsle |isSubagent| (_ bv1 64)) (bvsge |wokenByAutoNotice| (_ bv0 64)) (bvsle |wokenByAutoNotice| (_ bv1 64))))
(check-sat)
(pop)

; obligation: shouldAutoNotifyWaker_ensures_1 (postcondition `implies(hasWaker == 0 || alreadyReplied == 1 || isTerminalOutcome == 0 || isSubagent == 1 || wokenByAutoNotice == 1, !result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |hasWaker| (_ bv0 64)) (bvsle |hasWaker| (_ bv1 64)) (bvsge |alreadyReplied| (_ bv0 64)) (bvsle |alreadyReplied| (_ bv1 64)) (bvsge |isTerminalOutcome| (_ bv0 64)) (bvsle |isTerminalOutcome| (_ bv1 64)) (bvsge |isSubagent| (_ bv0 64)) (bvsle |isSubagent| (_ bv1 64)) (bvsge |wokenByAutoNotice| (_ bv0 64)) (bvsle |wokenByAutoNotice| (_ bv1 64))) (not (=> (or (or (or (or (= |hasWaker| (_ bv0 64)) (= |alreadyReplied| (_ bv1 64))) (= |isTerminalOutcome| (_ bv0 64))) (= |isSubagent| (_ bv1 64))) (= |wokenByAutoNotice| (_ bv1 64))) (not (and (and (and (and (= |hasWaker| (_ bv1 64)) (= |alreadyReplied| (_ bv0 64))) (= |isTerminalOutcome| (_ bv1 64))) (= |isSubagent| (_ bv0 64))) (= |wokenByAutoNotice| (_ bv0 64))))))))
(check-sat)
(pop)

; obligation: shouldAutoNotifyWaker_ensures_2 (postcondition `implies(hasWaker == 1 && alreadyReplied == 0 && isTerminalOutcome == 1 && isSubagent == 0 && wokenByAutoNotice == 0, result)` holds on all exit paths)
(push)
(assert (and (and (bvsge |hasWaker| (_ bv0 64)) (bvsle |hasWaker| (_ bv1 64)) (bvsge |alreadyReplied| (_ bv0 64)) (bvsle |alreadyReplied| (_ bv1 64)) (bvsge |isTerminalOutcome| (_ bv0 64)) (bvsle |isTerminalOutcome| (_ bv1 64)) (bvsge |isSubagent| (_ bv0 64)) (bvsle |isSubagent| (_ bv1 64)) (bvsge |wokenByAutoNotice| (_ bv0 64)) (bvsle |wokenByAutoNotice| (_ bv1 64))) (not (=> (and (and (and (and (= |hasWaker| (_ bv1 64)) (= |alreadyReplied| (_ bv0 64))) (= |isTerminalOutcome| (_ bv1 64))) (= |isSubagent| (_ bv0 64))) (= |wokenByAutoNotice| (_ bv0 64))) (and (and (and (and (= |hasWaker| (_ bv1 64)) (= |alreadyReplied| (_ bv0 64))) (= |isTerminalOutcome| (_ bv1 64))) (= |isSubagent| (_ bv0 64))) (= |wokenByAutoNotice| (_ bv0 64)))))))
(check-sat)
(pop)
