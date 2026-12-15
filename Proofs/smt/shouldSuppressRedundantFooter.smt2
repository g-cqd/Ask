; id: shouldSuppressRedundantFooter
; claim: formal contract and trap-freedom proof for TranscriptDisplayDeduplication.shouldSuppressRedundantFooter(headerShowsInfo:footerDuplicatesHeader:isError:)
; expect: sat unsat unsat unsat unsat unsat unsat
(set-logic QF_BV)
(declare-const |headerShowsInfo| (_ BitVec 64))
(declare-const |footerDuplicatesHeader| (_ BitVec 64))
(declare-const |isError| (_ BitVec 64))

; obligation: shouldSuppressRedundantFooter_non_vacuity (preconditions of `TranscriptDisplayDeduplication.shouldSuppressRedundantFooter(headerShowsInfo:footerDuplicatesHeader:isError:)` are satisfiable (non-vacuous))
(push)
(assert (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))))
(check-sat)
(pop)

; obligation: shouldSuppressRedundantFooter_ensures_1 (postcondition `result >= 0` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64)))) (not (bvsge (_ bv0 64) (_ bv0 64)))) (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (not (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64))))) (not (bvsge (_ bv1 64) (_ bv0 64))))))
(check-sat)
(pop)

; obligation: shouldSuppressRedundantFooter_ensures_2 (postcondition `result <= 1` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64)))) (not (bvsle (_ bv0 64) (_ bv1 64)))) (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (not (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64))))) (not (bvsle (_ bv1 64) (_ bv1 64))))))
(check-sat)
(pop)

; obligation: shouldSuppressRedundantFooter_ensures_3 (postcondition `implies(isError == 1, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64)))) (not (=> (= |isError| (_ bv1 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (not (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64))))) (not (=> (= |isError| (_ bv1 64)) (= (_ bv1 64) (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: shouldSuppressRedundantFooter_ensures_4 (postcondition `implies(headerShowsInfo == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64)))) (not (=> (= |headerShowsInfo| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (not (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64))))) (not (=> (= |headerShowsInfo| (_ bv0 64)) (= (_ bv1 64) (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: shouldSuppressRedundantFooter_ensures_5 (postcondition `implies(footerDuplicatesHeader == 0, result == 0)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64)))) (not (=> (= |footerDuplicatesHeader| (_ bv0 64)) (= (_ bv0 64) (_ bv0 64))))) (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (not (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64))))) (not (=> (= |footerDuplicatesHeader| (_ bv0 64)) (= (_ bv1 64) (_ bv0 64)))))))
(check-sat)
(pop)

; obligation: shouldSuppressRedundantFooter_ensures_6 (postcondition `implies(isError == 0 && headerShowsInfo == 1 && footerDuplicatesHeader == 1, result == 1)` holds on all exit paths)
(push)
(assert (or (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64)))) (not (=> (and (and (= |isError| (_ bv0 64)) (= |headerShowsInfo| (_ bv1 64))) (= |footerDuplicatesHeader| (_ bv1 64))) (= (_ bv0 64) (_ bv1 64))))) (and (and (and (bvsge |headerShowsInfo| (_ bv0 64)) (bvsle |headerShowsInfo| (_ bv1 64)) (bvsge |footerDuplicatesHeader| (_ bv0 64)) (bvsle |footerDuplicatesHeader| (_ bv1 64)) (bvsge |isError| (_ bv0 64)) (bvsle |isError| (_ bv1 64))) (not (or (or (= |isError| (_ bv1 64)) (= |headerShowsInfo| (_ bv0 64))) (= |footerDuplicatesHeader| (_ bv0 64))))) (not (=> (and (and (= |isError| (_ bv0 64)) (= |headerShowsInfo| (_ bv1 64))) (= |footerDuplicatesHeader| (_ bv1 64))) (= (_ bv1 64) (_ bv1 64)))))))
(check-sat)
(pop)
