;; BtcFarm - Dedicated AMM for BTC yield farming strategies
;; Tokenizes staked Bitcoin returns, routing yield through capital-efficient on-chain positions.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-OWNER              (err u100))
(define-constant ERR-NOT-AUTHORIZED         (err u101))
(define-constant ERR-ZERO-AMOUNT            (err u102))
(define-constant ERR-INSUFFICIENT-BALANCE   (err u103))
(define-constant ERR-INSUFFICIENT-LIQUIDITY (err u104))
(define-constant ERR-POOL-ALREADY-EXISTS    (err u105))
(define-constant ERR-POOL-NOT-FOUND         (err u106))
(define-constant ERR-SLIPPAGE-EXCEEDED      (err u107))
(define-constant ERR-PAUSED                 (err u108))
(define-constant ERR-INVALID-FEE            (err u109))
(define-constant ERR-NO-REWARDS             (err u110))
(define-constant ERR-LOCK-NOT-EXPIRED       (err u111))
(define-constant ERR-INVALID-PARAMS         (err u112))

;; Precision factor: 1e8 (matches BTC satoshi denomination)
(define-constant PRECISION u100000000)

;; Maximum protocol fee: 1% (100 basis points out of 10000)
(define-constant MAX-FEE-BPS u100)

;; Default swap fee: 0.3%
(define-constant DEFAULT-SWAP-FEE-BPS u30)

;; Minimum liquidity burned on first deposit to prevent division-by-zero
(define-constant MINIMUM-LIQUIDITY u1000)

;; ybBTC emission per block (base rate)
(define-constant BASE-EMISSION-PER-BLOCK u10000000)

;; Lock period options in Stacks blocks (~10 min per block)
(define-constant LOCK-PERIOD-NONE   u0)
(define-constant LOCK-PERIOD-SHORT  u1008)   ;; ~1 week
(define-constant LOCK-PERIOD-MEDIUM u4320)   ;; ~1 month
(define-constant LOCK-PERIOD-LONG   u17280)  ;; ~4 months

;; Yield multipliers for lock periods (basis points; 10000 = 1x)
(define-constant MULTIPLIER-NONE   u10000)
(define-constant MULTIPLIER-SHORT  u12500)  ;; 1.25x
(define-constant MULTIPLIER-MEDIUM u15000)  ;; 1.50x
(define-constant MULTIPLIER-LONG   u20000)  ;; 2.00x

;; ============================================================
;; DATA VARIABLES
;; ============================================================

(define-data-var contract-paused              bool  false)
(define-data-var protocol-fee-bps             uint  DEFAULT-SWAP-FEE-BPS)
(define-data-var treasury                     principal CONTRACT-OWNER)
(define-data-var total-protocol-fees-collected uint u0)

;; Yield token supply
(define-data-var yield-token-total-supply uint u0)

;; Pool counter
(define-data-var pool-nonce uint u0)

;; Global emission index (scaled by PRECISION) and tracking vars
(define-data-var global-emission-index uint u0)
(define-data-var last-emission-block   uint u0)
(define-data-var total-weighted-lp     uint u0)

;; ============================================================
;; FUNGIBLE TOKEN
;; ============================================================

;; ybBTC - yield-bearing BTC token minted to liquidity providers and farmers
(define-fungible-token ybBTC)

;; ============================================================
;; DATA MAPS
;; ============================================================

;; AMM pool state
(define-map pools
  { pool-id: uint }
  {
    asset-x:          principal,
    asset-y:          principal,
    reserve-x:        uint,
    reserve-y:        uint,
    total-lp-shares:  uint,
    fee-bps:          uint,
    active:           bool,
    created-at-block: uint
  }
)

;; Reverse lookup: (asset-x, asset-y) -> pool-id
(define-map pool-index
  { asset-x: principal, asset-y: principal }
  { pool-id: uint }
)

;; Per-user, per-pool LP positions
(define-map lp-positions
  { pool-id: uint, owner: principal }
  {
    lp-shares:        uint,
    staked-shares:    uint,
    reward-debt:      uint,
    lock-expires-at:  uint,
    lock-multiplier:  uint
  }
)

;; Per-user ybBTC staking positions (second-layer yield)
(define-map stake-positions
  { owner: principal }
  {
    staked-amount:   uint,
    reward-debt:     uint,
    lock-expires-at: uint,
    lock-multiplier: uint,
    last-claim-block: uint
  }
)

;; Operator whitelist
(define-map operators
  { address: principal }
  { active: bool }
)

