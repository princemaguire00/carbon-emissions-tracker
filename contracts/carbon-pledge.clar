;; contracts/carbon-pledge.clar
;; Independent pledge tracker for emission reductions
;; No cross-contract calls or traits. Uses error constants and explicit types.

(define-constant ERR-ALREADY-EXISTS u100)
(define-constant ERR-NOT-FOUND u101)
(define-constant ERR-INVALID-AMOUNT u102)
(define-constant ERR-NOT-ACTIVE u103)

(define-map pledges
  { owner: principal }
  {
    target: uint,
    progress: uint,
    created-at: uint,
    updated-at: uint,
    active: bool
  }
)

(define-read-only (get-pledge (who principal))
  (map-get? pledges { owner: who })
)

(define-read-only (has-met (who principal))
  (match (map-get? pledges { owner: who })
    pledge (ok (>= (get progress pledge) (get target pledge)))
    (err ERR-NOT-FOUND)
  )
)

(define-public (create-pledge (target uint))
  (begin
    (asserts! (> target u0) (err ERR-INVALID-AMOUNT))
    (match (map-get? pledges { owner: tx-sender })
      existing
        (if (get active existing)
            (err ERR-ALREADY-EXISTS)
            (begin
              (map-set pledges { owner: tx-sender }
                {
                  target: target,
                  progress: u0,
                  created-at: stacks-block-height,
                  updated-at: stacks-block-height,
                  active: true
                }
              )
              (ok true)
            )
        )
      (begin
        (map-set pledges { owner: tx-sender }
          {
            target: target,
            progress: u0,
            created-at: stacks-block-height,
            updated-at: stacks-block-height,
            active: true
          }
        )
        (ok true)
      )
    )
  )
)

(define-public (update-progress (delta uint))
  (begin
    (asserts! (> delta u0) (err ERR-INVALID-AMOUNT))
    (match (map-get? pledges { owner: tx-sender })
      pledge
        (begin
          (asserts! (get active pledge) (err ERR-NOT-ACTIVE))
          (let
            (
              (new (+ (get progress pledge) delta))
              (target (get target pledge))
            )
            (let ((clamped (if (> new target) target new)))
              (map-set pledges { owner: tx-sender }
                {
                  target: target,
                  progress: clamped,
                  created-at: (get created-at pledge),
                  updated-at: stacks-block-height,
                  active: true
                }
              )
              (ok clamped)
            )
          )
        )
      (err ERR-NOT-FOUND)
    )
  )
)

(define-public (cancel-pledge)
  (match (map-get? pledges { owner: tx-sender })
    pledge
      (begin
        (asserts! (get active pledge) (err ERR-NOT-ACTIVE))
        (map-set pledges { owner: tx-sender }
          {
            target: (get target pledge),
            progress: (get progress pledge),
            created-at: (get created-at pledge),
            updated-at: stacks-block-height,
            active: false
          }
        )
        (ok true)
      )
    (err ERR-NOT-FOUND)
  )
)
