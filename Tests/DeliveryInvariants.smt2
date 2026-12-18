; Abstract Yappy activation ownership and insert-at-most-once.
; Inputs model opaque identities. Different publications are never reused.
; No claim about indistinguishable editors inside a single activation.
(set-logic QF_LIA)
(declare-const sameTicket Bool)
(declare-const sameApp Bool)
(declare-const sameObject Bool)
(declare-const samePublication Bool)
(declare-const valid Bool)
(define-fun legacyWarm () Bool (and sameApp sameObject))
(define-fun owns () Bool (and sameObject samePublication))
(define-fun canMutateCache () Bool (and sameTicket owns valid))
(push)
(assert (and legacyWarm (not samePublication)))
(check-sat) ; sat
(get-value (sameApp sameObject samePublication))
(pop)
(push)
(assert (and canMutateCache (or (not samePublication) (not sameTicket) (not sameObject))))
(check-sat) ; unsat
(pop)
; Induction over the insert site. The initial state has zero writes, open.
; An attempt can fail before insert, or exit after insert with either
; verified success or ambiguous acknowledgment, including an exception.
; Both post-write cases stop polling. A return to polling never resets
; the counter. A fresh explicit user request is a separate run.
(declare-const writes Int)
(declare-const terminal Bool)
(declare-const fresh Bool)
(declare-const preflight Bool)
(declare-const exactEcho Bool)
(declare-const retryable Bool)
(define-fun attempt () Bool (and (not terminal) fresh))
(define-fun didInsert () Bool (and attempt preflight))
(define-fun delivered () Bool (and didInsert exactEcho))
(define-fun uncertain () Bool (and didInsert (not exactEcho)))
(define-fun nextWrites () Int (+ writes (ite didInsert 1 0)))
(define-fun nextTerminal () Bool
  (or terminal delivered uncertain (and attempt (not preflight) (not retryable))))
(define-fun inv ((count Int) (done Bool)) Bool
  (and (<= 0 count) (<= count 1) (=> (= count 1) done)))
(push)
(assert (not (inv 0 false)))
(check-sat) ; unsat
(pop)
(push)
(assert (inv writes terminal))
(assert (not (inv nextWrites nextTerminal)))
(check-sat) ; unsat
(pop)
; The old Safari 65ms step slept at 60ms and skipped a 63ms activation.
; The last non-sleeping probe must be new, before deadline and wake
; no more than 6ms late. This only bounds wake, never synchronous IMK I/O.
(declare-const previous Int)
(declare-const wake Int)
(declare-const seen Int)
(declare-const deadline Int)
(define-fun finalProbe () Bool
  (and (>= wake deadline) (<= wake (+ deadline 6)) (not samePublication)
       (>= seen previous) (< seen deadline)))
(push)
(assert (and (= previous 60) (= seen 63) (= wake 66) (= deadline 65) finalProbe))
(check-sat) ; sat
(pop)
(push)
(assert (and finalProbe (or (> (- wake deadline) 6) samePublication (>= seen deadline))))
(check-sat) ; unsat
(pop)
; Model an edit that changes code unit k in a same-length selection.
; Exact replies assumed, no statements about unobserved focus changes.
(declare-const length Int)
(declare-const k Int)
(define-fun inRange () Bool (and (> length 0) (>= k 0) (< k length)))
(define-fun observed () Bool (or (<= length 8) (< k 4) (>= k (- length 4))))
(push)
(assert (and inRange (= length 3) (>= k 2)))
(check-sat) ; sat, the old prefix misses the third unit
(get-value (k))
(pop)
(push)
(assert (and inRange (<= length 8) (not observed)))
(check-sat) ; unsat, every code unit of a short selection is compared
(pop)
(push)
(assert (and inRange (= length 9) (not observed)))
(check-sat) ; sat, a change to a single middle unit can still go unnoticed
(get-value (k))
(pop)
(push)
(assert (and inRange (> length 8)))
; [0,4) and [length-4,length) are ordered, in bounds and disjoint.
(assert (or (> 4 (- length 4)) (> (+ (- length 4) 4) length)
            (< (- length 4) 0) (> 4 length)))
(check-sat) ; unsat
(pop)