;; ============================================================
;; READ-ONLY ACCESSORS
;; ============================================================

(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)

(define-read-only (is-paused)
  (var-get contract-paused)
)

(define-read-only (get-protocol-fee-bps)
  (var-get protocol-fee-bps)
)

(define-read-only (get-treasury)
  (var-get treasury)
)

(define-read-only (get-yield-token-supply)
  (var-get yield-token-total-supply)
)

(define-read-only (get-pool (pool-id uint))
  (map-get? pools { pool-id: pool-id })
)

(define-read-only (get-pool-by-assets (asset-x principal) (asset-y principal))
  (match (map-get? pool-index { asset-x: asset-x, asset-y: asset-y })
    entry (map-get? pools { pool-id: (get pool-id entry) })
    none
  )
)

(define-read-only (get-pool-id-by-assets (asset-x principal) (asset-y principal))
  (map-get? pool-index { asset-x: asset-x, asset-y: asset-y })
)

(define-read-only (get-lp-position (pool-id uint) (owner principal))
  (map-get? lp-positions { pool-id: pool-id, owner: owner })
)

(define-read-only (get-stake-position (owner principal))
  (map-get? stake-positions { owner: owner })
)

(define-read-only (get-ybbtc-balance (owner principal))
  (ft-get-balance ybBTC owner)
)

;; ============================================================
;; PRIVATE MATH UTILITIES
;; ============================================================

;; Integer square root via Babylonian method (unrolled for Clarity)
(define-private (sqrt-uint (n uint))
  (if (is-eq n u0)
    u0
    (let ((x1 (/ (+ n u1) u2)))
      (let ((x2 (/ (+ x1 (/ n x1)) u2)))
        (if (<= x1 x2)
          x1
          (let ((x3 (/ (+ x2 (/ n x2)) u2)))
            (if (<= x2 x3)
              x2
              (let ((x4 (/ (+ x3 (/ n x3)) u2)))
                (if (<= x3 x4)
                  x3
                  (let ((x5 (/ (+ x4 (/ n x4)) u2)))
                    (if (<= x4 x5)
                      x4
                      (let ((x6 (/ (+ x5 (/ n x5)) u2)))
                        (if (<= x5 x6) x5 x6)
                      )
                    )
                  )
                )
              )
            )
          )
        )
      )
    )
  )
)

;; Constant-product swap: compute output given input (fee deducted from input)
(define-private (get-amount-out
  (amount-in  uint)
  (reserve-in  uint)
  (reserve-out uint)
  (fee-bps     uint))
  (let
    (
      (in-with-fee (* amount-in (- u10000 fee-bps)))
      (numerator   (* in-with-fee reserve-out))
      (denominator (+ (* reserve-in u10000) in-with-fee))
    )
    (if (or (is-eq denominator u0) (is-eq reserve-out u0))
      u0
      (/ numerator denominator)
    )
  )
)

;; Constant-product swap: compute required input for an exact output
(define-private (get-amount-in
  (amount-out  uint)
  (reserve-in  uint)
  (reserve-out uint)
  (fee-bps     uint))
  (let
    (
      (numerator   (* reserve-in amount-out u10000))
      (denominator (* (- reserve-out amount-out) (- u10000 fee-bps)))
    )
    (if (or (is-eq denominator u0) (>= amount-out reserve-out))
      u0
      (+ (/ numerator denominator) u1)
    )
  )
)

;; Minimum of two uints
(define-private (min-uint (a uint) (b uint))
  (if (<= a b) a b)
)

;; ============================================================
;; EMISSION / REWARD INDEX
;; ============================================================

;; Advance the global emission index based on blocks elapsed
(define-private (update-emission-index)
  (let
    (
      (cur-block    stacks-block-height)
      (last-block   (var-get last-emission-block))
      (total-w      (var-get total-weighted-lp))
      (cur-index    (var-get global-emission-index))
    )
    (if (or (is-eq total-w u0) (<= cur-block last-block))
      (var-set last-emission-block cur-block)
      (let
        (
          (elapsed     (- cur-block last-block))
          (emitted     (* elapsed BASE-EMISSION-PER-BLOCK))
          (delta       (/ (* emitted PRECISION) total-w))
        )
        (var-set global-emission-index (+ cur-index delta))
        (var-set last-emission-block cur-block)
      )
    )
  )
)

