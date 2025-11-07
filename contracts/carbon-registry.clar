;; carbon-registry.clar
;; A comprehensive smart contract for tracking and managing carbon emissions
;; This contract allows organizations to register, record emissions, and manage verification

;; =================================================================
;; CONSTANTS
;; =================================================================

;; Error codes
(define-constant ERR_NOT_AUTHORIZED (err u100))
(define-constant ERR_ALREADY_REGISTERED (err u101))
(define-constant ERR_ORG_NOT_FOUND (err u102))
(define-constant ERR_INVALID_EMISSION (err u103))
(define-constant ERR_EMISSION_NOT_FOUND (err u104))
(define-constant ERR_ALREADY_VERIFIED (err u105))
(define-constant ERR_INVALID_INPUT (err u106))
(define-constant ERR_OFFSET_EXCEEDS_EMISSIONS (err u107))
(define-constant ERR_INVALID_OFFSET_AMOUNT (err u108))

;; Contract owner - the entity responsible for verification and administration
(define-constant CONTRACT_OWNER tx-sender)

;; Maximum emissions that can be recorded in a single transaction (in tons CO2)
(define-constant MAX_SINGLE_EMISSION u100000)

;; =================================================================
;; DATA MAPS AND VARIABLES
;; =================================================================

;; Global counters for ID generation
(define-data-var organization-id-counter uint u0)
(define-data-var emission-id-counter uint u0)

;; Organization registry - maps organization ID to organization details
(define-map organizations
  { org-id: uint }
  {
    name: (string-ascii 100),
    industry: (string-ascii 50),
    address: principal,
    registration-date: uint,
    total-emissions: uint,
    is-verified: bool,
    verification-date: (optional uint),
  }
)

;; Emission records - maps emission ID to emission details
(define-map emission-records
  { emission-id: uint }
  {
    org-id: uint,
    amount: uint, ;; in tons of CO2 equivalent
    timestamp: uint,
    description: (string-ascii 200),
    emission-type: (string-ascii 30), ;; e.g., "scope1", "scope2", "scope3"
    is-verified: bool,
    verifier: (optional principal),
    verification-date: (optional uint),
  }
)

;; Organization lookup by principal - maps principal to organization ID
(define-map org-principal-lookup
  { address: principal }
  { org-id: uint }
)

;; Organization emissions totals by year
(define-map yearly-emissions
  {
    org-id: uint,
    year: uint,
  }
  {
    total-amount: uint,
    record-count: uint,
  }
)

;; Verifier registry - authorized entities that can verify emissions
(define-map authorized-verifiers
  { verifier: principal }
  {
    is-authorized: bool,
    authorization-date: uint,
  }
)

(define-map emission-offsets
  { org-id: uint }
  {
    total-offsets: uint,
    offset-count: uint,
    last-offset-date: uint,
    net-emissions: uint,
  }
)

(define-map offset-records
  { offset-id: uint }
  {
    org-id: uint,
    offset-amount: uint,
    timestamp: uint,
    credit-source: (string-ascii 100),
    description: (string-ascii 200),
  }
)

(define-data-var offset-id-counter uint u0)

;; =================================================================
;; PRIVATE FUNCTIONS
;; =================================================================

;; Get the current block height as a timestamp proxy
(define-private (get-current-timestamp)
  stacks-block-height
)

;; Extract year from timestamp (simplified - using block height ranges)
(define-private (get-year-from-timestamp (timestamp uint))
  ;; Simplified year calculation - in reality you'd use actual timestamp conversion
  (+ u2024 (/ timestamp u52560))
  ;; Approximate blocks per year
)

;; Validate emission amount
(define-private (is-valid-emission-amount (amount uint))
  (and (> amount u0) (<= amount MAX_SINGLE_EMISSION))
)

;; Update organization total emissions
(define-private (update-org-total-emissions
    (org-id uint)
    (additional-amount uint)
  )
  (match (map-get? organizations { org-id: org-id })
    org-data (begin
      (map-set organizations { org-id: org-id }
        (merge org-data { total-emissions: (+ (get total-emissions org-data) additional-amount) })
      )
      (ok true)
    )
    (err u404)
  )
)

;; Update yearly emissions totals
(define-private (update-yearly-totals
    (org-id uint)
    (amount uint)
    (timestamp uint)
  )
  (let ((year (get-year-from-timestamp timestamp)))
    (match (map-get? yearly-emissions {
      org-id: org-id,
      year: year,
    })
      existing-data (map-set yearly-emissions {
        org-id: org-id,
        year: year,
      } {
        total-amount: (+ (get total-amount existing-data) amount),
        record-count: (+ (get record-count existing-data) u1),
      })
      (map-set yearly-emissions {
        org-id: org-id,
        year: year,
      } {
        total-amount: amount,
        record-count: u1,
      })
    )
    (ok true)
  )
)

(define-private (calculate-net-emissions (org-id uint))
  (match (map-get? organizations { org-id: org-id })
    org-data (let (
        (total-emissions (get total-emissions org-data))
        (offset-data (map-get? emission-offsets { org-id: org-id }))
        (total-offsets (default-to u0 (get total-offsets offset-data)))
      )
      (if (>= total-offsets total-emissions)
        u0
        (- total-emissions total-offsets)
      )
    )
    u0
  )
)

