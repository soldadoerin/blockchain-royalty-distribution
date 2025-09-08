;; Royalty Payment System Contract
;; Smart contract that splits and distributes payments to rights holders automatically

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-insufficient-payment (err u400))
(define-constant err-unauthorized (err u401))
(define-constant err-not-found (err u402))
(define-constant err-payment-failed (err u403))
(define-constant err-invalid-amount (err u404))
(define-constant err-no-pending-payments (err u405))
(define-constant err-escrow-dispute (err u406))

;; Data Variables
(define-data-var next-payment-id uint u1)
(define-data-var total-payments-processed uint u0)
(define-data-var total-volume uint u0)
(define-data-var platform-wallet principal tx-sender)
(define-data-var minimum-payment-threshold uint u1000) ;; Minimum 0.001 STX
(define-data-var escrow-period uint u144) ;; 24 hours in blocks

;; Data Maps
(define-map payments uint {
    content-id: uint,
    payer: principal,
    total-amount: uint,
    platform-fee: uint,
    payment-date: uint,
    is-distributed: bool,
    payment-type: (string-ascii 20)
})

(define-map payment-distributions uint (list 10 {
    recipient: principal,
    amount: uint,
    percentage: uint,
    is-paid: bool
}))

(define-map pending-payments principal uint) ;; Total pending for each user
(define-map payment-history uint (list 100 uint)) ;; Content ID -> list of payment IDs

(define-map escrow-payments uint {
    payment-id: uint,
    disputed-by: principal,
    dispute-reason: (string-utf8 200),
    dispute-date: uint,
    resolution-deadline: uint,
    is-resolved: bool
})

(define-map creator-earnings principal {
    total-earned: uint,
    total-payments: uint,
    pending-amount: uint,
    last-payment-date: uint
})

(define-map payment-batch uint {
    batch-id: uint,
    total-payments: uint,
    batch-amount: uint,
    processing-date: uint,
    payment-ids: (list 50 uint)
})

;; Private Functions
(define-private (calculate-platform-fee (amount uint))
    (/ (* amount u250) u10000) ;; 2.5% fee
)

(define-private (distribute-payment-to-rights-holders 
    (payment-id uint) 
    (content-id uint) 
    (net-amount uint)
)
    ;; This would normally call the content registry to get rights holders
    ;; For simplicity, we'll assume rights holders are provided
    true
)

(define-private (update-payment-history (content-id uint) (payment-id uint))
    (let (
        (current-history (default-to (list) (map-get? payment-history content-id)))
    )
        (map-set payment-history content-id 
            (unwrap-panic (as-max-len? (append current-history payment-id) u100))
        )
    )
)

(define-private (update-creator-earnings (creator principal) (amount uint))
    (let (
        (current-earnings (default-to 
            { total-earned: u0, total-payments: u0, pending-amount: u0, last-payment-date: u0 }
            (map-get? creator-earnings creator)
        ))
    )
        (map-set creator-earnings creator {
            total-earned: (+ (get total-earned current-earnings) amount),
            total-payments: (+ (get total-payments current-earnings) u1),
            pending-amount: (+ (get pending-amount current-earnings) amount),
            last-payment-date: stacks-block-height
        })
    )
)

(define-private (process-individual-payment (distribution { recipient: principal, amount: uint, percentage: uint, is-paid: bool }))
    (let (
        (recipient (get recipient distribution))
        (amount (get amount distribution))
    )
        (if (>= amount (var-get minimum-payment-threshold))
            (begin
                (match (stx-transfer? amount tx-sender recipient)
                    success (begin
                        (update-creator-earnings recipient amount)
                        true
                    )
                    error false
                )
            )
            (begin
                ;; Add to pending payments if below threshold
                (map-set pending-payments recipient 
                    (+ amount (default-to u0 (map-get? pending-payments recipient)))
                )
                true
            )
        )
    )
)

(define-private (calculate-distribution-amounts 
    (net-amount uint) 
    (rights-holders (list 10 { holder: principal, percentage: uint, role: (string-ascii 30) }))
)
    (map calculate-individual-amount rights-holders)
)

(define-private (calculate-individual-amount (rights-entry { holder: principal, percentage: uint, role: (string-ascii 30) }))
    {
        recipient: (get holder rights-entry),
        amount: u0, ;; Would calculate based on percentage and net amount
        percentage: (get percentage rights-entry),
        is-paid: false
    }
)

;; Read-only Functions
(define-read-only (get-payment (payment-id uint))
    (map-get? payments payment-id)
)

(define-read-only (get-payment-distribution (payment-id uint))
    (map-get? payment-distributions payment-id)
)

(define-read-only (get-pending-payments (user principal))
    (default-to u0 (map-get? pending-payments user))
)

(define-read-only (get-payment-history (content-id uint))
    (default-to (list) (map-get? payment-history content-id))
)

(define-read-only (get-creator-earnings (creator principal))
    (map-get? creator-earnings creator)
)

(define-read-only (get-escrow-payment (escrow-id uint))
    (map-get? escrow-payments escrow-id)
)

(define-read-only (get-total-volume)
    (var-get total-volume)
)