;; Pending ybBTC rewards for a staked LP position
(define-read-only (pending-lp-rewards (pool-id uint) (owner principal))
  (match (map-get? lp-positions { pool-id: pool-id, owner: owner })
    pos
    (let
      (
        (staked      (get staked-shares pos))
        (multiplier  (get lock-multiplier pos))
        (debt        (get reward-debt pos))
        (cur-index   (var-get global-emission-index))
        (weighted    (/ (* staked multiplier) u10000))
      )
      (if (> cur-index debt)
        (/ (* weighted (- cur-index debt)) PRECISION)
        u0
      )
    )
    u0
  )
)

;; Pending ybBTC rewards for a ybBTC staking position
(define-read-only (pending-stake-rewards (owner principal))
  (match (map-get? stake-positions { owner: owner })
    pos
    (let
      (
        (staked     (get staked-amount pos))
        (multiplier (get lock-multiplier pos))
        (debt       (get reward-debt pos))
        (cur-index  (var-get global-emission-index))
        (weighted   (/ (* staked multiplier) u10000))
      )
      (if (> cur-index debt)
        (/ (* weighted (- cur-index debt)) PRECISION)
        u0
      )
    )
    u0
  )
)

;; ============================================================
;; AUTHORIZATION HELPERS
;; ============================================================

(define-private (is-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-operator)
  (match (map-get? operators { address: tx-sender })
    entry (get active entry)
    false
  )
)

(define-private (is-authorized)
  (or (is-owner) (is-operator))
)

(define-private (assert-not-paused)
  (if (var-get contract-paused)
    ERR-PAUSED
    (ok true)
  )
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (set-paused (paused bool))
  (begin
    (asserts! (is-authorized) ERR-NOT-AUTHORIZED)
    (var-set contract-paused paused)
    (ok paused)
  )
)

(define-public (set-protocol-fee (fee-bps uint))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (asserts! (<= fee-bps MAX-FEE-BPS) ERR-INVALID-FEE)
    (var-set protocol-fee-bps fee-bps)
    (ok fee-bps)
  )
)

(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (var-set treasury new-treasury)
    (ok new-treasury)
  )
)

(define-public (set-operator (address principal) (active bool))
  (begin
    (asserts! (is-owner) ERR-NOT-OWNER)
    (map-set operators { address: address } { active: active })
    (ok true)
  )
)

(define-public (set-pool-active (pool-id uint) (active bool))
  (begin
    (asserts! (is-authorized) ERR-NOT-AUTHORIZED)
    (match (map-get? pools { pool-id: pool-id })
      pool
      (begin
        (map-set pools { pool-id: pool-id }
          (merge pool { active: active })
        )
        (ok true)
      )
      ERR-POOL-NOT-FOUND
    )
  )
)

;; ============================================================
;; POOL CREATION
;; ============================================================

;; Create a new AMM liquidity pool for a BTC-yield asset pair
(define-public (create-pool
  (asset-x principal)
  (asset-y principal)
  (fee-bps  uint))
  (let ((pool-id (+ (var-get pool-nonce) u1)))
    (asserts! (not (var-get contract-paused)) ERR-PAUSED)
    (asserts! (is-authorized) ERR-NOT-AUTHORIZED)
    (asserts! (<= fee-bps MAX-FEE-BPS) ERR-INVALID-FEE)
    (asserts! (not (is-eq asset-x asset-y)) ERR-INVALID-PARAMS)
    (asserts!
      (is-none (map-get? pool-index { asset-x: asset-x, asset-y: asset-y }))
      ERR-POOL-ALREADY-EXISTS
    )
    (map-set pools { pool-id: pool-id }
      {
        asset-x:          asset-x,
        asset-y:          asset-y,
        reserve-x:        u0,
        reserve-y:        u0,
        total-lp-shares:  u0,
        fee-bps:          fee-bps,
        active:           true,
        created-at-block: stacks-block-height
      }
    )
    (map-set pool-index { asset-x: asset-x, asset-y: asset-y } { pool-id: pool-id })
    (var-set pool-nonce pool-id)
    (ok pool-id)
  )
)

;; ============================================================
;; LIQUIDITY PROVISION
;; ============================================================