;; =================================================================
;; PUBLIC FUNCTIONS - ORGANIZATION MANAGEMENT
;; =================================================================

;; Register a new organization
(define-public (register-organization
    (name (string-ascii 100))
    (industry (string-ascii 50))
  )
  (let (
      (new-org-id (+ (var-get organization-id-counter) u1))
      (caller tx-sender)
      (current-time (get-current-timestamp))
    )
    ;; Check if organization name is not empty
    (asserts! (> (len name) u0) ERR_INVALID_INPUT)
    (asserts! (> (len industry) u0) ERR_INVALID_INPUT)

    ;; Check if caller is not already registered
    (asserts! (is-none (map-get? org-principal-lookup { address: caller }))
      ERR_ALREADY_REGISTERED
    )

    ;; Create new organization record
    (map-set organizations { org-id: new-org-id } {
      name: name,
      industry: industry,
      address: caller,
      registration-date: current-time,
      total-emissions: u0,
      is-verified: false,
      verification-date: none,
    })

    ;; Create principal lookup entry
    (map-set org-principal-lookup { address: caller } { org-id: new-org-id })

    ;; Update counter
    (var-set organization-id-counter new-org-id)

    (ok new-org-id)
  )
)

;; Verify an organization (only contract owner or authorized verifiers)
(define-public (verify-organization (org-id uint))
  (let (
      (caller tx-sender)
      (current-time (get-current-timestamp))
    )
    ;; Check authorization
    (asserts!
      (or
        (is-eq caller CONTRACT_OWNER)
        (default-to false
          (get is-authorized (map-get? authorized-verifiers { verifier: caller }))
        )
      )
      ERR_NOT_AUTHORIZED
    )

    ;; Check if organization exists
    (match (map-get? organizations { org-id: org-id })
      org-data (begin
        ;; Check if not already verified
        (asserts! (not (get is-verified org-data)) ERR_ALREADY_VERIFIED)

        ;; Update organization with verification
        (map-set organizations { org-id: org-id }
          (merge org-data {
            is-verified: true,
            verification-date: (some current-time),
          })
        )
        (ok true)
      )
      ERR_ORG_NOT_FOUND
    )
  )
)

;; =================================================================
;; PUBLIC FUNCTIONS - EMISSION RECORDING
;; =================================================================

;; Record carbon emissions for an organization
(define-public (record-emission
    (amount uint)
    (description (string-ascii 200))
    (emission-type (string-ascii 30))
  )
  (let (
      (caller tx-sender)
      (current-time (get-current-timestamp))
      (new-emission-id (+ (var-get emission-id-counter) u1))
    )
    ;; Validate emission amount
    (asserts! (is-valid-emission-amount amount) ERR_INVALID_EMISSION)

    ;; Get caller's organization ID
    (match (map-get? org-principal-lookup { address: caller })
      lookup-data (let ((org-id (get org-id lookup-data)))
        ;; Verify organization exists
        (asserts! (is-some (map-get? organizations { org-id: org-id }))
          ERR_ORG_NOT_FOUND
        )

        ;; Create emission record
        (map-set emission-records { emission-id: new-emission-id } {
          org-id: org-id,
          amount: amount,
          timestamp: current-time,
          description: description,
          emission-type: emission-type,
          is-verified: false,
          verifier: none,
          verification-date: none,
        })

        ;; Update organization total emissions
        (unwrap! (update-org-total-emissions org-id amount) ERR_INVALID_EMISSION)

        ;; Update yearly totals
        (unwrap! (update-yearly-totals org-id amount current-time)
          ERR_INVALID_EMISSION
        )

        ;; Update emission counter
        (var-set emission-id-counter new-emission-id)

        (ok new-emission-id)
      )
      ERR_ORG_NOT_FOUND
    )
  )
)

;; Verify an emission record (only authorized verifiers)
(define-public (verify-emission (emission-id uint))
  (let (
      (caller tx-sender)
      (current-time (get-current-timestamp))
    )
    ;; Check authorization
    (asserts!
      (or
        (is-eq caller CONTRACT_OWNER)
        (default-to false
          (get is-authorized (map-get? authorized-verifiers { verifier: caller }))
        )
      )
      ERR_NOT_AUTHORIZED
    )

    ;; Check if emission exists
    (match (map-get? emission-records { emission-id: emission-id })
      emission-data (begin
        ;; Check if not already verified
        (asserts! (not (get is-verified emission-data)) ERR_ALREADY_VERIFIED)

        ;; Update emission with verification
        (map-set emission-records { emission-id: emission-id }
          (merge emission-data {
            is-verified: true,
            verifier: (some caller),
            verification-date: (some current-time),
          })
        )
        (ok true)
      )
      ERR_EMISSION_NOT_FOUND
    )
  )
)

;; =================================================================
;; PUBLIC FUNCTIONS - VERIFIER MANAGEMENT
;; =================================================================

