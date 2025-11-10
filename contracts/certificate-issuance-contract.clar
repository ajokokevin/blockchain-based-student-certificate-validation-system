;; title: certificate-issuance-contract
;; version: 1.0.0
;; summary: Smart contract to issue digitally signed certificates stored immutably on the blockchain
;; description: Manages certificate lifecycle including issuance, revocation, and status tracking

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CERTIFICATE-EXISTS (err u101))
(define-constant ERR-CERTIFICATE-NOT-FOUND (err u102))
(define-constant ERR-ALREADY-REVOKED (err u103))
(define-constant ERR-INVALID-CERTIFICATE (err u104))
(define-constant ERR-INSTITUTION-NOT-REGISTERED (err u105))
(define-constant ERR-INVALID-EXPIRY (err u106))
(define-constant ERR-INSTITUTION-EXISTS (err u107))

;; Certificate status constants
(define-constant STATUS-ACTIVE u1)
(define-constant STATUS-REVOKED u2)
(define-constant STATUS-EXPIRED u3)

;; Data Variables
(define-data-var certificate-counter uint u0)
(define-data-var institution-counter uint u0)

;; Data Maps
;; Store certificate details
(define-map certificates
  { certificate-id: uint }
  {
    student: principal,
    institution-id: uint,
    degree-title: (string-ascii 256),
    certificate-hash: (buff 32),
    issue-date: uint,
    expiry-date: uint,
    status: uint,
    metadata: (string-ascii 512)
  }
)

;; Store institution details
(define-map institutions
  { institution-id: uint }
  {
    name: (string-ascii 128),
    admin: principal,
    registration-date: uint,
    is-active: bool
  }
)

;; Map institution principals to IDs
(define-map institution-principals
  { principal: principal }
  { institution-id: uint }
)

;; Track certificates by student
(define-map student-certificates
  { student: principal, index: uint }
  { certificate-id: uint }
)

(define-map student-certificate-count
  { student: principal }
  { count: uint }
)

;; Track certificates by institution
(define-map institution-certificates
  { institution-id: uint, index: uint }
  { certificate-id: uint }
)

(define-map institution-certificate-count
  { institution-id: uint }
  { count: uint }
)

;; Private Functions
(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-institution-admin (institution-id uint))
  (match (map-get? institutions { institution-id: institution-id })
    institution (is-eq tx-sender (get admin institution))
    false
  )
)

(define-private (get-institution-id-by-principal (admin principal))
  (map-get? institution-principals { principal: admin })
)

(define-private (is-certificate-expired (expiry-date uint))
  (> stacks-block-height expiry-date)
)

;; Read-Only Functions
(define-read-only (get-certificate (certificate-id uint))
  (map-get? certificates { certificate-id: certificate-id })
)

(define-read-only (get-institution (institution-id uint))
  (map-get? institutions { institution-id: institution-id })
)

(define-read-only (get-certificate-count)
  (var-get certificate-counter)
)

(define-read-only (get-institution-count)
  (var-get institution-counter)
)

(define-read-only (get-student-certificate-by-index (student principal) (index uint))
  (match (map-get? student-certificates { student: student, index: index })
    record (map-get? certificates { certificate-id: (get certificate-id record) })
    none
  )
)

(define-read-only (get-student-certificate-count (student principal))
  (default-to u0 (get count (map-get? student-certificate-count { student: student })))
)

(define-read-only (get-institution-certificate-by-index (institution-id uint) (index uint))
  (match (map-get? institution-certificates { institution-id: institution-id, index: index })
    record (map-get? certificates { certificate-id: (get certificate-id record) })
    none
  )
)

(define-read-only (get-institution-certificate-count (institution-id uint))
  (default-to u0 (get count (map-get? institution-certificate-count { institution-id: institution-id })))
)

(define-read-only (verify-certificate-authenticity (certificate-id uint) (certificate-hash (buff 32)))
  (match (map-get? certificates { certificate-id: certificate-id })
    certificate
      (ok (is-eq (get certificate-hash certificate) certificate-hash))
    ERR-CERTIFICATE-NOT-FOUND
  )
)

