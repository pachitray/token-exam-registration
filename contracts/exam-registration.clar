;; Token-Based Exam Registration System
;; A smart contract for managing examination registrations with token-based payments
;; Provides immutable proof of payment and registration records

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-insufficient-payment (err u103))
(define-constant err-exam-full (err u104))
(define-constant err-registration-closed (err u105))
(define-constant err-invalid-exam (err u106))
(define-constant err-unauthorized (err u107))
(define-constant err-already-exists (err u108))
(define-constant err-refund-failed (err u109))
(define-constant err-payment-failed (err u110))

;; Data Variables
(define-data-var exam-id-nonce uint u0)
(define-data-var registration-id-nonce uint u0)
(define-data-var total-revenue uint u0)

;; Data Maps

;; Exam session storage
(define-map exam-sessions
  { exam-id: uint }
  {
    exam-name: (string-ascii 100),
    exam-date: uint,
    registration-deadline: uint,
    exam-fee: uint,
    max-capacity: uint,
    current-registrations: uint,
    is-active: bool,
    created-by: principal,
    created-at: uint
  }
)

;; Registration records
(define-map registrations
  { registration-id: uint }
  {
    student: principal,
    exam-id: uint,
    payment-amount: uint,
    registration-date: uint,
    payment-tx-id: uint,
    status: (string-ascii 20),
    refund-amount: uint
  }
)

;; Student to exam mapping
(define-map student-exam-registrations
  { student: principal, exam-id: uint }
  { registration-id: uint, is-registered: bool }
)

;; Payment tracking
(define-map payment-records
  { payment-id: uint }
  {
    payer: principal,
    amount: uint,
    exam-id: uint,
    timestamp: uint,
    payment-type: (string-ascii 20)
  }
)

;; Student payment history
(define-map student-payments
  { student: principal, payment-index: uint }
  { payment-id: uint }
)

;; Track number of payments per student
(define-map student-payment-count
  { student: principal }
  { count: uint }
)

;; Track exam registrations list
(define-map exam-registration-list
  { exam-id: uint, registration-index: uint }
  { registration-id: uint }
)

;; Read-only functions

;; Get exam session details
(define-read-only (get-exam-session (exam-id uint))
  (map-get? exam-sessions { exam-id: exam-id })
)

;; Get registration details
(define-read-only (get-registration (registration-id uint))
  (map-get? registrations { registration-id: registration-id })
)

;; Check if student is registered for exam
(define-read-only (is-student-registered (student principal) (exam-id uint))
  (match (map-get? student-exam-registrations { student: student, exam-id: exam-id })
    record (get is-registered record)
    false
  )
)

;; Get student's registration for specific exam
(define-read-only (get-student-exam-registration (student principal) (exam-id uint))
  (map-get? student-exam-registrations { student: student, exam-id: exam-id })
)

;; Get payment record
(define-read-only (get-payment-record (payment-id uint))
  (map-get? payment-records { payment-id: payment-id })
)

;; Get student payment count
(define-read-only (get-student-payment-count (student principal))
  (default-to { count: u0 }
    (map-get? student-payment-count { student: student })
  )
)

;; Get current exam ID nonce
(define-read-only (get-exam-id-nonce)
  (var-get exam-id-nonce)
)

;; Get current registration ID nonce
(define-read-only (get-registration-id-nonce)
  (var-get registration-id-nonce)
)

;; Get total revenue
(define-read-only (get-total-revenue)
  (var-get total-revenue)
)

;; Check if exam is accepting registrations
(define-read-only (is-exam-open (exam-id uint))
  (match (map-get? exam-sessions { exam-id: exam-id })
    exam-data
      (and
        (get is-active exam-data)
        (< (get current-registrations exam-data) (get max-capacity exam-data))
      )
    false
  )
)

;; Get available seats for exam
(define-read-only (get-available-seats (exam-id uint))
  (match (map-get? exam-sessions { exam-id: exam-id })
    exam-data
      (ok (- (get max-capacity exam-data) (get current-registrations exam-data)))
    err-not-found
  )
)

;; Public functions

;; Create a new exam session (owner only)
(define-public (create-exam-session
  (exam-name (string-ascii 100))
  (exam-date uint)
  (registration-deadline uint)
  (exam-fee uint)
  (max-capacity uint)
)
  (let
    (
      (new-exam-id (+ (var-get exam-id-nonce) u1))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> max-capacity u0) err-invalid-exam)
    (asserts! (> exam-fee u0) err-invalid-exam)
    
    (map-set exam-sessions
      { exam-id: new-exam-id }
      {
        exam-name: exam-name,
        exam-date: exam-date,
        registration-deadline: registration-deadline,
        exam-fee: exam-fee,
        max-capacity: max-capacity,
        current-registrations: u0,
        is-active: true,
        created-by: tx-sender,
        created-at: stacks-block-height
      }
    )
    
    (var-set exam-id-nonce new-exam-id)
    (ok new-exam-id)
  )
)