;; Authorize a verifier (only contract owner)
(define-public (authorize-verifier (verifier principal))
  (begin
    ;; Only contract owner can authorize verifiers
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)

    ;; Add verifier to registry
    (map-set authorized-verifiers { verifier: verifier } {
      is-authorized: true,
      authorization-date: (get-current-timestamp),
    })
    (ok true)
  )
)

;; Remove verifier authorization (only contract owner)
(define-public (revoke-verifier (verifier principal))
  (begin
    ;; Only contract owner can revoke authorization
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_NOT_AUTHORIZED)

    ;; Remove verifier from registry
    (map-delete authorized-verifiers { verifier: verifier })
    (ok true)
  )
)

(define-public (record-emission-offset
    (offset-amount uint)
    (credit-source (string-ascii 100))
    (description (string-ascii 200))
  )
  (let (
      (caller tx-sender)
      (current-time (get-current-timestamp))
      (new-offset-id (+ (var-get offset-id-counter) u1))
    )
    (asserts! (> offset-amount u0) ERR_INVALID_OFFSET_AMOUNT)
    (asserts! (> (len credit-source) u0) ERR_INVALID_INPUT)
    (asserts! (> (len description) u0) ERR_INVALID_INPUT)

    (match (map-get? org-principal-lookup { address: caller })
      lookup-data (let (
          (org-id (get org-id lookup-data))
          (org-data (unwrap! (map-get? organizations { org-id: org-id }) ERR_ORG_NOT_FOUND))
          (total-emissions (get total-emissions org-data))
        )
        (asserts! (is-some (map-get? organizations { org-id: org-id }))
          ERR_ORG_NOT_FOUND
        )

        (let (
            (current-offset-data (map-get? emission-offsets { org-id: org-id }))
            (current-total-offsets (default-to u0 (get total-offsets current-offset-data)))
            (new-total-offsets (+ current-total-offsets offset-amount))
          )
          (asserts! (<= new-total-offsets (* total-emissions u2))
            ERR_OFFSET_EXCEEDS_EMISSIONS
          )

          (map-set offset-records { offset-id: new-offset-id } {
            org-id: org-id,
            offset-amount: offset-amount,
            timestamp: current-time,
            credit-source: credit-source,
            description: description,
          })

          (match current-offset-data
            existing-data (map-set emission-offsets { org-id: org-id } {
              total-offsets: new-total-offsets,
              offset-count: (+ (get offset-count existing-data) u1),
              last-offset-date: current-time,
              net-emissions: (calculate-net-emissions org-id),
            })
            (map-set emission-offsets { org-id: org-id } {
              total-offsets: offset-amount,
              offset-count: u1,
              last-offset-date: current-time,
              net-emissions: (calculate-net-emissions org-id),
            })
          )

          (var-set offset-id-counter new-offset-id)
          (ok new-offset-id)
        )
      )
      ERR_ORG_NOT_FOUND
    )
  )
)

;; =================================================================
;; READ-ONLY FUNCTIONS - DATA QUERIES
;; =================================================================

;; Get organization details
(define-read-only (get-organization (org-id uint))
  (map-get? organizations { org-id: org-id })
)

;; Get organization ID by principal
(define-read-only (get-organization-id (address principal))
  (map-get? org-principal-lookup { address: address })
)

;; Get emission record
(define-read-only (get-emission-record (emission-id uint))
  (map-get? emission-records { emission-id: emission-id })
)

;; Get yearly emissions for an organization
(define-read-only (get-yearly-emissions
    (org-id uint)
    (year uint)
  )
  (map-get? yearly-emissions {
    org-id: org-id,
    year: year,
  })
)

;; Check if address is authorized verifier
(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false
    (get is-authorized (map-get? authorized-verifiers { verifier: verifier }))
  )
)

;; Get current organization counter
(define-read-only (get-organization-counter)
  (var-get organization-id-counter)
)

;; Get current emission counter
(define-read-only (get-emission-counter)
  (var-get emission-id-counter)
)

;; Get contract owner
(define-read-only (get-contract-owner)
  CONTRACT_OWNER
)

(define-read-only (get-emission-offsets (org-id uint))
  (map-get? emission-offsets { org-id: org-id })
)

(define-read-only (get-offset-record (offset-id uint))
  (map-get? offset-records { offset-id: offset-id })
)

(define-read-only (get-carbon-neutrality-status (org-id uint))
  (match (map-get? organizations { org-id: org-id })
    org-data (let (
        (total-emissions (get total-emissions org-data))
        (offset-data (map-get? emission-offsets { org-id: org-id }))
        (total-offsets (default-to u0 (get total-offsets offset-data)))
        (net-emissions (default-to total-emissions (get net-emissions offset-data)))
      )
      (ok {
        total-emissions: total-emissions,
        total-offsets: total-offsets,
        net-emissions: net-emissions,
        is-carbon-neutral: (>= total-offsets total-emissions),
        offset-percentage: (if (> total-emissions u0)
          (/ (* total-offsets u100) total-emissions)
          u0
        ),
      })
    )
    ERR_ORG_NOT_FOUND
  )
)

(define-read-only (get-offset-counter)
  (var-get offset-id-counter)
)
