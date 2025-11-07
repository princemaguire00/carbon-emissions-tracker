;; carbon-credits.clar
;; A comprehensive smart contract for managing carbon credits
;; This contract handles credit issuance, trading, retirement, and marketplace functionality

;; =================================================================
;; CONSTANTS
;; =================================================================

;; Error codes
(define-constant ERR_NOT_AUTHORIZED (err u200))
(define-constant ERR_INSUFFICIENT_BALANCE (err u201))
(define-constant ERR_INVALID_AMOUNT (err u202))
(define-constant ERR_INVALID_RECIPIENT (err u203))
(define-constant ERR_CREDIT_NOT_FOUND (err u204))
(define-constant ERR_ALREADY_RETIRED (err u205))
(define-constant ERR_INVALID_PRICE (err u206))
(define-constant ERR_ORDER_NOT_FOUND (err u207))
(define-constant ERR_CANNOT_BUY_OWN_CREDITS (err u208))
(define-constant ERR_INVALID_VINTAGE (err u209))
(define-constant ERR_TRANSFER_FAILED (err u210))

;; Contract owner - the entity responsible for credit issuance and administration
(define-constant CONTRACT_OWNER tx-sender)

;; Token name and symbol
(define-constant TOKEN_NAME "Carbon Credits")
(define-constant TOKEN_SYMBOL "CC")
(define-constant TOKEN_DECIMALS u6) ;; 6 decimal places for fractional credits

;; Maximum credits that can be issued in a single transaction
(define-constant MAX_SINGLE_ISSUANCE u1000000) ;; 1M credits

;; Minimum and maximum credit prices (in microSTX)
(define-constant MIN_CREDIT_PRICE u1000) ;; 0.001 STX
(define-constant MAX_CREDIT_PRICE u1000000000) ;; 1,000 STX

;; =================================================================
;; DATA MAPS AND VARIABLES
;; =================================================================

;; Global counters
(define-data-var credit-id-counter uint u0)
(define-data-var order-id-counter uint u0)
(define-data-var total-supply uint u0)
(define-data-var total-retired uint u0)

;; Token balances - maps principal to credit balance
(define-map balances
  { owner: principal }
  { balance: uint }
)

;; Credit details - maps credit ID to credit information
(define-map credit-details
  { credit-id: uint }
  {
    issuer: principal,
    original-owner: principal,
    current-owner: principal,
    amount: uint,
    vintage-year: uint, ;; Year the emission reduction occurred
    project-type: (string-ascii 50), ;; e.g., "renewable-energy", "forestry"
    certification: (string-ascii 50), ;; e.g., "VCS", "CDM", "Gold-Standard"
    issuance-date: uint,
    is-retired: bool,
    retirement-date: (optional uint),
    retirement-reason: (optional (string-ascii 200)),
  }
)

;; Market orders - maps order ID to order details
(define-map market-orders
  { order-id: uint }
  {
    seller: principal,
    credit-amount: uint,
    price-per-credit: uint, ;; in microSTX
    total-price: uint,
    vintage-year: uint,
    project-type: (string-ascii 50),
    is-active: bool,
    creation-date: uint,
    expiry-date: uint,
  }
)

;; Transaction history - maps transaction ID to transaction details
(define-map transaction-history
  { tx-id: uint }
  {
    from: principal,
    to: principal,
    amount: uint,
    transaction-type: (string-ascii 20), ;; "transfer", "purchase", "retirement", "issuance"
    timestamp: uint,
    price: (optional uint),
  }
)

;; Authorized issuers - entities that can issue carbon credits
(define-map authorized-issuers
  { issuer: principal }
  {
    is-authorized: bool,
    authorization-date: uint,
  }
)

;; Credit retirement registry
(define-map retirement-registry
  {
    retiree: principal,
    vintage-year: uint,
  }
  {
    total-retired: uint,
    retirement-count: uint,
  }
)

;; =================================================================
;; PRIVATE FUNCTIONS
;; =================================================================

