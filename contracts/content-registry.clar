;; Content Registry Contract
;; Smart contract for registering creative works with immutable proof of ownership

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-already-exists (err u302))
(define-constant err-unauthorized (err u303))
(define-constant err-invalid-percentage (err u304))
(define-constant err-invalid-rights-holder (err u305))

;; Data Variables
(define-data-var next-content-id uint u1)
(define-data-var total-registered-content uint u0)
(define-data-var platform-fee-percentage uint u250) ;; 2.5% platform fee

;; Data Maps
(define-map content uint {
    title: (string-utf8 100),
    creator: principal,
    content-type: (string-ascii 20),
    genre: (string-utf8 50),
    registration-date: uint,
    content-hash: (buff 32),
    license-type: (string-ascii 20),
    is-active: bool,
    total-earnings: uint
})

(define-map rights-holders uint (list 10 {
    holder: principal,
    percentage: uint,
    role: (string-ascii 30)
}))

(define-map creator-content principal (list 100 uint))
(define-map content-by-hash (buff 32) uint)

(define-map creator-stats principal {
    total-content: uint,
    total-earnings: uint,
    registration-date: uint,
    is-verified: bool
})

(define-map collaborations uint {
    primary-creator: principal,
    collaborators: (list 5 principal),
    collaboration-type: (string-ascii 30),
    created-date: uint
})

;; Private Functions
(define-private (validate-percentage-sum (rights-list (list 10 { holder: principal, percentage: uint, role: (string-ascii 30) })))
    (let (
        (total-percentage (fold + (map get-percentage rights-list) u0))
    )
        (and (<= total-percentage u10000) (>= total-percentage u9900)) ;; Allow 99-100% to account for rounding
    )
)

(define-private (get-percentage (rights-entry { holder: principal, percentage: uint, role: (string-ascii 30) }))
    (get percentage rights-entry)
)

(define-private (is-content-creator (content-id uint) (user principal))
    (match (map-get? content content-id)
        content-info (is-eq (get creator content-info) user)
        false
    )
)

(define-private (add-content-to-creator (creator principal) (content-id uint))
    (let (
        (current-list (default-to (list) (map-get? creator-content creator)))
    )
        (map-set creator-content creator 
            (unwrap-panic (as-max-len? (append current-list content-id) u100))
        )
    )
)

(define-private (update-creator-stats (creator principal) (earnings uint))
    (let (
        (current-stats (default-to 
            { total-content: u0, total-earnings: u0, registration-date: stacks-block-height, is-verified: false }
            (map-get? creator-stats creator)
        ))
    )
        (map-set creator-stats creator {
            total-content: (+ (get total-content current-stats) u1),
            total-earnings: (+ (get total-earnings current-stats) earnings),
            registration-date: (get registration-date current-stats),
            is-verified: (get is-verified current-stats)
        })
    )
)

(define-private (create-content-hash (title (string-utf8 100)) (creator principal) (registration-date uint))
    (keccak256 (concat 
        (unwrap-panic (to-consensus-buff? title))
        (concat 
            (unwrap-panic (to-consensus-buff? creator))
            (unwrap-panic (to-consensus-buff? registration-date))
        )
    ))
)

;; Read-only Functions
(define-read-only (get-content (content-id uint))
    (map-get? content content-id)
)

(define-read-only (get-rights-holders (content-id uint))
    (map-get? rights-holders content-id)
)

(define-read-only (get-creator-content (creator principal))
    (default-to (list) (map-get? creator-content creator))
)

(define-read-only (get-creator-stats (creator principal))
    (map-get? creator-stats creator)
)

(define-read-only (get-content-by-hash (content-hash (buff 32)))
    (match (map-get? content-by-hash content-hash)
        content-id (map-get? content content-id)
        none
    )
)

(define-read-only (get-collaboration-info (content-id uint))
    (map-get? collaborations content-id)
)

(define-read-only (verify-ownership (content-id uint) (alleged-owner principal))
    (match (map-get? rights-holders content-id)
        rights-list 
        (is-some (index-of? (map get-holder rights-list) alleged-owner))
        false
    )
)

(define-private (get-holder (rights-entry { holder: principal, percentage: uint, role: (string-ascii 30) }))
    (get holder rights-entry)
)

(define-read-only (get-total-registered-content)
    (var-get total-registered-content)
)

