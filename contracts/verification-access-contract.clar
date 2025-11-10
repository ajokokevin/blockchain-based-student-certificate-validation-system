;; title: verification-access-contract
;; version: 1.0.0
;; summary: Smart contract that grants access for employers or third parties to verify certificate authenticity
;; description: Manages verification permissions, access control, and audit trail for certificate verifications

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-ACCESS-NOT-FOUND (err u201))
(define-constant ERR-ACCESS-EXPIRED (err u202))
(define-constant ERR-VERIFIER-NOT-REGISTERED (err u203))
(define-constant ERR-ALREADY-HAS-ACCESS (err u204))
(define-constant ERR-INVALID-DURATION (err u205))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u206))
(define-constant ERR-VERIFIER-EXISTS (err u207))
(define-constant ERR-INVALID-ROLE (err u208))

;; Access level constants
(define-constant ACCESS-BASIC u1)
(define-constant ACCESS-STANDARD u2)
(define-constant ACCESS-PREMIUM u3)

;; Verifier role constants
(define-constant ROLE-EMPLOYER u1)
(define-constant ROLE-INSTITUTION u2)
(define-constant ROLE-GOVERNMENT u3)
(define-constant ROLE-OTHER u4)

;; Data Variables
(define-data-var verifier-counter uint u0)
(define-data-var verification-counter uint u0)
(define-data-var verification-fee uint u1000000) ;; 1 STX in microSTX

;; Data Maps
;; Store verifier registration details
(define-map verifiers
  { verifier-id: uint }
  {
    principal: principal,
    organization-name: (string-ascii 128),
    role: uint,
    registration-date: uint,
    is-active: bool
  }
)

;; Map verifier principals to IDs
(define-map verifier-principals
  { principal: principal }
  { verifier-id: uint }
)

;; Store access grants
(define-map access-grants
  { verifier-id: uint }
  {
    access-level: uint,
    granted-at: uint,
    expires-at: uint,
    granted-by: principal,
    is-active: bool
  }
)

;; Store verification records for audit trail
(define-map verification-logs
  { verification-id: uint }
  {
    verifier-id: uint,
    certificate-id: uint,
    verification-date: uint,
    result: bool,
    notes: (string-ascii 256)
  }
)

;; Track verifications by verifier
(define-map verifier-verification-count
  { verifier-id: uint }
  { count: uint }
)

;; Track verifications by certificate
(define-map certificate-verification-count
  { certificate-id: uint }
  { count: uint }
)

;; Store access requests
(define-map access-requests
  { verifier-id: uint }
  {
    requested-at: uint,
    requested-level: uint,
    requested-duration: uint,
    status: (string-ascii 32)
  }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-verifier-id-by-principal (principal principal))
  (map-get? verifier-principals { principal: principal })
)

(define-private (has-valid-access (verifier-id uint))
  (match (map-get? access-grants { verifier-id: verifier-id })
    access
      (and
        (get is-active access)
        (< stacks-block-height (get expires-at access))
      )
    false
  )
)

(define-private (is-access-expired (expires-at uint))
  (>= stacks-block-height expires-at)
)

(define-private (calculate-verification-cost (access-level uint))
  (if (is-eq access-level ACCESS-PREMIUM)
    u0
    (if (is-eq access-level ACCESS-STANDARD)
      (/ (var-get verification-fee) u2)
      (var-get verification-fee)
    )
  )
)

;; Read-Only Functions
(define-read-only (get-verifier (verifier-id uint))
  (map-get? verifiers { verifier-id: verifier-id })
)

(define-read-only (get-verifier-by-principal (principal principal))
  (match (get-verifier-id-by-principal principal)
    record (map-get? verifiers { verifier-id: (get verifier-id record) })
    none
  )
)

(define-read-only (get-access-grant (verifier-id uint))
  (map-get? access-grants { verifier-id: verifier-id })
)

(define-read-only (get-verification-log (verification-id uint))
  (map-get? verification-logs { verification-id: verification-id })
)

(define-read-only (get-verifier-count)
  (var-get verifier-counter)
)

(define-read-only (get-verification-count)
  (var-get verification-counter)
)

(define-read-only (get-verification-fee)
  (var-get verification-fee)
)

(define-read-only (check-access-status (verifier-id uint))
  (match (map-get? access-grants { verifier-id: verifier-id })
    access
      (if (has-valid-access verifier-id)
        (ok {
          has-access: true,
          access-level: (get access-level access),
          expires-at: (get expires-at access),
          blocks-remaining: (- (get expires-at access) stacks-block-height)
        })
        (ok {
          has-access: false,
          access-level: u0,
          expires-at: u0,
          blocks-remaining: u0
        })
      )
    (ok {
      has-access: false,
      access-level: u0,
      expires-at: u0,
      blocks-remaining: u0
    })
  )
)

(define-read-only (get-verifier-verification-count (verifier-id uint))
  (default-to u0 (get count (map-get? verifier-verification-count { verifier-id: verifier-id })))
)

(define-read-only (get-certificate-verification-count (certificate-id uint))
  (default-to u0 (get count (map-get? certificate-verification-count { certificate-id: certificate-id })))
)

(define-read-only (get-access-request (verifier-id uint))
  (map-get? access-requests { verifier-id: verifier-id })
)