;; Add liquidity to a pool, receiving LP shares and minted ybBTC.
;; Actual SIP-010 token transfers must be handled by the caller/vault layer.
(define-public (add-liquidity
  (pool-id    uint)
  (amount-x   uint)
  (amount-y   uint)
  (min-lp-out uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> amount-x u0) ERR-ZERO-AMOUNT)
    (asserts! (> amount-y u0) ERR-ZERO-AMOUNT)
    (match (map-get? pools { pool-id: pool-id })
      pool
      (begin
        (asserts! (get active pool) ERR-PAUSED)
        (let
          (
            (rx       (get reserve-x pool))
            (ry       (get reserve-y pool))
            (total-lp (get total-lp-shares pool))
            (lp-minted
              (if (is-eq total-lp u0)
                ;; First deposit: geometric mean minus permanently locked minimum
                (let ((gm (sqrt-uint (* amount-x amount-y))))
                  (asserts! (> gm MINIMUM-LIQUIDITY) ERR-INSUFFICIENT-LIQUIDITY)
                  (- gm MINIMUM-LIQUIDITY)
                )
                ;; Subsequent deposits: proportional, capped by the smaller ratio
                (min-uint
                  (/ (* amount-x total-lp) rx)
                  (/ (* amount-y total-lp) ry)
                )
              )
            )
          )
          (asserts! (> lp-minted u0) ERR-INSUFFICIENT-LIQUIDITY)
          (asserts! (>= lp-minted min-lp-out) ERR-SLIPPAGE-EXCEEDED)
          ;; Persist updated reserves
          (map-set pools { pool-id: pool-id }
            (merge pool {
              reserve-x:       (+ rx amount-x),
              reserve-y:       (+ ry amount-y),
              total-lp-shares: (+ total-lp lp-minted)
            })
          )
          ;; Update caller LP position
          (let
            (
              (existing (default-to
                { lp-shares: u0, staked-shares: u0, reward-debt: u0,
                  lock-expires-at: u0, lock-multiplier: MULTIPLIER-NONE }
                (map-get? lp-positions { pool-id: pool-id, owner: tx-sender })
              ))
            )
            (map-set lp-positions { pool-id: pool-id, owner: tx-sender }
              (merge existing { lp-shares: (+ (get lp-shares existing) lp-minted) })
            )
          )
          ;; Mint ybBTC 1:1 with LP shares
          (try! (ft-mint? ybBTC lp-minted tx-sender))
          (var-set yield-token-total-supply
            (+ (var-get yield-token-total-supply) lp-minted))
          (ok lp-minted)
        )
      )
      ERR-POOL-NOT-FOUND
    )
  )
)

;; Remove liquidity from a pool, burning LP shares and proportional ybBTC
(define-public (remove-liquidity
  (pool-id    uint)
  (lp-shares  uint)
  (min-x-out  uint)
  (min-y-out  uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> lp-shares u0) ERR-ZERO-AMOUNT)
    (match (map-get? pools { pool-id: pool-id })
      pool
      (match (map-get? lp-positions { pool-id: pool-id, owner: tx-sender })
        pos
        (begin
          ;; Must own enough unstaked shares
          (asserts! (>= (get lp-shares pos) lp-shares) ERR-INSUFFICIENT-BALANCE)
          (asserts!
            (>= (- (get lp-shares pos) (get staked-shares pos)) lp-shares)
            ERR-INSUFFICIENT-BALANCE
          )
          (let
            (
              (total-lp (get total-lp-shares pool))
              (rx       (get reserve-x pool))
              (ry       (get reserve-y pool))
              (out-x    (/ (* lp-shares rx) total-lp))
              (out-y    (/ (* lp-shares ry) total-lp))
            )
            (asserts! (>= out-x min-x-out) ERR-SLIPPAGE-EXCEEDED)
            (asserts! (>= out-y min-y-out) ERR-SLIPPAGE-EXCEEDED)
            (map-set pools { pool-id: pool-id }
              (merge pool {
                reserve-x:       (- rx out-x),
                reserve-y:       (- ry out-y),
                total-lp-shares: (- total-lp lp-shares)
              })
            )
            (map-set lp-positions { pool-id: pool-id, owner: tx-sender }
              (merge pos { lp-shares: (- (get lp-shares pos) lp-shares) })
            )
            ;; Burn proportional ybBTC (capped by user balance)
            (let
              (
                (yb-bal  (ft-get-balance ybBTC tx-sender))
                (yb-burn (min-uint lp-shares yb-bal))
              )
              (if (> yb-burn u0)
                (begin
                  (try! (ft-burn? ybBTC yb-burn tx-sender))
                  (var-set yield-token-total-supply
                    (- (var-get yield-token-total-supply) yb-burn))
                )
                true
              )
            )
            (ok { amount-x: out-x, amount-y: out-y })
          )
        )
        ERR-INSUFFICIENT-BALANCE
      )
      ERR-POOL-NOT-FOUND
    )
  )
)

