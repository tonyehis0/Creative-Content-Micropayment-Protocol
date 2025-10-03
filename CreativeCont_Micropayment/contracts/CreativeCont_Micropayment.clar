;; Creative Content Micropayment Protocol
;; A decentralized protocol for micropayments to content creators

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-amount (err u105))
(define-constant err-content-not-active (err u106))
(define-constant err-already-paid (err u107))

;; Minimum payment in microSTX (0.000001 STX)
(define-constant min-payment u1000)

;; Data Variables
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee
(define-data-var total-creators uint u0)
(define-data-var total-content uint u0)
(define-data-var total-transactions uint u0)
(define-data-var nonce uint u0) ;; Used as timestamp alternative

;; Data Maps
(define-map creators
    principal
    {
        username: (string-ascii 50),
        total-earned: uint,
        content-count: uint,
        active: bool,
        registered-at: uint
    }
)

(define-map content
    uint ;; content-id
    {
        creator: principal,
        title: (string-utf8 200),
        description: (string-utf8 500),
        price: uint,
        total-views: uint,
        total-earned: uint,
        active: bool,
        created-at: uint
    }
)

(define-map user-content-access
    {user: principal, content-id: uint}
    {
        paid: bool,
        paid-amount: uint,
        access-time: uint
    }
)

(define-map creator-withdrawals
    principal
    {
        total-withdrawn: uint,
        last-withdrawal: uint
    }
)

;; Helper function to get current timestamp
(define-private (get-timestamp)
    (begin
        (var-set nonce (+ (var-get nonce) u1))
        (var-get nonce)
    )
)

;; Read-only functions
(define-read-only (get-creator (creator-address principal))
    (map-get? creators creator-address)
)

(define-read-only (get-content (content-id uint))
    (map-get? content content-id)
)

(define-read-only (has-access (user principal) (content-id uint))
    (match (map-get? user-content-access {user: user, content-id: content-id})
        access (get paid access)
        false
    )
)

(define-read-only (get-user-access (user principal) (content-id uint))
    (map-get? user-content-access {user: user, content-id: content-id})
)

(define-read-only (get-platform-fee-percentage)
    (ok (var-get platform-fee-percentage))
)

(define-read-only (get-total-creators)
    (ok (var-get total-creators))
)

(define-read-only (get-total-content)
    (ok (var-get total-content))
)

(define-read-only (get-total-transactions)
    (ok (var-get total-transactions))
)

(define-read-only (calculate-platform-fee (amount uint))
    (/ (* amount (var-get platform-fee-percentage)) u100)
)

(define-read-only (calculate-creator-payment (amount uint))
    (- amount (calculate-platform-fee amount))
)

(define-read-only (get-creator-withdrawal-info (creator principal))
    (map-get? creator-withdrawals creator)
)

;; Public functions

;; Register as a creator
(define-public (register-creator (username (string-ascii 50)))
    (let
        (
            (caller tx-sender)
            (current-time (get-timestamp))
        )
        (asserts! (is-none (map-get? creators caller)) err-already-exists)
        (map-set creators caller {
            username: username,
            total-earned: u0,
            content-count: u0,
            active: true,
            registered-at: current-time
        })
        (var-set total-creators (+ (var-get total-creators) u1))
        (ok true)
    )
)

;; Update creator profile
(define-public (update-creator-username (new-username (string-ascii 50)))
    (let
        (
            (caller tx-sender)
            (creator-info (unwrap! (map-get? creators caller) err-not-found))
        )
        (map-set creators caller 
            (merge creator-info {username: new-username})
        )
        (ok true)
    )
)

;; Toggle creator active status
(define-public (toggle-creator-status)
    (let
        (
            (caller tx-sender)
            (creator-info (unwrap! (map-get? creators caller) err-not-found))
        )
        (map-set creators caller 
            (merge creator-info {active: (not (get active creator-info))})
        )
        (ok true)
    )
)

;; Create content
(define-public (create-content 
    (title (string-utf8 200))
    (description (string-utf8 500))
    (price uint))
    (let
        (
            (caller tx-sender)
            (content-id (+ (var-get total-content) u1))
            (current-time (get-timestamp))
            (creator-info (unwrap! (map-get? creators caller) err-unauthorized))
        )
        (asserts! (get active creator-info) err-unauthorized)
        (asserts! (>= price min-payment) err-invalid-amount)
        
        (map-set content content-id {
            creator: caller,
            title: title,
            description: description,
            price: price,
            total-views: u0,
            total-earned: u0,
            active: true,
            created-at: current-time
        })
        
        (map-set creators caller 
            (merge creator-info {content-count: (+ (get content-count creator-info) u1)})
        )
        
        (var-set total-content content-id)
        (ok content-id)
    )
)