;; Public Functions
(define-public (register-verifier (organization-name (string-ascii 128)) (role uint))
  (let
    (
      (new-id (+ (var-get verifier-counter) u1))
    )
    ;; Validate role
    (asserts! (<= role ROLE-OTHER) ERR-INVALID-ROLE)
    (asserts! (>= role ROLE-EMPLOYER) ERR-INVALID-ROLE)
    
    ;; Check if verifier already exists
    (asserts! (is-none (get-verifier-id-by-principal tx-sender)) ERR-VERIFIER-EXISTS)
    
    ;; Create verifier record
    (map-set verifiers
      { verifier-id: new-id }
      {
        principal: tx-sender,
        organization-name: organization-name,
        role: role,
        registration-date: stacks-block-height,
        is-active: true
      }
    )
    
    ;; Map principal to verifier ID
    (map-set verifier-principals
      { principal: tx-sender }
      { verifier-id: new-id }
    )
    
    (var-set verifier-counter new-id)
    (ok new-id)
  )
)

(define-public (request-access (access-level uint) (duration uint))
  (let
    (
      (verifier-data (get-verifier-id-by-principal tx-sender))
    )
    (asserts! (is-some verifier-data) ERR-VERIFIER-NOT-REGISTERED)
    (asserts! (> duration u0) ERR-INVALID-DURATION)
    
    (let
      (
        (verifier-id (get verifier-id (unwrap! verifier-data ERR-VERIFIER-NOT-REGISTERED)))
      )
      ;; Create access request
      (map-set access-requests
        { verifier-id: verifier-id }
        {
          requested-at: stacks-block-height,
          requested-level: access-level,
          requested-duration: duration,
          status: "pending"
        }
      )
      (ok true)
    )
  )
)

(define-public (grant-access (verifier-id uint) (access-level uint) (duration uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-some (map-get? verifiers { verifier-id: verifier-id })) ERR-VERIFIER-NOT-REGISTERED)
    (asserts! (> duration u0) ERR-INVALID-DURATION)
    
    (let
      (
        (expires-at (+ stacks-block-height duration))
      )
      ;; Grant or update access
      (map-set access-grants
        { verifier-id: verifier-id }
        {
          access-level: access-level,
          granted-at: stacks-block-height,
          expires-at: expires-at,
          granted-by: tx-sender,
          is-active: true
        }
      )
      
      ;; Update access request status if exists
      (match (map-get? access-requests { verifier-id: verifier-id })
        request
          (map-set access-requests
            { verifier-id: verifier-id }
            (merge request { status: "approved" })
          )
        true
      )
      
      (ok true)
    )
  )
)

(define-public (revoke-access (verifier-id uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    
    (match (map-get? access-grants { verifier-id: verifier-id })
      access
        (begin
          (map-set access-grants
            { verifier-id: verifier-id }
            (merge access { is-active: false })
          )
          (ok true)
        )
      ERR-ACCESS-NOT-FOUND
    )
  )
)

(define-public (verify-certificate (certificate-id uint) (notes (string-ascii 256)))
  (let
    (
      (verifier-data (get-verifier-id-by-principal tx-sender))
      (new-verification-id (+ (var-get verification-counter) u1))
    )
    (asserts! (is-some verifier-data) ERR-VERIFIER-NOT-REGISTERED)
    
    (let
      (
        (verifier-id (get verifier-id (unwrap! verifier-data ERR-VERIFIER-NOT-REGISTERED)))
      )
      ;; Check if verifier has valid access
      (asserts! (has-valid-access verifier-id) ERR-ACCESS-EXPIRED)
      
      (let
        (
          (verifier-count (get-verifier-verification-count verifier-id))
          (cert-count (get-certificate-verification-count certificate-id))
        )
        ;; Log verification
        (map-set verification-logs
          { verification-id: new-verification-id }
          {
            verifier-id: verifier-id,
            certificate-id: certificate-id,
            verification-date: stacks-block-height,
            result: true,
            notes: notes
          }
        )
        
        ;; Update counters
        (map-set verifier-verification-count
          { verifier-id: verifier-id }
          { count: (+ verifier-count u1) }
        )
        
        (map-set certificate-verification-count
          { certificate-id: certificate-id }
          { count: (+ cert-count u1) }
        )
        
        (var-set verification-counter new-verification-id)
        (ok new-verification-id)
      )
    )
  )
)

(define-public (update-verification-fee (new-fee uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (var-set verification-fee new-fee)
    (ok true)
  )
)

(define-public (update-verifier-status (verifier-id uint) (is-active bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    
    (match (map-get? verifiers { verifier-id: verifier-id })
      verifier
        (begin
          (map-set verifiers
            { verifier-id: verifier-id }
            (merge verifier { is-active: is-active })
          )
          (ok true)
        )
      ERR-VERIFIER-NOT-REGISTERED
    )
  )
)

(define-public (extend-access (verifier-id uint) (additional-duration uint))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> additional-duration u0) ERR-INVALID-DURATION)
    
    (match (map-get? access-grants { verifier-id: verifier-id })
      access
        (begin
          (map-set access-grants
            { verifier-id: verifier-id }
            (merge access { expires-at: (+ (get expires-at access) additional-duration) })
          )
          (ok true)
        )
      ERR-ACCESS-NOT-FOUND
    )
  )
)

