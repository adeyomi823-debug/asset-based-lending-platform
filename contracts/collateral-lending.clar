;; Asset-Based Lending Platform Contract
;; Provides secured lending with collateral management, monitoring, and default recovery

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-collateral (err u103))
(define-constant err-loan-not-active (err u104))
(define-constant err-payment-overdue (err u105))
(define-constant err-invalid-amount (err u106))

;; Data Maps
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    principal-amount: uint,
    interest-rate: uint,
    collateral-value: uint,
    collateral-type: (string-ascii 50),
    loan-to-value: uint,
    created-at: uint,
    due-date: uint,
    status: (string-ascii 20),
    outstanding-balance: uint
  }
)

(define-map collateral-assets
  { asset-id: uint }
  {
    loan-id: uint,
    asset-type: (string-ascii 50),
    estimated-value: uint,
    valuation-date: uint,
    condition: (string-ascii 30),
    location: (string-ascii 100)
  }
)

(define-map payment-history
  { loan-id: uint, payment-id: uint }
  {
    amount: uint,
    payment-date: uint,
    payment-type: (string-ascii 20),
    remaining-balance: uint
  }
)

(define-map default-records
  { loan-id: uint }
  {
    default-date: uint,
    outstanding-amount: uint,
    recovery-status: (string-ascii 30),
    recovery-amount: uint,
    liquidation-proceeds: uint
  }
)

;; Data Variables
(define-data-var next-loan-id uint u1)
(define-data-var next-asset-id uint u1)
(define-data-var next-payment-id uint u1)
(define-data-var total-loans-issued uint u0)
(define-data-var total-defaults uint u0)
(define-data-var platform-balance uint u0)

;; Loan Origination Functions
(define-public (create-loan (borrower principal) (principal-amount uint) (interest-rate uint) 
                           (collateral-value uint) (collateral-type (string-ascii 50)) (loan-term uint))
  (let ((loan-id (var-get next-loan-id))
        (loan-to-value (/ (* principal-amount u10000) collateral-value))
        (due-date (+ stacks-block-height loan-term)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> principal-amount u0) err-invalid-amount)
    (asserts! (> collateral-value u0) err-invalid-amount)
    (asserts! (<= loan-to-value u8000) err-insufficient-collateral)
    
    (map-set loans
      { loan-id: loan-id }
      {
        borrower: borrower,
        principal-amount: principal-amount,
        interest-rate: interest-rate,
        collateral-value: collateral-value,
        collateral-type: collateral-type,
        loan-to-value: loan-to-value,
        created-at: stacks-block-height,
        due-date: due-date,
        status: "active",
        outstanding-balance: principal-amount
      }
    )
    
    (var-set next-loan-id (+ loan-id u1))
    (var-set total-loans-issued (+ (var-get total-loans-issued) u1))
    (ok loan-id)
  )
)

;; Collateral Management Functions
(define-public (register-collateral (loan-id uint) (asset-type (string-ascii 50)) 
                                   (estimated-value uint) (condition (string-ascii 30)) 
                                   (location (string-ascii 100)))
  (let ((asset-id (var-get next-asset-id)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-some (map-get? loans { loan-id: loan-id })) err-not-found)
    
    (map-set collateral-assets
      { asset-id: asset-id }
      {
        loan-id: loan-id,
        asset-type: asset-type,
        estimated-value: estimated-value,
        valuation-date: stacks-block-height,
        condition: condition,
        location: location
      }
    )
    
    (var-set next-asset-id (+ asset-id u1))
    (ok asset-id)
  )
)

(define-public (update-collateral-value (asset-id uint) (new-value uint))
  (let ((asset-data (unwrap! (map-get? collateral-assets { asset-id: asset-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set collateral-assets
      { asset-id: asset-id }
      (merge asset-data { 
        estimated-value: new-value,
        valuation-date: stacks-block-height
      })
    )
    (ok true)
  )
)

;; Payment Processing Functions
(define-public (process-payment (loan-id uint) (payment-amount uint))
  (let ((loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found))
        (payment-id (var-get next-payment-id))
        (new-balance (- (get outstanding-balance loan-data) payment-amount)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status loan-data) "active") err-loan-not-active)
    (asserts! (> payment-amount u0) err-invalid-amount)
    
    (map-set payment-history
      { loan-id: loan-id, payment-id: payment-id }
      {
        amount: payment-amount,
        payment-date: stacks-block-height,
        payment-type: "regular",
        remaining-balance: new-balance
      }
    )
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan-data { 
        outstanding-balance: new-balance,
        status: (if (is-eq new-balance u0) "paid-off" "active")
      })
    )
    
    (var-set next-payment-id (+ payment-id u1))
    (var-set platform-balance (+ (var-get platform-balance) payment-amount))
    (ok new-balance)
  )
)

;; Default Management Functions
(define-public (mark-default (loan-id uint))
  (let ((loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-eq (get status loan-data) "active") err-loan-not-active)
    (asserts! (> stacks-block-height (get due-date loan-data)) err-payment-overdue)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan-data { status: "default" })
    )
    
    (map-set default-records
      { loan-id: loan-id }
      {
        default-date: stacks-block-height,
        outstanding-amount: (get outstanding-balance loan-data),
        recovery-status: "initiated",
        recovery-amount: u0,
        liquidation-proceeds: u0
      }
    )
    
    (var-set total-defaults (+ (var-get total-defaults) u1))
    (ok true)
  )
)

(define-public (process-recovery (loan-id uint) (recovery-amount uint) (liquidation-proceeds uint))
  (let ((default-data (unwrap! (map-get? default-records { loan-id: loan-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set default-records
      { loan-id: loan-id }
      (merge default-data {
        recovery-status: "completed",
        recovery-amount: recovery-amount,
        liquidation-proceeds: liquidation-proceeds
      })
    )
    
    (var-set platform-balance (+ (var-get platform-balance) recovery-amount))
    (ok true)
  )
)

;; Monitoring Functions
(define-public (update-loan-status (loan-id uint) (new-status (string-ascii 20)))
  (let ((loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set loans
      { loan-id: loan-id }
      (merge loan-data { status: new-status })
    )
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-loan (loan-id uint))
  (map-get? loans { loan-id: loan-id })
)

(define-read-only (get-collateral-asset (asset-id uint))
  (map-get? collateral-assets { asset-id: asset-id })
)

(define-read-only (get-payment-record (loan-id uint) (payment-id uint))
  (map-get? payment-history { loan-id: loan-id, payment-id: payment-id })
)

(define-read-only (get-default-record (loan-id uint))
  (map-get? default-records { loan-id: loan-id })
)

(define-read-only (get-platform-stats)
  {
    total-loans: (var-get total-loans-issued),
    total-defaults: (var-get total-defaults),
    platform-balance: (var-get platform-balance)
  }
)

(define-read-only (calculate-ltv-ratio (loan-id uint))
  (let ((loan-data (unwrap! (map-get? loans { loan-id: loan-id }) err-not-found)))
    (ok (/ (* (get outstanding-balance loan-data) u10000) (get collateral-value loan-data)))
  )
)


;; title: collateral-lending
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