;; ============================================================
;; SWAP
;; ============================================================

;; Swap an exact amount of token X for token Y
(define-public (swap-x-for-y
  (pool-id        uint)
  (amount-in      uint)
  (min-amount-out uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> amount-in u0) ERR-ZERO-AMOUNT)
    (match (map-get? pools { pool-id: pool-id })
      pool
      (begin
        (asserts! (get active pool) ERR-PAUSED)
        (let
          (
            (fee-bps    (get fee-bps pool))
            (rx         (get reserve-x pool))
            (ry         (get reserve-y pool))
            (amount-out (get-amount-out amount-in rx ry fee-bps))
            (fee        (/ (* amount-in fee-bps) u10000))
          )
          (asserts! (> amount-out u0) ERR-INSUFFICIENT-LIQUIDITY)
          (asserts! (< amount-out ry) ERR-INSUFFICIENT-LIQUIDITY)
          (asserts! (>= amount-out min-amount-out) ERR-SLIPPAGE-EXCEEDED)
          (var-set total-protocol-fees-collected
            (+ (var-get total-protocol-fees-collected) fee))
          (map-set pools { pool-id: pool-id }
            (merge pool { reserve-x: (+ rx amount-in), reserve-y: (- ry amount-out) })
          )
          (ok { amount-out: amount-out, fee-charged: fee })
        )
      )
      ERR-POOL-NOT-FOUND
    )
  )
)

;; Swap an exact amount of token Y for token X
(define-public (swap-y-for-x
  (pool-id        uint)
  (amount-in      uint)
  (min-amount-out uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> amount-in u0) ERR-ZERO-AMOUNT)
    (match (map-get? pools { pool-id: pool-id })
      pool
      (begin
        (asserts! (get active pool) ERR-PAUSED)
        (let
          (
            (fee-bps    (get fee-bps pool))
            (rx         (get reserve-x pool))
            (ry         (get reserve-y pool))
            (amount-out (get-amount-out amount-in ry rx fee-bps))
            (fee        (/ (* amount-in fee-bps) u10000))
          )
          (asserts! (> amount-out u0) ERR-INSUFFICIENT-LIQUIDITY)
          (asserts! (< amount-out rx) ERR-INSUFFICIENT-LIQUIDITY)
          (asserts! (>= amount-out min-amount-out) ERR-SLIPPAGE-EXCEEDED)
          (var-set total-protocol-fees-collected
            (+ (var-get total-protocol-fees-collected) fee))
          (map-set pools { pool-id: pool-id }
            (merge pool { reserve-x: (- rx amount-out), reserve-y: (+ ry amount-in) })
          )
          (ok { amount-out: amount-out, fee-charged: fee })
        )
      )
      ERR-POOL-NOT-FOUND
    )
  )
)

;; Quote helpers (read-only, no state change)
(define-read-only (quote-swap-x-for-y (pool-id uint) (amount-in uint))
  (match (map-get? pools { pool-id: pool-id })
    pool (ok (get-amount-out amount-in (get reserve-x pool) (get reserve-y pool) (get fee-bps pool)))
    ERR-POOL-NOT-FOUND
  )
)

(define-read-only (quote-swap-y-for-x (pool-id uint) (amount-in uint))
  (match (map-get? pools { pool-id: pool-id })
    pool (ok (get-amount-out amount-in (get reserve-y pool) (get reserve-x pool) (get fee-bps pool)))
    ERR-POOL-NOT-FOUND
  )
)

(define-read-only (quote-exact-out-x-for-y (pool-id uint) (amount-out uint))
  (match (map-get? pools { pool-id: pool-id })
    pool (ok (get-amount-in amount-out (get reserve-x pool) (get reserve-y pool) (get fee-bps pool)))
    ERR-POOL-NOT-FOUND
  )
)

;; ============================================================
;; YIELD FARMING - LP STAKING
;; ============================================================