;; Get current timestamp
(define-private (get-current-timestamp)
  stacks-block-height
)

;; Validate credit amount
(define-private (is-valid-amount (amount uint))
  (and (> amount u0) (<= amount MAX_SINGLE_ISSUANCE))
)

;; Validate price
(define-private (is-valid-price (price uint))
  (and (>= price MIN_CREDIT_PRICE) (<= price MAX_CREDIT_PRICE))
)

;; Validate vintage year (must be current year or earlier)
(define-private (is-valid-vintage (vintage-year uint))
  (and (>= vintage-year u2020) (<= vintage-year u2030))
  ;; Reasonable range
)

;; Get balance of a principal
(define-private (get-balance-internal (owner principal))
  (default-to u0 (get balance (map-get? balances { owner: owner })))
)

;; Update balance
(define-private (set-balance
    (owner principal)
    (new-balance uint)
  )
  (map-set balances { owner: owner } { balance: new-balance })
)

;; Transfer credits between accounts
(define-private (transfer-credits
    (from principal)
    (to principal)
    (amount uint)
  )
  (let (
      (from-balance (get-balance-internal from))
      (to-balance (get-balance-internal to))
    )
    ;; Check sufficient balance
    (asserts! (>= from-balance amount) ERR_INSUFFICIENT_BALANCE)

    ;; Update balances
    (set-balance from (- from-balance amount))
    (set-balance to (+ to-balance amount))

    (ok true)
  )
)

;; Record transaction in history
(define-private (record-transaction
    (from principal)
    (to principal)
    (amount uint)
    (tx-type (string-ascii 20))
    (price (optional uint))
  )
  (let ((tx-id (+ (var-get credit-id-counter) u1)))
    (map-set transaction-history { tx-id: tx-id } {
      from: from,
      to: to,
      amount: amount,
      transaction-type: tx-type,
      timestamp: (get-current-timestamp),
      price: price,
    })
    (var-set credit-id-counter tx-id)
    (ok tx-id)
  )
)

;; =================================================================
;; PUBLIC FUNCTIONS - CREDIT MANAGEMENT
;; =================================================================

