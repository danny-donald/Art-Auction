;; Art Auction Platform Smart Contract
;; A decentralized auction system for digital art and NFTs

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-auction-ended (err u104))
(define-constant err-auction-active (err u105))
(define-constant err-bid-too-low (err u106))
(define-constant err-no-bids (err u107))
(define-constant err-auction-not-ended (err u108))
(define-constant err-already-claimed (err u109))
(define-constant err-invalid-params (err u110))
(define-constant err-transfer-failed (err u111))

;; Data Variables
(define-data-var auction-nonce uint u0)
(define-data-var platform-fee-percent uint u250) ;; 2.5% (basis points)

;; Data Maps
(define-map auctions
  uint
  {
    seller: principal,
    art-title: (string-ascii 100),
    art-uri: (string-ascii 256),
    reserve-price: uint,
    current-bid: uint,
    highest-bidder: (optional principal),
    start-block: uint,
    end-block: uint,
    ended: bool,
    claimed: bool
  }
)

(define-map bids
  { auction-id: uint, bidder: principal }
  uint
)

(define-map pending-withdrawals
  principal
  uint
)

(define-map user-auction-count
  principal
  uint
)

;; Read-only functions
(define-read-only (get-auction (auction-id uint))
  (map-get? auctions auction-id)
)

(define-read-only (get-bid (auction-id uint) (bidder principal))
  (map-get? bids { auction-id: auction-id, bidder: bidder })
)

(define-read-only (get-pending-withdrawal (user principal))
  (default-to u0 (map-get? pending-withdrawals user))
)

(define-read-only (get-platform-fee-percent)
  (var-get platform-fee-percent)
)

(define-read-only (get-auction-nonce)
  (var-get auction-nonce)
)

(define-read-only (is-auction-active (auction-id uint))
  (match (map-get? auctions auction-id)
    auction (and 
              (>= block-height (get start-block auction))
              (< block-height (get end-block auction))
              (not (get ended auction)))
    false
  )
)

(define-read-only (calculate-platform-fee (amount uint))
  (/ (* amount (var-get platform-fee-percent)) u10000)
)

(define-read-only (get-user-auction-count (user principal))
  (default-to u0 (map-get? user-auction-count user))
)

;; Private functions
(define-private (increment-auction-nonce)
  (let ((current-nonce (var-get auction-nonce)))
    (var-set auction-nonce (+ current-nonce u1))
    current-nonce
  )
)

(define-private (increment-user-auctions (user principal))
  (let ((current-count (get-user-auction-count user)))
    (map-set user-auction-count user (+ current-count u1))
  )
)

;; Public functions

;; Create a new auction
(define-public (create-auction 
  (art-title (string-ascii 100))
  (art-uri (string-ascii 256))
  (reserve-price uint)
  (duration-blocks uint))
  
  (let
    (
      (auction-id (increment-auction-nonce))
      (start-block block-height)
      (end-block (+ block-height duration-blocks))
    )
    
    ;; Validate inputs
    (asserts! (> reserve-price u0) err-invalid-params)
    (asserts! (> duration-blocks u0) err-invalid-params)
    (asserts! (< duration-blocks u52560) err-invalid-params) ;; Max ~1 year
    
    ;; Create auction
    (map-set auctions auction-id {
      seller: tx-sender,
      art-title: art-title,
      art-uri: art-uri,
      reserve-price: reserve-price,
      current-bid: u0,
      highest-bidder: none,
      start-block: start-block,
      end-block: end-block,
      ended: false,
      claimed: false
    })
    
    (increment-user-auctions tx-sender)
    (ok auction-id)
  )
)

;; Place a bid on an auction
(define-public (place-bid (auction-id uint) (bid-amount uint))
  (let
    (
      (auction (unwrap! (map-get? auctions auction-id) err-not-found))
      (current-bid (get current-bid auction))
      (previous-bidder (get highest-bidder auction))
      (min-bid (if (> current-bid u0) 
                   (+ current-bid (/ current-bid u20)) ;; 5% increment
                   (get reserve-price auction)))
    )
    
    ;; Validations
    (asserts! (is-auction-active auction-id) err-auction-ended)
    (asserts! (not (is-eq tx-sender (get seller auction))) err-unauthorized)
    (asserts! (>= bid-amount min-bid) err-bid-too-low)
    
    ;; Transfer bid amount to contract
    (unwrap! (stx-transfer? bid-amount tx-sender (as-contract tx-sender)) err-transfer-failed)
    
    ;; Refund previous highest bidder
    (match previous-bidder
      prev-bidder (begin
        (map-set pending-withdrawals 
          prev-bidder 
          (+ (get-pending-withdrawal prev-bidder) current-bid))
      )
      true
    )
    
    ;; Update auction
    (map-set auctions auction-id (merge auction {
      current-bid: bid-amount,
      highest-bidder: (some tx-sender)
    }))
    
    ;; Record bid
    (map-set bids 
      { auction-id: auction-id, bidder: tx-sender }
      bid-amount
    )
    
    (ok true)
  )
)