;; Stake LP shares to earn ybBTC emissions; optionally lock for a multiplier bonus
(define-public (stake-lp-shares
  (pool-id     uint)
  (shares      uint)
  (lock-period uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> shares u0) ERR-ZERO-AMOUNT)
    (asserts! (or
      (is-eq lock-period LOCK-PERIOD-NONE)
      (is-eq lock-period LOCK-PERIOD-SHORT)
      (is-eq lock-period LOCK-PERIOD-MEDIUM)
      (is-eq lock-period LOCK-PERIOD-LONG)
    ) ERR-INVALID-PARAMS)
    (match (map-get? lp-positions { pool-id: pool-id, owner: tx-sender })
      pos
      (let
        (
          (available   (- (get lp-shares pos) (get staked-shares pos)))
          (multiplier  (if (is-eq lock-period LOCK-PERIOD-SHORT)
                         MULTIPLIER-SHORT
                         (if (is-eq lock-period LOCK-PERIOD-MEDIUM)
                           MULTIPLIER-MEDIUM
                           (if (is-eq lock-period LOCK-PERIOD-LONG)
                             MULTIPLIER-LONG
                             MULTIPLIER-NONE
                           )
                         )
                       ))
          (expires-at  (if (is-eq lock-period u0)
                         u0
                         (+ stacks-block-height lock-period)
                       ))
        )
        (asserts! (>= available shares) ERR-INSUFFICIENT-BALANCE)
        ;; Settle outstanding rewards before adjusting weight
        (update-emission-index)
        (let ((pending (pending-lp-rewards pool-id tx-sender)))
          (if (> pending u0)
            (begin
              (try! (ft-mint? ybBTC pending tx-sender))
              (var-set yield-token-total-supply
                (+ (var-get yield-token-total-supply) pending))
            )
            true
          )
        )
        ;; Update global weighted-LP counter
        (let
          (
            (old-w (/ (* (get staked-shares pos) (get lock-multiplier pos)) u10000))
            (new-s (+ (get staked-shares pos) shares))
            (new-w (/ (* new-s multiplier) u10000))
          )
          (var-set total-weighted-lp (+ (- (var-get total-weighted-lp) old-w) new-w))
        )
        (map-set lp-positions { pool-id: pool-id, owner: tx-sender }
          (merge pos {
            staked-shares:   (+ (get staked-shares pos) shares),
            reward-debt:     (var-get global-emission-index),
            lock-expires-at: expires-at,
            lock-multiplier: multiplier
          })
        )
        (ok true)
      )
      ERR-INSUFFICIENT-BALANCE
    )
  )
)

;; Unstake LP shares (lock must have expired)
(define-public (unstake-lp-shares (pool-id uint) (shares uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> shares u0) ERR-ZERO-AMOUNT)
    (match (map-get? lp-positions { pool-id: pool-id, owner: tx-sender })
      pos
      (begin
        (asserts! (>= (get staked-shares pos) shares) ERR-INSUFFICIENT-BALANCE)
        (asserts!
          (or
            (is-eq (get lock-expires-at pos) u0)
            (>= stacks-block-height (get lock-expires-at pos))
          )
          ERR-LOCK-NOT-EXPIRED
        )
        (update-emission-index)
        (let ((pending (pending-lp-rewards pool-id tx-sender)))
          (if (> pending u0)
            (begin
              (try! (ft-mint? ybBTC pending tx-sender))
              (var-set yield-token-total-supply
                (+ (var-get yield-token-total-supply) pending))
            )
            true
          )
        )
        (let
          (
            (old-w (/ (* (get staked-shares pos) (get lock-multiplier pos)) u10000))
            (new-s (- (get staked-shares pos) shares))
            (new-w (/ (* new-s (get lock-multiplier pos)) u10000))
          )
          (var-set total-weighted-lp (+ (- (var-get total-weighted-lp) old-w) new-w))
        )
        (map-set lp-positions { pool-id: pool-id, owner: tx-sender }
          (merge pos {
            staked-shares:   (- (get staked-shares pos) shares),
            reward-debt:     (var-get global-emission-index),
            lock-expires-at: u0,
            lock-multiplier: MULTIPLIER-NONE
          })
        )
        (ok true)
      )
      ERR-INSUFFICIENT-BALANCE
    )
  )
)

;; Claim pending LP farm rewards without altering the staked position
(define-public (claim-lp-rewards (pool-id uint))
  (begin
    (try! (assert-not-paused))
    (match (map-get? lp-positions { pool-id: pool-id, owner: tx-sender })
      pos
      (begin
        (update-emission-index)
        (let ((pending (pending-lp-rewards pool-id tx-sender)))
          (asserts! (> pending u0) ERR-NO-REWARDS)
          (try! (ft-mint? ybBTC pending tx-sender))
          (var-set yield-token-total-supply
            (+ (var-get yield-token-total-supply) pending))
          (map-set lp-positions { pool-id: pool-id, owner: tx-sender }
            (merge pos { reward-debt: (var-get global-emission-index) })
          )
          (ok pending)
        )
      )
      ERR-INSUFFICIENT-BALANCE
    )
  )
)

