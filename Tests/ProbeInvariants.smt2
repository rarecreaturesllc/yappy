; Timing and reentrancy model in integer microseconds for the recovery panel.
; z3 -smt2 Tests/ProbeInvariants.smt2
(set-logic QF_LIA)
(declare-const start Int)
(declare-const deadline Int)
(declare-const released Int)
(declare-const overhead Int)
(define-fun next () Int (+ start 6000))
(define-fun remaining () Int (- deadline start))
(define-fun earlier () Int (+ (- deadline 1000) overhead))
(assert (and (> remaining 1000) (<= remaining 6000) (>= overhead 0)))
; Controller is already published and unprobed, old rule requires a new
; publication on the terminal wake. Exhibit an in-budget missed release.
(push)
(assert (and (= deadline 138000) (= start 134000) (= released 135000)
             (>= next deadline) (< released deadline) (= overhead 0)
             (>= earlier released) (< earlier deadline)))
(check-sat) ; sat
(get-value (released next earlier deadline))
(pop)
; At most 999 us late and ready by the extra slot means we will have
; a strictly in-budget read opportunity. This assumes no cancellation.
(push)
(assert (and (< overhead 1000) (< start released) (<= released (- deadline 1000))))
(assert (or (<= earlier start) (< earlier released) (>= earlier deadline)))
(check-sat) ; unsat
(pop)
; Timing is not guaranteed by the OS. With larger delays it can still miss.
(push)
(assert (and (< start released) (< released deadline) (>= earlier deadline)))
(check-sat) ; sat
(get-value (start released overhead earlier deadline))
(pop)
; When the scheduler wakes in budget, the remaining requested delay to
; the original terminal wake is positive and adds no new requested wait.
(push)
(assert (< earlier deadline))
(define-fun rest () Int (- next earlier))
(assert (or (<= rest 0) (> (+ (- earlier start) rest) 6000)))
(check-sat) ; unsat
(pop)

; One hidden tail unit, constant length, same owner, same caret. Two worlds
; give identical replies, yet one changed after the first head and before
; the tail was first observed. No deterministic observer of this transcript
; can accept the stable world and reject the other. No editor contents stored.
(reset)
(set-logic QF_UFLIA)
(declare-fun accept (Int Int Int Int) Bool)
(declare-const left Int)
(declare-const stable Int)
(declare-const old Int)
(declare-const changed Int)
(assert (and (distinct old stable) (= changed stable)
             (<= 0 old) (< old 65536) (<= 0 stable) (< stable 65536)))
(check-sat) ; sat
(get-value (old stable changed))
(assert (accept left stable left stable))
(assert (not (accept left changed left changed)))
(check-sat) ; unsat