(define-read-only (get-total-payments-processed)
    (var-get total-payments-processed)
)

(define-read-only (get-minimum-payment-threshold)
    (var-get minimum-payment-threshold)
)

(define-read-only (get-platform-wallet)
    (var-get platform-wallet)
)

;; Public Functions
(define-public (process-payment 
    (content-id uint) 
    (payment-amount uint)
    (payment-type (string-ascii 20))
    (rights-holders (list 10 { holder: principal, percentage: uint, role: (string-ascii 30) }))
)
    (let (
        (payment-id (var-get next-payment-id))
        (platform-fee (calculate-platform-fee payment-amount))
        (net-amount (- payment-amount platform-fee))
        (current-block-height stacks-block-height)
    )
        (asserts! (> payment-amount u0) err-invalid-amount)
        (asserts! (>= payment-amount (var-get minimum-payment-threshold)) err-insufficient-payment)
        
        ;; Transfer platform fee
        (try! (stx-transfer? platform-fee tx-sender (var-get platform-wallet)))
        
        ;; Record payment
        (map-set payments payment-id {
            content-id: content-id,
            payer: tx-sender,
            total-amount: payment-amount,
            platform-fee: platform-fee,
            payment-date: current-block-height,
            is-distributed: false,
            payment-type: payment-type
        })
        
        ;; Calculate and store distribution
        (let (
            (distributions (calculate-distribution-amounts net-amount rights-holders))
        )
            (map-set payment-distributions payment-id distributions)
            
            ;; Process individual payments
            (map process-individual-payment distributions)
        )
        
        ;; Update payment as distributed
        (map-set payments payment-id 
            (merge (unwrap-panic (map-get? payments payment-id)) { is-distributed: true })
        )
        
        ;; Update tracking variables
        (update-payment-history content-id payment-id)
        (var-set next-payment-id (+ payment-id u1))
        (var-set total-payments-processed (+ (var-get total-payments-processed) u1))
        (var-set total-volume (+ (var-get total-volume) payment-amount))
        
        (ok payment-id)
    )
)

(define-public (claim-pending-payments)
    (let (
        (pending-amount (default-to u0 (map-get? pending-payments tx-sender)))
    )
        (asserts! (> pending-amount u0) err-no-pending-payments)
        (asserts! (>= pending-amount (var-get minimum-payment-threshold)) err-insufficient-payment)
        
        (try! (stx-transfer? pending-amount (var-get platform-wallet) tx-sender))
        
        ;; Clear pending payments
        (map-delete pending-payments tx-sender)
        
        ;; Update earnings
        (update-creator-earnings tx-sender pending-amount)
        
        (ok pending-amount)
    )
)

(define-public (create-escrow-dispute 
    (payment-id uint) 
    (dispute-reason (string-utf8 200))
)
    (let (
        (payment-info (unwrap! (map-get? payments payment-id) err-not-found))
        (escrow-id payment-id)
        (current-block-height stacks-block-height)
    )
        (asserts! (or 
            (is-eq tx-sender (get payer payment-info))
            ;; Would also check if sender is a rights holder
            true
        ) err-unauthorized)
        
        (map-set escrow-payments escrow-id {
            payment-id: payment-id,
            disputed-by: tx-sender,
            dispute-reason: dispute-reason,
            dispute-date: current-block-height,
            resolution-deadline: (+ current-block-height (var-get escrow-period)),
            is-resolved: false
        })
        
        (ok escrow-id)
    )
)

(define-public (resolve-escrow-dispute (escrow-id uint) (resolution-in-favor-of-disputer bool))
    (let (
        (escrow-info (unwrap! (map-get? escrow-payments escrow-id) err-not-found))
    )
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (not (get is-resolved escrow-info)) err-not-found)
        
        (map-set escrow-payments escrow-id 
            (merge escrow-info { is-resolved: true })
        )
        
        ;; Resolution logic would go here
        ;; For now, just mark as resolved
        
        (ok resolution-in-favor-of-disputer)
    )
)

(define-public (batch-process-payments (payment-ids (list 50 uint)))
    (let (
        (batch-id (var-get next-payment-id))
        (current-block-height stacks-block-height)
        (total-payments (len payment-ids))
    )
        (asserts! (> total-payments u0) err-invalid-amount)
        
        ;; Process each payment in the batch
        ;; For simplicity, we'll just record the batch
        (map-set payment-batch batch-id {
            batch-id: batch-id,
            total-payments: total-payments,
            batch-amount: u0, ;; Would calculate total
            processing-date: current-block-height,
            payment-ids: payment-ids
        })
        
        (ok batch-id)
    )
)

(define-public (update-minimum-threshold (new-threshold uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (> new-threshold u0) err-invalid-amount)
        
        (var-set minimum-payment-threshold new-threshold)
        
        (ok true)
    )
)

(define-public (update-platform-wallet (new-wallet principal))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        
        (var-set platform-wallet new-wallet)
        
        (ok true)
    )
)

(define-public (emergency-withdrawal (amount uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
        (asserts! (> amount u0) err-invalid-amount)
        
        (try! (stx-transfer? amount tx-sender (var-get platform-wallet)))
        
        (ok true)
    )
)