(define-read-only (get-next-content-id)
    (var-get next-content-id)
)

(define-read-only (get-platform-fee-percentage)
    (var-get platform-fee-percentage)
)

;; Public Functions
(define-public (register-content 
    (title (string-utf8 100))
    (content-type (string-ascii 20))
    (genre (string-utf8 50))
    (license-type (string-ascii 20))
    (rights-list (list 10 { holder: principal, percentage: uint, role: (string-ascii 30) }))
)
    (let (
        (content-id (var-get next-content-id))
        (current-block-height stacks-block-height)
        (content-hash (create-content-hash title tx-sender current-block-height))
    )
        (asserts! (validate-percentage-sum rights-list) err-invalid-percentage)
        (asserts! (is-none (map-get? content-by-hash content-hash)) err-already-exists)
        
        (map-set content content-id {
            title: title,
            creator: tx-sender,
            content-type: content-type,
            genre: genre,
            registration-date: current-block-height,
            content-hash: content-hash,
            license-type: license-type,
            is-active: true,
            total-earnings: u0
        })
        
        (map-set rights-holders content-id rights-list)
        (map-set content-by-hash content-hash content-id)
        
        (add-content-to-creator tx-sender content-id)
        (update-creator-stats tx-sender u0)
        
        (var-set next-content-id (+ content-id u1))
        (var-set total-registered-content (+ (var-get total-registered-content) u1))
        
        (ok content-id)
    )
)

(define-public (update-rights-holders 
    (content-id uint) 
    (new-rights-list (list 10 { holder: principal, percentage: uint, role: (string-ascii 30) }))
)
    (let (
        (content-info (unwrap! (map-get? content content-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get creator content-info)) err-unauthorized)
        (asserts! (get is-active content-info) err-not-found)
        (asserts! (validate-percentage-sum new-rights-list) err-invalid-percentage)
        
        (map-set rights-holders content-id new-rights-list)
        
        (ok true)
    )
)

(define-public (transfer-ownership (content-id uint) (new-owner principal))
    (let (
        (content-info (unwrap! (map-get? content content-id) err-not-found))
        (current-rights (unwrap! (map-get? rights-holders content-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get creator content-info)) err-unauthorized)
        (asserts! (get is-active content-info) err-not-found)
        
        (map-set content content-id 
            (merge content-info { creator: new-owner })
        )
        
        ;; Update rights holders to reflect new ownership
        (let (
            (updated-rights (map update-holder-if-creator current-rights))
        )
            (map-set rights-holders content-id updated-rights)
        )
        
        (ok true)
    )
)

(define-private (update-holder-if-creator (rights-entry { holder: principal, percentage: uint, role: (string-ascii 30) }))
    (if (is-eq (get holder rights-entry) tx-sender)
        { holder: (get creator (unwrap-panic (map-get? content (var-get next-content-id)))), percentage: (get percentage rights-entry), role: (get role rights-entry) }
        rights-entry
    )
)

(define-public (deactivate-content (content-id uint))
    (let (
        (content-info (unwrap! (map-get? content content-id) err-not-found))
    )
        (asserts! (is-eq tx-sender (get creator content-info)) err-unauthorized)
        (asserts! (get is-active content-info) err-not-found)
        
        (map-set content content-id 
            (merge content-info { is-active: false })
        )
        
        (ok true)
    )
)

(define-public (verify-creator (creator principal))
    (let (
        (current-stats (default-to 
            { total-content: u0, total-earnings: u0, registration-date: stacks-block-height, is-verified: false }
            (map-get? creator-stats creator)
        ))
    )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set creator-stats creator 
            (merge current-stats { is-verified: true })
        )
        
        (ok true)
    )
)

(define-public (update-platform-fee (new-fee-percentage uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee-percentage u1000) err-invalid-percentage) ;; Max 10%
        
        (var-set platform-fee-percentage new-fee-percentage)
        
        (ok true)
    )
)

(define-public (record-earnings (content-id uint) (earnings-amount uint))
    (let (
        (content-info (unwrap! (map-get? content content-id) err-not-found))
        (creator (get creator content-info))
    )
        (asserts! (get is-active content-info) err-not-found)
        
        (map-set content content-id 
            (merge content-info { 
                total-earnings: (+ (get total-earnings content-info) earnings-amount) 
            })
        )
        
        (update-creator-stats creator earnings-amount)
        
        (ok true)
    )
)