;; End an auction (can be called by anyone after end-block)
(define-public (end-auction (auction-id uint))
  (let
    (
      (auction (unwrap! (map-get? auctions auction-id) err-not-found))
    )
    
    ;; Validations
    (asserts! (>= block-height (get end-block auction)) err-auction-active)
    (asserts! (not (get ended auction)) err-already-claimed)
    
    ;; Mark auction as ended
    (map-set auctions auction-id (merge auction { ended: true }))
    
    (ok true)
  )
)

;; Claim auction proceeds (seller) or art (winner)
(define-public (claim-auction (auction-id uint))
  (let
    (
      (auction (unwrap! (map-get? auctions auction-id) err-not-found))
      (seller (get seller auction))
      (winner (get highest-bidder auction))
      (final-bid (get current-bid auction))
    )
    
    ;; Validations
    (asserts! (get ended auction) err-auction-not-ended)
    (asserts! (not (get claimed auction)) err-already-claimed)
    
    ;; Process based on whether there were bids
    (if (> final-bid u0)
      (begin
        ;; Calculate platform fee
        (let
          (
            (platform-fee (calculate-platform-fee final-bid))
            (seller-proceeds (- final-bid platform-fee))
          )
          
          ;; Transfer proceeds to seller
          (unwrap! (as-contract (stx-transfer? seller-proceeds tx-sender seller)) err-transfer-failed)
          
          ;; Transfer platform fee to contract owner
          (unwrap! (as-contract (stx-transfer? platform-fee tx-sender contract-owner)) err-transfer-failed)
        )
      )
      true ;; No bids, nothing to transfer
    )
    
    ;; Mark as claimed
    (map-set auctions auction-id (merge auction { claimed: true }))
    
    (ok true)
  )
)

;; Cancel auction (only if no bids and before end)
(define-public (cancel-auction (auction-id uint))
  (let
    (
      (auction (unwrap! (map-get? auctions auction-id) err-not-found))
    )
    
    ;; Validations
    (asserts! (is-eq tx-sender (get seller auction)) err-unauthorized)
    (asserts! (is-none (get highest-bidder auction)) err-auction-active)
    (asserts! (not (get ended auction)) err-already-claimed)
    
    ;; Mark auction as ended and claimed
    (map-set auctions auction-id (merge auction { 
      ended: true,
      claimed: true 
    }))
    
    (ok true)
  )
)

;; Withdraw pending funds
(define-public (withdraw)
  (let
    (
      (amount (get-pending-withdrawal tx-sender))
    )
    
    (asserts! (> amount u0) err-no-bids)
    
    ;; Reset pending withdrawal
    (map-delete pending-withdrawals tx-sender)
    
    ;; Transfer funds
    (unwrap! (as-contract (stx-transfer? amount tx-sender tx-sender)) err-transfer-failed)
    
    (ok amount)
  )
)

;; Admin: Update platform fee (only contract owner)
(define-public (set-platform-fee (new-fee-percent uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee-percent u1000) err-invalid-params) ;; Max 10%
    (var-set platform-fee-percent new-fee-percent)
    (ok true)
  )
)

;; Emergency: Extend auction (only seller, only if active)
(define-public (extend-auction (auction-id uint) (additional-blocks uint))
  (let
    (
      (auction (unwrap! (map-get? auctions auction-id) err-not-found))
    )
    
    ;; Validations
    (asserts! (is-eq tx-sender (get seller auction)) err-unauthorized)
    (asserts! (is-auction-active auction-id) err-auction-ended)
    (asserts! (> additional-blocks u0) err-invalid-params)
    (asserts! (< additional-blocks u10080) err-invalid-params) ;; Max ~1 week extension
    
    ;; Extend end block
    (map-set auctions auction-id (merge auction {
      end-block: (+ (get end-block auction) additional-blocks)
    }))
    
    (ok true)
  )
)