;; Pay for content access
(define-public (pay-for-content (content-id uint))
    (let
        (
            (caller tx-sender)
            (content-info (unwrap! (map-get? content content-id) err-not-found))
            (creator (get creator content-info))
            (price (get price content-info))
            (platform-fee (calculate-platform-fee price))
            (creator-payment (calculate-creator-payment price))
            (current-time (get-timestamp))
            (creator-info (unwrap! (map-get? creators creator) err-not-found))
        )
        (asserts! (get active content-info) err-content-not-active)
        (asserts! (not (has-access caller content-id)) err-already-paid)
        
        ;; Transfer payment from user to creator
        (try! (stx-transfer? creator-payment caller creator))
        
        ;; Transfer platform fee to contract owner
        (try! (stx-transfer? platform-fee caller contract-owner))
        
        ;; Update user access
        (map-set user-content-access {user: caller, content-id: content-id} {
            paid: true,
            paid-amount: price,
            access-time: current-time
        })
        
        ;; Update content stats
        (map-set content content-id 
            (merge content-info {
                total-views: (+ (get total-views content-info) u1),
                total-earned: (+ (get total-earned content-info) price)
            })
        )
        
        ;; Update creator stats
        (map-set creators creator 
            (merge creator-info {
                total-earned: (+ (get total-earned creator-info) creator-payment)
            })
        )
        
        (var-set total-transactions (+ (var-get total-transactions) u1))
        (ok true)
    )
)

;; Toggle content active status
(define-public (toggle-content-status (content-id uint))
    (let
        (
            (caller tx-sender)
            (content-info (unwrap! (map-get? content content-id) err-not-found))
        )
        (asserts! (is-eq caller (get creator content-info)) err-unauthorized)
        (map-set content content-id 
            (merge content-info {active: (not (get active content-info))})
        )
        (ok true)
    )
)

;; Update content price
(define-public (update-content-price (content-id uint) (new-price uint))
    (let
        (
            (caller tx-sender)
            (content-info (unwrap! (map-get? content content-id) err-not-found))
        )
        (asserts! (is-eq caller (get creator content-info)) err-unauthorized)
        (asserts! (>= new-price min-payment) err-invalid-amount)
        (map-set content content-id 
            (merge content-info {price: new-price})
        )
        (ok true)
    )
)

;; Update content details
(define-public (update-content-details 
    (content-id uint) 
    (new-title (string-utf8 200))
    (new-description (string-utf8 500)))
    (let
        (
            (caller tx-sender)
            (content-info (unwrap! (map-get? content content-id) err-not-found))
        )
        (asserts! (is-eq caller (get creator content-info)) err-unauthorized)
        (map-set content content-id 
            (merge content-info {
                title: new-title,
                description: new-description
            })
        )
        (ok true)
    )
)

;; Tip a creator (additional payment beyond content price)
(define-public (tip-creator (creator principal) (amount uint))
    (let
        (
            (caller tx-sender)
            (creator-info (unwrap! (map-get? creators creator) err-not-found))
            (platform-fee (calculate-platform-fee amount))
            (creator-payment (calculate-creator-payment amount))
        )
        (asserts! (get active creator-info) err-unauthorized)
        (asserts! (>= amount min-payment) err-invalid-amount)
        
        ;; Transfer tip to creator
        (try! (stx-transfer? creator-payment caller creator))
        
        ;; Transfer platform fee
        (try! (stx-transfer? platform-fee caller contract-owner))
        
        ;; Update creator stats
        (map-set creators creator 
            (merge creator-info {
                total-earned: (+ (get total-earned creator-info) creator-payment)
            })
        )
        
        (var-set total-transactions (+ (var-get total-transactions) u1))
        (ok true)
    )
)

;; Batch payment for multiple content pieces
(define-public (pay-for-multiple-content (content-ids (list 10 uint)))
    (let
        (
            (caller tx-sender)
        )
        (ok (map pay-for-single-content content-ids))
    )
)

(define-private (pay-for-single-content (content-id uint))
    (match (pay-for-content content-id)
        success true
        error false
    )
)

;; Admin: Update platform fee (only contract owner)
(define-public (set-platform-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (<= new-fee u20) err-invalid-amount) ;; Max 20% fee
        (var-set platform-fee-percentage new-fee)
        (ok true)
    )
)

;; Get content by creator
(define-read-only (get-creator-content-count (creator principal))
    (match (map-get? creators creator)
        creator-info (ok (get content-count creator-info))
        (err err-not-found)
    )
)