(define-read-only (get-certificate-status (certificate-id uint))
  (match (map-get? certificates { certificate-id: certificate-id })
    certificate
      (let ((current-status (get status certificate)))
        (if (is-eq current-status STATUS-ACTIVE)
          (if (is-certificate-expired (get expiry-date certificate))
            (ok STATUS-EXPIRED)
            (ok STATUS-ACTIVE)
          )
          (ok current-status)
        )
      )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

;; Public Functions
(define-public (register-institution (name (string-ascii 128)))
  (let
    (
      (new-id (+ (var-get institution-counter) u1))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (get-institution-id-by-principal tx-sender)) ERR-INSTITUTION-EXISTS)
    
    (map-set institutions
      { institution-id: new-id }
      {
        name: name,
        admin: tx-sender,
        registration-date: stacks-block-height,
        is-active: true
      }
    )
    
    (map-set institution-principals
      { principal: tx-sender }
      { institution-id: new-id }
    )
    
    (var-set institution-counter new-id)
    (ok new-id)
  )
)

(define-public (issue-certificate
  (student principal)
  (degree-title (string-ascii 256))
  (certificate-hash (buff 32))
  (expiry-date uint)
  (metadata (string-ascii 512))
)
  (let
    (
      (institution-data (get-institution-id-by-principal tx-sender))
      (new-cert-id (+ (var-get certificate-counter) u1))
    )
    ;; Verify institution is registered
    (asserts! (is-some institution-data) ERR-INSTITUTION-NOT-REGISTERED)
    
    (let
      (
        (institution-id (get institution-id (unwrap! institution-data ERR-INSTITUTION-NOT-REGISTERED)))
        (student-cert-count (get-student-certificate-count student))
        (inst-cert-count (get-institution-certificate-count institution-id))
      )
      ;; Verify expiry date is in the future
      (asserts! (> expiry-date stacks-block-height) ERR-INVALID-EXPIRY)
      
      ;; Create certificate
      (map-set certificates
        { certificate-id: new-cert-id }
        {
          student: student,
          institution-id: institution-id,
          degree-title: degree-title,
          certificate-hash: certificate-hash,
          issue-date: stacks-block-height,
          expiry-date: expiry-date,
          status: STATUS-ACTIVE,
          metadata: metadata
        }
      )
      
      ;; Update student certificate tracking
      (map-set student-certificates
        { student: student, index: student-cert-count }
        { certificate-id: new-cert-id }
      )
      (map-set student-certificate-count
        { student: student }
        { count: (+ student-cert-count u1) }
      )
      
      ;; Update institution certificate tracking
      (map-set institution-certificates
        { institution-id: institution-id, index: inst-cert-count }
        { certificate-id: new-cert-id }
      )
      (map-set institution-certificate-count
        { institution-id: institution-id }
        { count: (+ inst-cert-count u1) }
      )
      
      ;; Increment counter
      (var-set certificate-counter new-cert-id)
      (ok new-cert-id)
    )
  )
)

(define-public (revoke-certificate (certificate-id uint) (reason (string-ascii 256)))
  (match (map-get? certificates { certificate-id: certificate-id })
    certificate
      (begin
        ;; Only institution that issued can revoke
        (asserts! (is-institution-admin (get institution-id certificate)) ERR-NOT-AUTHORIZED)
        (asserts! (is-eq (get status certificate) STATUS-ACTIVE) ERR-ALREADY-REVOKED)
        
        ;; Update status to revoked
        (map-set certificates
          { certificate-id: certificate-id }
          (merge certificate { status: STATUS-REVOKED })
        )
        (ok true)
      )
    ERR-CERTIFICATE-NOT-FOUND
  )
)

(define-public (update-institution-status (institution-id uint) (is-active bool))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (match (map-get? institutions { institution-id: institution-id })
      institution
        (begin
          (map-set institutions
            { institution-id: institution-id }
            (merge institution { is-active: is-active })
          )
          (ok true)
        )
      ERR-INSTITUTION-NOT-REGISTERED
    )
  )
)