;; Register for an exam with payment
(define-public (register-for-exam (exam-id uint) (payment-amount uint))
  (let
    (
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
      (new-registration-id (+ (var-get registration-id-nonce) u1))
      (payment-id new-registration-id)
      (student-payment-idx (get count (get-student-payment-count tx-sender)))
    )
    ;; Validate registration eligibility
    (asserts! (get is-active exam-data) err-registration-closed)
    (asserts! (<= stacks-block-height (get registration-deadline exam-data)) err-registration-closed)
    (asserts! (< (get current-registrations exam-data) (get max-capacity exam-data)) err-exam-full)
    (asserts! (not (is-student-registered tx-sender exam-id)) err-already-registered)
    (asserts! (>= payment-amount (get exam-fee exam-data)) err-insufficient-payment)
    
    ;; Record payment
    (map-set payment-records
      { payment-id: payment-id }
      {
        payer: tx-sender,
        amount: payment-amount,
        exam-id: exam-id,
        timestamp: stacks-block-height,
        payment-type: "registration"
      }
    )
    
    ;; Create registration record
    (map-set registrations
      { registration-id: new-registration-id }
      {
        student: tx-sender,
        exam-id: exam-id,
        payment-amount: payment-amount,
        registration-date: stacks-block-height,
        payment-tx-id: payment-id,
        status: "confirmed",
        refund-amount: u0
      }
    )
    
    ;; Link student to exam
    (map-set student-exam-registrations
      { student: tx-sender, exam-id: exam-id }
      { registration-id: new-registration-id, is-registered: true }
    )
    
    ;; Update student payment tracking
    (map-set student-payments
      { student: tx-sender, payment-index: student-payment-idx }
      { payment-id: payment-id }
    )
    
    (map-set student-payment-count
      { student: tx-sender }
      { count: (+ student-payment-idx u1) }
    )
    
    ;; Update exam registration count
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { current-registrations: (+ (get current-registrations exam-data) u1) })
    )
    
    ;; Update exam registration list
    (map-set exam-registration-list
      { exam-id: exam-id, registration-index: (get current-registrations exam-data) }
      { registration-id: new-registration-id }
    )
    
    ;; Update total revenue
    (var-set total-revenue (+ (var-get total-revenue) payment-amount))
    (var-set registration-id-nonce new-registration-id)
    
    (ok new-registration-id)
  )
)

;; Cancel registration and process refund (owner only)
(define-public (cancel-registration (registration-id uint) (refund-amount uint))
  (let
    (
      (registration-data (unwrap! (map-get? registrations { registration-id: registration-id }) err-not-found))
      (exam-id (get exam-id registration-data))
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
      (student (get student registration-data))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status registration-data) "confirmed") err-invalid-exam)
    (asserts! (<= refund-amount (get payment-amount registration-data)) err-refund-failed)
    
    ;; Update registration status
    (map-set registrations
      { registration-id: registration-id }
      (merge registration-data {
        status: "cancelled",
        refund-amount: refund-amount
      })
    )
    
    ;; Update student-exam mapping
    (map-set student-exam-registrations
      { student: student, exam-id: exam-id }
      { registration-id: registration-id, is-registered: false }
    )
    
    ;; Decrease exam registration count
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { current-registrations: (- (get current-registrations exam-data) u1) })
    )
    
    ;; Adjust revenue
    (var-set total-revenue (- (var-get total-revenue) refund-amount))
    
    (ok true)
  )
)

;; Deactivate exam session (owner only)
(define-public (deactivate-exam (exam-id uint))
  (let
    (
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { is-active: false })
    )
    
    (ok true)
  )
)

;; Reactivate exam session (owner only)
(define-public (reactivate-exam (exam-id uint))
  (let
    (
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { is-active: true })
    )
    
    (ok true)
  )
)

;; Update exam capacity (owner only)
(define-public (update-exam-capacity (exam-id uint) (new-capacity uint))
  (let
    (
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= new-capacity (get current-registrations exam-data)) err-invalid-exam)
    
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { max-capacity: new-capacity })
    )
    
    (ok true)
  )
)

;; Update exam fee (owner only)
(define-public (update-exam-fee (exam-id uint) (new-fee uint))
  (let
    (
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-fee u0) err-invalid-exam)
    
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { exam-fee: new-fee })
    )
    
    (ok true)
  )
)

;; Update registration deadline (owner only)
(define-public (update-registration-deadline (exam-id uint) (new-deadline uint))
  (let
    (
      (exam-data (unwrap! (map-get? exam-sessions { exam-id: exam-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set exam-sessions
      { exam-id: exam-id }
      (merge exam-data { registration-deadline: new-deadline })
    )
    
    (ok true)
  )
)

;; Verify student registration status
(define-public (verify-registration (student principal) (exam-id uint))
  (let
    (
      (registration-info (unwrap! (map-get? student-exam-registrations { student: student, exam-id: exam-id }) err-not-found))
      (registration-data (unwrap! (map-get? registrations { registration-id: (get registration-id registration-info) }) err-not-found))
    )
    (ok {
      is-registered: (get is-registered registration-info),
      status: (get status registration-data),
      payment-amount: (get payment-amount registration-data),
      registration-date: (get registration-date registration-data)
    })
  )
)

;; title: exam-registration
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