;; ============================================================
;; YBBTC STAKING (second-layer yield on tokenized BTC returns)
;; ============================================================

;; Stake ybBTC for additional protocol revenue share, with optional lock
(define-public (stake-ybbtc (amount uint) (lock-period uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (asserts! (or
      (is-eq lock-period LOCK-PERIOD-NONE)
      (is-eq lock-period LOCK-PERIOD-SHORT)
      (is-eq lock-period LOCK-PERIOD-MEDIUM)
      (is-eq lock-period LOCK-PERIOD-LONG)
    ) ERR-INVALID-PARAMS)
    (asserts! (>= (ft-get-balance ybBTC tx-sender) amount) ERR-INSUFFICIENT-BALANCE)
    (let
      (
        (multiplier (if (is-eq lock-period LOCK-PERIOD-SHORT)
                      MULTIPLIER-SHORT
                      (if (is-eq lock-period LOCK-PERIOD-MEDIUM)
                        MULTIPLIER-MEDIUM
                        (if (is-eq lock-period LOCK-PERIOD-LONG)
                          MULTIPLIER-LONG
                          MULTIPLIER-NONE
                        )
                      )
                    ))
        (expires-at (if (is-eq lock-period u0)
                      u0
                      (+ stacks-block-height lock-period)
                    ))
        (existing   (default-to
                      { staked-amount: u0, reward-debt: u0, lock-expires-at: u0,
                        lock-multiplier: MULTIPLIER-NONE, last-claim-block: stacks-block-height }
                      (map-get? stake-positions { owner: tx-sender })
                    ))
      )
      ;; Settle existing rewards before modifying stake weight
      (update-emission-index)
      (let ((pending (pending-stake-rewards tx-sender)))
        (if (> pending u0)
          (begin
            (try! (ft-mint? ybBTC pending tx-sender))
            (var-set yield-token-total-supply
              (+ (var-get yield-token-total-supply) pending))
          )
          true
        )
      )
      ;; Lock ybBTC by burning from caller
      (try! (ft-burn? ybBTC amount tx-sender))
      (var-set yield-token-total-supply
        (- (var-get yield-token-total-supply) amount))
      ;; Adjust global weighted total
      (let
        (
          (old-w (/ (* (get staked-amount existing) (get lock-multiplier existing)) u10000))
          (new-s (+ (get staked-amount existing) amount))
          (new-w (/ (* new-s multiplier) u10000))
        )
        (var-set total-weighted-lp (+ (- (var-get total-weighted-lp) old-w) new-w))
      )
      (map-set stake-positions { owner: tx-sender }
        {
          staked-amount:    (+ (get staked-amount existing) amount),
          reward-debt:      (var-get global-emission-index),
          lock-expires-at:  expires-at,
          lock-multiplier:  multiplier,
          last-claim-block: stacks-block-height
        }
      )
      (ok true)
    )
  )
)

;; Unstake ybBTC principal (lock must have expired)
(define-public (unstake-ybbtc (amount uint))
  (begin
    (try! (assert-not-paused))
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (match (map-get? stake-positions { owner: tx-sender })
      pos
      (begin
        (asserts! (>= (get staked-amount pos) amount) ERR-INSUFFICIENT-BALANCE)
        (asserts!
          (or
            (is-eq (get lock-expires-at pos) u0)
            (>= stacks-block-height (get lock-expires-at pos))
          )
          ERR-LOCK-NOT-EXPIRED
        )
        (update-emission-index)
        (let ((pending (pending-stake-rewards tx-sender)))
          (if (> pending u0)
            (begin
              (try! (ft-mint? ybBTC pending tx-sender))
              (var-set yield-token-total-supply
                (+ (var-get yield-token-total-supply) pending))
            )
            true
          )
        )
        ;; Return ybBTC principal to user
        (try! (ft-mint? ybBTC amount tx-sender))
        (var-set yield-token-total-supply
          (+ (var-get yield-token-total-supply) amount))
        (let
          (
            (old-w (/ (* (get staked-amount pos) (get lock-multiplier pos)) u10000))
            (new-s (- (get staked-amount pos) amount))
            (new-w (/ (* new-s (get lock-multiplier pos)) u10000))
          )
          (var-set total-weighted-lp (+ (- (var-get total-weighted-lp) old-w) new-w))
        )
        (map-set stake-positions { owner: tx-sender }
          (merge pos {
            staked-amount:    (- (get staked-amount pos) amount),
            reward-debt:      (var-get global-emission-index),
            lock-expires-at:  u0,
            lock-multiplier:  MULTIPLIER-NONE,
            last-claim-block: stacks-block-height
          })
        )
        (ok true)
      )
      ERR-INSUFFICIENT-BALANCE
    )
  )
)

;; Claim ybBTC staking rewards without touching the principal
(define-public (claim-stake-rewards)
  (begin
    (try! (assert-not-paused))
    (match (map-get? stake-positions { owner: tx-sender })
      pos
      (begin
        (update-emission-index)
        (let ((pending (pending-stake-rewards tx-sender)))
          (asserts! (> pending u0) ERR-NO-REWARDS)
          (try! (ft-mint? ybBTC pending tx-sender))
          (var-set yield-token-total-supply
            (+ (var-get yield-token-total-supply) pending))
          (map-set stake-positions { owner: tx-sender }
            (merge pos {
              reward-debt:      (var-get global-emission-index),
              last-claim-block: stacks-block-height
            })
          )
          (ok pending)
        )
      )
      ERR-NO-REWARDS
    )
  )
)

;; ============================================================
;; PRICE ORACLE HELPERS
;; ============================================================

;; Spot price of X in terms of Y, scaled by PRECISION
(define-read-only (get-spot-price-x-in-y (pool-id uint))
  (match (map-get? pools { pool-id: pool-id })
    pool
    (let ((rx (get reserve-x pool)) (ry (get reserve-y pool)))
      (if (is-eq rx u0) (ok u0) (ok (/ (* ry PRECISION) rx)))
    )
    ERR-POOL-NOT-FOUND
  )
)

;; Spot price of Y in terms of X, scaled by PRECISION
(define-read-only (get-spot-price-y-in-x (pool-id uint))
  (match (map-get? pools { pool-id: pool-id })
    pool
    (let ((rx (get reserve-x pool)) (ry (get reserve-y pool)))
      (if (is-eq ry u0) (ok u0) (ok (/ (* rx PRECISION) ry)))
    )
    ERR-POOL-NOT-FOUND
  )
)

;; ============================================================
;; PROTOCOL STATISTICS
;; ============================================================

(define-read-only (get-protocol-stats)
  {
    total-pools:            (var-get pool-nonce),
    total-ybbtc-supply:     (var-get yield-token-total-supply),
    total-fees-collected:   (var-get total-protocol-fees-collected),
    emission-index:         (var-get global-emission-index),
    total-weighted-lp:      (var-get total-weighted-lp),
    last-emission-block:    (var-get last-emission-block),
    current-block:          stacks-block-height,
    paused:                 (var-get contract-paused)
  }
)

(define-read-only (get-pool-snapshot (pool-id uint))
  (match (map-get? pools { pool-id: pool-id })
    pool
    (ok {
      reserve-x:       (get reserve-x pool),
      reserve-y:       (get reserve-y pool),
      total-lp-shares: (get total-lp-shares pool),
      fee-bps:         (get fee-bps pool),
      active:          (get active pool)
    })
    ERR-POOL-NOT-FOUND
  )
)

;; Full farming summary for a user in a given pool
(define-read-only (get-user-farm-summary (pool-id uint) (owner principal))
  (let
    (
      (pos (default-to
        { lp-shares: u0, staked-shares: u0, reward-debt: u0,
          lock-expires-at: u0, lock-multiplier: MULTIPLIER-NONE }
        (map-get? lp-positions { pool-id: pool-id, owner: owner })
      ))
    )
    {
      lp-shares:             (get lp-shares pos),
      staked-shares:         (get staked-shares pos),
      unstaked-shares:       (- (get lp-shares pos) (get staked-shares pos)),
      lock-multiplier:       (get lock-multiplier pos),
      lock-expires-at:       (get lock-expires-at pos),
      pending-ybbtc-rewards: (pending-lp-rewards pool-id owner),
      ybbtc-balance:         (ft-get-balance ybBTC owner)
    }
  )
)

;; ============================================================
;; YBBTC TRANSFER (simplified SIP-010-compatible interface)
;; ============================================================

(define-public (transfer-ybbtc
  (amount    uint)
  (sender    principal)
  (recipient principal))
  (begin
    (asserts! (is-eq tx-sender sender) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (try! (ft-transfer? ybBTC amount sender recipient))
    (ok true)
  )
)

;; ============================================================
;; INITIALIZATION
;; ============================================================

(begin
  (var-set last-emission-block stacks-block-height)
  (var-set global-emission-index u0)
  (var-set total-weighted-lp u0)
)