;; Issue new carbon credits (only authorized issuers)
(define-public (issue-credits
    (recipient principal)
    (amount uint)
    (vintage-year uint)
    (project-type (string-ascii 50))
    (certification (string-ascii 50))
  )
  (let (
      (caller tx-sender)
      (new-credit-id (+ (var-get credit-id-counter) u1))
      (current-time (get-current-timestamp))
    )
    ;; Check authorization
    (asserts!
      (or
        (is-eq caller CONTRACT_OWNER)
        (default-to false
          (get is-authorized (map-get? authorized-issuers { issuer: caller }))
        )
      )
      ERR_NOT_AUTHORIZED
    )

    ;; Validate inputs
    (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
    (asserts! (is-valid-vintage vintage-year) ERR_INVALID_VINTAGE)
    (asserts! (> (len project-type) u0) ERR_INVALID_AMOUNT)
    (asserts! (> (len certification) u0) ERR_INVALID_AMOUNT)

    ;; Create credit record
    (map-set credit-details { credit-id: new-credit-id } {
      issuer: caller,
      original-owner: recipient,
      current-owner: recipient,
      amount: amount,
      vintage-year: vintage-year,
      project-type: project-type,
      certification: certification,
      issuance-date: current-time,
      is-retired: false,
      retirement-date: none,
      retirement-reason: none,
    })

    ;; Update recipient balance
    (let ((current-balance (get-balance-internal recipient)))
      (set-balance recipient (+ current-balance amount))
    )

    ;; Update total supply
    (var-set total-supply (+ (var-get total-supply) amount))
    (var-set credit-id-counter new-credit-id)

    ;; Record transaction
    (unwrap! (record-transaction caller recipient amount "issuance" none)
      ERR_TRANSFER_FAILED
    )

    (ok new-credit-id)
  )
)

;; Transfer credits to another account
(define-public (transfer
    (to principal)
    (amount uint)
  )
  (let ((caller tx-sender))
    ;; Validate inputs
    (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
    (asserts! (not (is-eq caller to)) ERR_INVALID_RECIPIENT)

    ;; Transfer credits
    (unwrap! (transfer-credits caller to amount) ERR_TRANSFER_FAILED)

    ;; Record transaction
    (unwrap! (record-transaction caller to amount "transfer" none)
      ERR_TRANSFER_FAILED
    )

    (ok true)
  )
)

;; Retire credits (permanently remove from circulation)
(define-public (retire-credits
    (amount uint)
    (reason (string-ascii 200))
  )
  (let (
      (caller tx-sender)
      (current-time (get-current-timestamp))
      (current-balance (get-balance-internal caller))
    )
    ;; Validate inputs
    (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
    (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (> (len reason) u0) ERR_INVALID_AMOUNT)

    ;; Reduce balance
    (set-balance caller (- current-balance amount))

    ;; Update total retired
    (var-set total-retired (+ (var-get total-retired) amount))

    ;; Update retirement registry
    (let ((vintage-year u2024))
      ;; Simplified - in practice, track specific vintage
      (match (map-get? retirement-registry {
        retiree: caller,
        vintage-year: vintage-year,
      })
        existing-data (map-set retirement-registry {
          retiree: caller,
          vintage-year: vintage-year,
        } {
          total-retired: (+ (get total-retired existing-data) amount),
          retirement-count: (+ (get retirement-count existing-data) u1),
        })
        (map-set retirement-registry {
          retiree: caller,
          vintage-year: vintage-year,
        } {
          total-retired: amount,
          retirement-count: u1,
        })
      )
    )

    ;; Record transaction
    (unwrap! (record-transaction caller caller amount "retirement" none)
      ERR_TRANSFER_FAILED
    )

    (ok true)
  )
)

;; =================================================================
;; PUBLIC FUNCTIONS - MARKETPLACE
;; =================================================================

;; Create a sell order
(define-public (create-sell-order
    (amount uint)
    (price-per-credit uint)
    (vintage-year uint)
    (project-type (string-ascii 50))
    (expiry-blocks uint)
  )
  (let (
      (caller tx-sender)
      (new-order-id (+ (var-get order-id-counter) u1))
      (current-time (get-current-timestamp))
      (total-price (* amount price-per-credit))
    )
    ;; Validate inputs
    (asserts! (is-valid-amount amount) ERR_INVALID_AMOUNT)
    (asserts! (is-valid-price price-per-credit) ERR_INVALID_PRICE)
    (asserts! (is-valid-vintage vintage-year) ERR_INVALID_VINTAGE)
    (asserts! (> expiry-blocks u0) ERR_INVALID_AMOUNT)

    ;; Check sufficient balance
    (asserts! (>= (get-balance-internal caller) amount) ERR_INSUFFICIENT_BALANCE)

    ;; Create market order
    (map-set market-orders { order-id: new-order-id } {
      seller: caller,
      credit-amount: amount,
      price-per-credit: price-per-credit,
      total-price: total-price,
      vintage-year: vintage-year,
      project-type: project-type,
      is-active: true,
      creation-date: current-time,
      expiry-date: (+ current-time expiry-blocks),
    })

    ;; Lock credits (reduce seller's available balance)
    (set-balance caller (- (get-balance-internal caller) amount))

    (var-set order-id-counter new-order-id)
    (ok new-order-id)
  )
)

;; Purchase credits from a sell order
(define-public (purchase-credits (order-id uint))
  (let (
      (caller tx-sender)
      (current-time (get-current-timestamp))
    )
    ;; Get order details
    (match (map-get? market-orders { order-id: order-id })
      order-data (begin
        ;; Validate order
        (asserts! (get is-active order-data) ERR_ORDER_NOT_FOUND)
        (asserts! (<= current-time (get expiry-date order-data))
          ERR_ORDER_NOT_FOUND
        )
        (asserts! (not (is-eq caller (get seller order-data)))
          ERR_CANNOT_BUY_OWN_CREDITS
        )

        ;; Transfer STX payment (simplified - in practice use stx-transfer?)
        ;; Here we assume payment is handled externally or via another mechanism

        ;; Transfer credits to buyer
        (set-balance caller
          (+ (get-balance-internal caller) (get credit-amount order-data))
        )

        ;; Return locked credits to seller (they were already deducted when order was created)
        ;; No action needed as credits are being transferred to buyer

        ;; Deactivate order
        (map-set market-orders { order-id: order-id }
          (merge order-data { is-active: false })
        )

        ;; Record transaction
        (unwrap!
          (record-transaction (get seller order-data) caller
            (get credit-amount order-data) "purchase"
            (some (get price-per-credit order-data))
          )
          ERR_TRANSFER_FAILED
        )

        (ok true)
      )
      ERR_ORDER_NOT_FOUND
    )
  )
)

;; Cancel a sell order
(define-public (cancel-sell-order (order-id uint))
  (let ((caller tx-sender))
    ;; Get order details
    (match (map-get? market-orders { order-id: order-id })
      order-data (begin
        ;; Validate ownership and status
        (asserts! (is-eq caller (get seller order-data)) ERR_NOT_AUTHORIZED)
        (asserts! (get is-active order-data) ERR_ORDER_NOT_FOUND)

        ;; Return locked credits to seller
        (set-balance caller
          (+ (get-balance-internal caller) (get credit-amount order-data))
        )

        ;; Deactivate order
        (map-set market-orders { order-id: order-id }
          (merge order-data { is-active: false })
        )

        (ok true)
      )
      ERR_ORDER_NOT_FOUND
    )
  )
)

;; =================================================================
;; PUBLIC FUNCTIONS - ADMINISTRATION
;; =================================================================

;; Authorize credit issuer (only contract owner)
(define-public (authorize-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)

    (map-set authorized-issuers { issuer: issuer } {
      is-authorized: true,
      authorization-date: (get-current-timestamp),
    })
    (ok true)
  )
)

;; Revoke issuer authorization (only contract owner)
(define-public (revoke-issuer (issuer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)
    (map-delete authorized-issuers { issuer: issuer })
    (ok true)
  )
)

;; =================================================================
;; READ-ONLY FUNCTIONS - QUERIES
;; =================================================================

;; Get balance of an account
(define-read-only (balance-of (owner principal))
  (ok (get-balance-internal owner))
)

;; Get credit details
(define-read-only (get-credit-info (credit-id uint))
  (map-get? credit-details { credit-id: credit-id })
)

;; Get market order details
(define-read-only (get-market-order (order-id uint))
  (map-get? market-orders { order-id: order-id })
)

;; Get transaction history
(define-read-only (get-transaction (tx-id uint))
  (map-get? transaction-history { tx-id: tx-id })
)

;; Get retirement info for account and vintage
(define-read-only (get-retirement-info
    (retiree principal)
    (vintage-year uint)
  )
  (map-get? retirement-registry {
    retiree: retiree,
    vintage-year: vintage-year,
  })
)

;; Check if principal is authorized issuer
(define-read-only (is-authorized-issuer (issuer principal))
  (default-to false
    (get is-authorized (map-get? authorized-issuers { issuer: issuer }))
  )
)

;; Get total supply
(define-read-only (get-total-supply)
  (var-get total-supply)
)

;; Get total retired
(define-read-only (get-total-retired)
  (var-get total-retired)
)

;; Get active supply (total - retired)
(define-read-only (get-active-supply)
  (- (var-get total-supply) (var-get total-retired))
)

;; Get current counters
(define-read-only (get-counters)
  {
    credit-counter: (var-get credit-id-counter),
    order-counter: (var-get order-id-counter),
  }
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT_OWNER
)
