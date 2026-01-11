;; Automated Market Maker Protocol with Multi-Curve Liquidity Pools Contract
;; A decentralized exchange protocol featuring automated market making with configurable bonding curves,
;; liquidity mining incentives, and time-locked token staking. Supports constant product, linear, and
;; exponential pricing models with dynamic fee structures and yield generation for liquidity providers.

;; Transaction error codes
(define-constant ERR-UNAUTHORIZED-ACCESS (err u1000))
(define-constant ERR-INSUFFICIENT-BALANCE (err u1001))
(define-constant ERR-INVALID-AMOUNT (err u1002))
(define-constant ERR-POOL-NOT-EXISTS (err u1003))
(define-constant ERR-POOL-ALREADY-EXISTS (err u1004))
(define-constant ERR-SLIPPAGE-EXCEEDED (err u1005))
(define-constant ERR-INSUFFICIENT-LIQUIDITY (err u1006))
(define-constant ERR-INVALID-TOKEN-PAIR (err u1007))
(define-constant ERR-STAKING-PERIOD-NOT-ENDED (err u1008))
(define-constant ERR-NO-STAKE-FOUND (err u1009))
(define-constant ERR-INVALID-CURVE-PARAMETERS (err u1010))
(define-constant ERR-ZERO-LIQUIDITY (err u1011))
(define-constant ERR-INVALID-FEE-RATE (err u1012))
(define-constant ERR-PAUSED-PROTOCOL (err u1013))
(define-constant ERR-INVALID-POOL-ID (err u1014))
(define-constant ERR-DEADLINE-EXCEEDED (err u1015))
(define-constant ERR-ARITHMETIC-OVERFLOW (err u1016))
(define-constant ERR-INVALID-CURVE-TYPE (err u1017))

;; Protocol configuration constants
(define-constant contract-administrator tx-sender)
(define-constant basis-points-scale u10000)
(define-constant minimum-initial-liquidity u1000)
(define-constant maximum-pool-capacity u1000)
(define-constant annual-staking-yield-bps u500)
(define-constant curve-calculation-multiplier u1000000)
(define-constant maximum-unsigned-integer u340282366920938463463374607431768211455)
(define-constant maximum-transaction-size u1000000000000000000)
(define-constant maximum-lock-duration u525600)
(define-constant minimum-lock-duration u144)

;; Protocol state variables
(define-data-var emergency-pause-active bool false)
(define-data-var total-pools-created uint u0)
(define-data-var accumulated-protocol-fees uint u0)
(define-data-var default-trading-fee-bps uint u30)

;; Liquidity pool registry
(define-map liquidity-pools
  { pool-identifier: uint }
  {
    primary-token: principal,
    secondary-token: principal,
    primary-reserve: uint,
    secondary-reserve: uint,
    outstanding-lp-tokens: uint,
    pool-fee-rate: uint,
    pricing-curve-model: (string-ascii 10),
    curve-alpha-parameter: uint,
    curve-beta-parameter: uint,
    creation-block-height: uint,
    pool-active-status: bool
  }
)

;; Liquidity provider share tracking
(define-map provider-shares
  { liquidity-provider: principal, pool-identifier: uint }
  {
    share-token-balance: uint,
    most-recent-deposit-height: uint,
    total-rewards-accumulated: uint
  }
)

;; Time-locked staking registry
(define-map locked-stakes
  { stake-owner: principal, stake-identifier: uint }
  {
    locked-token-amount: uint,
    staked-token-address: principal,
    unlock-block-height: uint,
    applied-reward-rate: uint,
    stake-creation-height: uint
  }
)

;; User stake position counter
(define-map user-total-stakes
  { account-holder: principal }
  { stake-position-count: uint }
)

;; Pool-specific token reserves
(define-map reserve-balances
  { pool-identifier: uint, token-address: principal }
  { current-balance: uint }
)

;; Token pair to pool mapping
(define-map registered-trading-pairs
  { primary-token: principal, secondary-token: principal }
  { assigned-pool-id: uint, pair-is-active: bool }
)

;; Protocol fee accumulation by token
(define-map collected-fees-by-token
  { token-address: principal }
  { accumulated-amount: uint }
)

;; Validates caller is contract administrator
(define-private (caller-is-administrator)
  (is-eq tx-sender contract-administrator)
)

;; Generates incremented pool identifier
(define-private (generate-pool-identifier)
  (+ (var-get total-pools-created) u1)
)

;; Generates incremented stake identifier for user
(define-private (generate-stake-identifier (account-holder principal))
  (+ (default-to u0 (get stake-position-count (map-get? user-total-stakes { account-holder: account-holder }))) u1)
)

;; Performs overflow-safe multiplication
(define-private (checked-multiply (first-operand uint) (second-operand uint))
  (if (or (is-eq first-operand u0) (is-eq second-operand u0))
    (ok u0)
    (if (<= first-operand (/ maximum-unsigned-integer second-operand))
      (ok (* first-operand second-operand))
      ERR-ARITHMETIC-OVERFLOW
    )
  )
)

;; Performs overflow-safe addition
(define-private (checked-add (first-operand uint) (second-operand uint))
  (if (<= first-operand (- maximum-unsigned-integer second-operand))
    (ok (+ first-operand second-operand))
    ERR-ARITHMETIC-OVERFLOW
  )
)

;; Computes integer square root using Newton's method
(define-private (integer-square-root (input-number uint))
  (if (<= input-number u1)
    input-number
    (let (
      (iteration-start input-number)
      (iteration-one (/ (+ input-number u1) u2))
      (iteration-two (/ (+ iteration-one (/ input-number iteration-one)) u2))
      (iteration-three (/ (+ iteration-two (/ input-number iteration-two)) u2))
      (iteration-four (/ (+ iteration-three (/ input-number iteration-three)) u2))
      (iteration-five (/ (+ iteration-four (/ input-number iteration-four)) u2))
      (iteration-six (/ (+ iteration-five (/ input-number iteration-five)) u2))
      (iteration-seven (/ (+ iteration-six (/ input-number iteration-six)) u2))
      (iteration-eight (/ (+ iteration-seven (/ input-number iteration-seven)) u2))
      (iteration-nine (/ (+ iteration-eight (/ input-number iteration-eight)) u2))
      (converged-result (/ (+ iteration-nine (/ input-number iteration-nine)) u2))
    )
      converged-result
    )
  )
)

;; Calculates output tokens for constant product swap
(define-private (compute-output-amount (input-token-amount uint) (input-side-reserve uint) (output-side-reserve uint) (trading-fee-bps uint))
  (if (and (> input-token-amount u0) (<= input-token-amount maximum-transaction-size) (> input-side-reserve u0) (> output-side-reserve u0))
    (let (
      (deducted-fee-amount (/ (* input-token-amount trading-fee-bps) u10000))
      (net-input-after-fee (- input-token-amount deducted-fee-amount))
      (output-calculation-numerator (* net-input-after-fee output-side-reserve))
      (output-calculation-denominator (+ input-side-reserve net-input-after-fee))
    )
      (if (> output-calculation-denominator u0)
        (/ output-calculation-numerator output-calculation-denominator)
        u0
      )
    )
    u0
  )
)

;; Validates bonding curve type identifier
(define-private (is-valid-curve-model (curve-model-name (string-ascii 10)))
  (or 
    (is-eq curve-model-name "linear")
    (is-eq curve-model-name "exponential")
    (is-eq curve-model-name "constant")
  )
)

;; Computes token price using bonding curve formula
(define-private (apply-pricing-curve (token-quantity uint) (curve-model-name (string-ascii 10)) (alpha-param uint) (beta-param uint) (current-supply uint))
  (if (is-eq curve-model-name "linear")
    (/ (* token-quantity alpha-param) curve-calculation-multiplier)
    (if (is-eq curve-model-name "exponential")
      (let ((calculated-base-price (/ (* current-supply alpha-param) curve-calculation-multiplier)))
        (/ (* token-quantity (+ calculated-base-price beta-param)) curve-calculation-multiplier)
      )
      (/ (* token-quantity alpha-param) curve-calculation-multiplier)
    )
  )
)

;; Validates swap output against slippage tolerance
(define-private (meets-slippage-requirement (expected-output uint) (actual-output uint) (maximum-slippage-bps uint))
  (let ((calculated-slippage (if (> expected-output actual-output)
                   (/ (* (- expected-output actual-output) u10000) expected-output)
                   u0)))
    (<= calculated-slippage maximum-slippage-bps)
  )
)

;; Validates pool identifier is within valid range
(define-private (pool-identifier-is-valid (pool-identifier uint))
  (and (> pool-identifier u0) (<= pool-identifier (var-get total-pools-created)))
)

;; Validates both amounts are positive and within limits
(define-private (both-amounts-valid (first-amount uint) (second-amount uint))
  (and 
    (> first-amount u0) 
    (> second-amount u0)
    (<= first-amount maximum-transaction-size)
    (<= second-amount maximum-transaction-size)
  )
)

;; Validates single amount is positive and within limits
(define-private (amount-is-valid (amount-to-check uint))
  (and (> amount-to-check u0) (<= amount-to-check maximum-transaction-size))
)

;; Validates token is eligible for staking
(define-private (token-stakeable (token-to-check principal))
  (not (is-eq token-to-check (as-contract tx-sender)))
)

;; Updates pool reserves after liquidity operation
(define-private (modify-pool-reserves (pool-identifier uint) (updated-primary-reserve uint) (updated-secondary-reserve uint))
  (if (pool-identifier-is-valid pool-identifier)
    (match (map-get? liquidity-pools { pool-identifier: pool-identifier })
      existing-pool-data
      (ok (map-set liquidity-pools
        { pool-identifier: pool-identifier }
        (merge existing-pool-data {
          primary-reserve: updated-primary-reserve,
          secondary-reserve: updated-secondary-reserve
        })
      ))
      ERR-POOL-NOT-EXISTS
    )
    ERR-INVALID-POOL-ID
  )
)

;; Activates emergency protocol pause
(define-public (activate-emergency-pause)
  (begin
    (asserts! (caller-is-administrator) ERR-UNAUTHORIZED-ACCESS)
    (ok (var-set emergency-pause-active true))
  )
)

;; Deactivates emergency protocol pause
(define-public (deactivate-emergency-pause)
  (begin
    (asserts! (caller-is-administrator) ERR-UNAUTHORIZED-ACCESS)
    (ok (var-set emergency-pause-active false))
  )
)

;; Updates protocol-wide trading fee
(define-public (update-trading-fee (new-fee-basis-points uint))
  (begin
    (asserts! (caller-is-administrator) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (<= new-fee-basis-points basis-points-scale) ERR-INVALID-FEE-RATE)
    (ok (var-set default-trading-fee-bps new-fee-basis-points))
  )
)

;; Initializes new liquidity pool with bonding curve
(define-public (initialize-liquidity-pool 
  (first-token principal) 
  (second-token principal) 
  (first-token-amount uint) 
  (second-token-amount uint) 
  (pool-trading-fee-bps uint)
  (pricing-curve-type (string-ascii 10))
  (alpha-curve-param uint)
  (beta-curve-param uint)
)
  (let (
    (new-pool-id (generate-pool-identifier))
    (amounts-validated (both-amounts-valid first-token-amount second-token-amount))
    (reserve-product (unwrap! (checked-multiply first-token-amount second-token-amount) ERR-ARITHMETIC-OVERFLOW))
    (initial-share-tokens (integer-square-root reserve-product))
  )
    (asserts! (not (var-get emergency-pause-active)) ERR-PAUSED-PROTOCOL)
    (asserts! (not (is-eq first-token second-token)) ERR-INVALID-TOKEN-PAIR)
    (asserts! amounts-validated ERR-INVALID-AMOUNT)
    (asserts! (<= pool-trading-fee-bps basis-points-scale) ERR-INVALID-FEE-RATE)
    (asserts! (< (var-get total-pools-created) maximum-pool-capacity) ERR-INVALID-POOL-ID)
    (asserts! (is-none (map-get? registered-trading-pairs { primary-token: first-token, secondary-token: second-token })) ERR-POOL-ALREADY-EXISTS)
    (asserts! (is-none (map-get? registered-trading-pairs { primary-token: second-token, secondary-token: first-token })) ERR-POOL-ALREADY-EXISTS)
    (asserts! (>= initial-share-tokens minimum-initial-liquidity) ERR-ZERO-LIQUIDITY)
    (asserts! (is-valid-curve-model pricing-curve-type) ERR-INVALID-CURVE-TYPE)
    (asserts! (and (> alpha-curve-param u0) (<= alpha-curve-param curve-calculation-multiplier)) ERR-INVALID-CURVE-PARAMETERS)
    (asserts! (<= beta-curve-param curve-calculation-multiplier) ERR-INVALID-CURVE-PARAMETERS)

    (try! (stx-transfer? first-token-amount tx-sender (as-contract tx-sender)))
    (try! (stx-transfer? second-token-amount tx-sender (as-contract tx-sender)))

    (map-set liquidity-pools
      { pool-identifier: new-pool-id }
      {
        primary-token: first-token,
        secondary-token: second-token,
        primary-reserve: first-token-amount,
        secondary-reserve: second-token-amount,
        outstanding-lp-tokens: initial-share-tokens,
        pool-fee-rate: pool-trading-fee-bps,
        pricing-curve-model: pricing-curve-type,
        curve-alpha-parameter: alpha-curve-param,
        curve-beta-parameter: beta-curve-param,
        creation-block-height: block-height,
        pool-active-status: true
      }
    )

    (map-set provider-shares
      { liquidity-provider: tx-sender, pool-identifier: new-pool-id }
      {
        share-token-balance: initial-share-tokens,
        most-recent-deposit-height: block-height,
        total-rewards-accumulated: u0
      }
    )

    (map-set registered-trading-pairs
      { primary-token: first-token, secondary-token: second-token }
      { assigned-pool-id: new-pool-id, pair-is-active: true }
    )

    (var-set total-pools-created new-pool-id)
    (ok new-pool-id)
  )
)

;; Deposits tokens to pool and mints LP tokens
(define-public (deposit-liquidity (pool-identifier uint) (first-token-deposit uint) (second-token-deposit uint) (minimum-lp-tokens-expected uint))
  (begin
    (asserts! (not (var-get emergency-pause-active)) ERR-PAUSED-PROTOCOL)
    (asserts! (pool-identifier-is-valid pool-identifier) ERR-INVALID-POOL-ID)
    (asserts! (both-amounts-valid first-token-deposit second-token-deposit) ERR-INVALID-AMOUNT)
    
    (let (
      (current-pool-data (unwrap! (map-get? liquidity-pools { pool-identifier: pool-identifier }) ERR-POOL-NOT-EXISTS))
      (existing-provider-position (default-to 
        { share-token-balance: u0, most-recent-deposit-height: u0, total-rewards-accumulated: u0 }
        (map-get? provider-shares { liquidity-provider: tx-sender, pool-identifier: pool-identifier })
      ))
      (current-primary-reserve (get primary-reserve current-pool-data))
      (current-secondary-reserve (get secondary-reserve current-pool-data))
      (current-total-lp-supply (get outstanding-lp-tokens current-pool-data))
      (lp-tokens-from-primary (/ (* first-token-deposit current-total-lp-supply) current-primary-reserve))
      (lp-tokens-from-secondary (/ (* second-token-deposit current-total-lp-supply) current-secondary-reserve))
      (lp-tokens-to-mint (if (< lp-tokens-from-primary lp-tokens-from-secondary) lp-tokens-from-primary lp-tokens-from-secondary))
      (updated-primary-reserve (unwrap! (checked-add current-primary-reserve first-token-deposit) ERR-ARITHMETIC-OVERFLOW))
      (updated-secondary-reserve (unwrap! (checked-add current-secondary-reserve second-token-deposit) ERR-ARITHMETIC-OVERFLOW))
    )
      (asserts! (get pool-active-status current-pool-data) ERR-POOL-NOT-EXISTS)
      (asserts! (>= lp-tokens-to-mint minimum-lp-tokens-expected) ERR-SLIPPAGE-EXCEEDED)

      (try! (stx-transfer? first-token-deposit tx-sender (as-contract tx-sender)))
      (try! (stx-transfer? second-token-deposit tx-sender (as-contract tx-sender)))

      (try! (modify-pool-reserves pool-identifier updated-primary-reserve updated-secondary-reserve))

      (map-set liquidity-pools
        { pool-identifier: pool-identifier }
        (merge current-pool-data { outstanding-lp-tokens: (+ current-total-lp-supply lp-tokens-to-mint) })
      )

      (map-set provider-shares
        { liquidity-provider: tx-sender, pool-identifier: pool-identifier }
        {
          share-token-balance: (+ (get share-token-balance existing-provider-position) lp-tokens-to-mint),
          most-recent-deposit-height: block-height,
          total-rewards-accumulated: (get total-rewards-accumulated existing-provider-position)
        }
      )

      (ok lp-tokens-to-mint)
    )
  )
)

;; Withdraws tokens from pool by burning LP tokens
(define-public (withdraw-liquidity (pool-identifier uint) (lp-tokens-to-burn uint) (minimum-first-token uint) (minimum-second-token uint))
  (let (
    (current-pool-data (unwrap! (map-get? liquidity-pools { pool-identifier: pool-identifier }) ERR-POOL-NOT-EXISTS))
    (provider-position (unwrap! (map-get? provider-shares { liquidity-provider: tx-sender, pool-identifier: pool-identifier }) ERR-INSUFFICIENT-BALANCE))
    (current-primary-reserve (get primary-reserve current-pool-data))
    (current-secondary-reserve (get secondary-reserve current-pool-data))
    (current-total-lp-supply (get outstanding-lp-tokens current-pool-data))
    (first-token-withdrawal (/ (* lp-tokens-to-burn current-primary-reserve) current-total-lp-supply))
    (second-token-withdrawal (/ (* lp-tokens-to-burn current-secondary-reserve) current-total-lp-supply))
  )
    (asserts! (not (var-get emergency-pause-active)) ERR-PAUSED-PROTOCOL)
    (asserts! (pool-identifier-is-valid pool-identifier) ERR-INVALID-POOL-ID)
    (asserts! (> lp-tokens-to-burn u0) ERR-INVALID-AMOUNT)
    (asserts! (<= lp-tokens-to-burn (get share-token-balance provider-position)) ERR-INSUFFICIENT-BALANCE)
    (asserts! (and (>= first-token-withdrawal minimum-first-token) (>= second-token-withdrawal minimum-second-token)) ERR-SLIPPAGE-EXCEEDED)

    (try! (as-contract (stx-transfer? first-token-withdrawal tx-sender tx-sender)))
    (try! (as-contract (stx-transfer? second-token-withdrawal tx-sender tx-sender)))

    (try! (modify-pool-reserves pool-identifier (- current-primary-reserve first-token-withdrawal) (- current-secondary-reserve second-token-withdrawal)))

    (map-set liquidity-pools
      { pool-identifier: pool-identifier }
      (merge current-pool-data { outstanding-lp-tokens: (- current-total-lp-supply lp-tokens-to-burn) })
    )

    (map-set provider-shares
      { liquidity-provider: tx-sender, pool-identifier: pool-identifier }
      (merge provider-position { share-token-balance: (- (get share-token-balance provider-position) lp-tokens-to-burn) })
    )

    (ok { amount-a: first-token-withdrawal, amount-b: second-token-withdrawal })
  )
)

;; Executes token swap with slippage protection
(define-public (execute-token-swap 
  (pool-identifier uint) 
  (input-token-address principal) 
  (input-token-amount uint) 
  (minimum-output-expected uint)
  (transaction-deadline uint)
)
  (begin
    (asserts! (not (var-get emergency-pause-active)) ERR-PAUSED-PROTOCOL)
    (asserts! (pool-identifier-is-valid pool-identifier) ERR-INVALID-POOL-ID)
    (asserts! (and (> input-token-amount u0) (<= input-token-amount maximum-transaction-size)) ERR-INVALID-AMOUNT)
    (asserts! (<= block-height transaction-deadline) ERR-DEADLINE-EXCEEDED)
    
    (let (
      (current-pool-data (unwrap! (map-get? liquidity-pools { pool-identifier: pool-identifier }) ERR-POOL-NOT-EXISTS))
      (is-primary-token-input (is-eq input-token-address (get primary-token current-pool-data)))
      (input-side-reserve (if is-primary-token-input (get primary-reserve current-pool-data) (get secondary-reserve current-pool-data)))
      (output-side-reserve (if is-primary-token-input (get secondary-reserve current-pool-data) (get primary-reserve current-pool-data)))
      (calculated-output-amount (compute-output-amount input-token-amount input-side-reserve output-side-reserve (get pool-fee-rate current-pool-data)))
      (trading-fee-amount (/ (* input-token-amount (get pool-fee-rate current-pool-data)) u10000))
      (updated-input-reserve (+ input-side-reserve input-token-amount))
      (updated-output-reserve (- output-side-reserve calculated-output-amount))
    )
      (asserts! (get pool-active-status current-pool-data) ERR-POOL-NOT-EXISTS)
      (asserts! (> calculated-output-amount u0) ERR-INSUFFICIENT-LIQUIDITY)
      (asserts! (>= calculated-output-amount minimum-output-expected) ERR-SLIPPAGE-EXCEEDED)
      (asserts! (or (is-eq input-token-address (get primary-token current-pool-data)) (is-eq input-token-address (get secondary-token current-pool-data))) ERR-INVALID-TOKEN-PAIR)

      (try! (stx-transfer? input-token-amount tx-sender (as-contract tx-sender)))
      (try! (as-contract (stx-transfer? calculated-output-amount tx-sender tx-sender)))

      (if is-primary-token-input
        (try! (modify-pool-reserves pool-identifier updated-input-reserve updated-output-reserve))
        (try! (modify-pool-reserves pool-identifier updated-output-reserve updated-input-reserve))
      )

      (var-set accumulated-protocol-fees (+ (var-get accumulated-protocol-fees) trading-fee-amount))

      (ok calculated-output-amount)
    )
  )
)

;; Creates time-locked token stake with rewards
(define-public (create-locked-stake (token-to-stake principal) (stake-amount uint) (lock-duration-blocks uint))
  (begin
    (asserts! (not (var-get emergency-pause-active)) ERR-PAUSED-PROTOCOL)
    (asserts! (and (> stake-amount u0) (<= stake-amount maximum-transaction-size)) ERR-INVALID-AMOUNT)
    (asserts! (and (>= lock-duration-blocks minimum-lock-duration) (<= lock-duration-blocks maximum-lock-duration)) ERR-INVALID-AMOUNT)
    (asserts! (token-stakeable token-to-stake) ERR-INVALID-TOKEN-PAIR)
    
    (let (
      (new-stake-id (generate-stake-identifier tx-sender))
      (current-user-stake-count (default-to u0 (get stake-position-count (map-get? user-total-stakes { account-holder: tx-sender }))))
      (calculated-unlock-height (unwrap! (checked-add block-height lock-duration-blocks) ERR-ARITHMETIC-OVERFLOW))
    )
      (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))

      (map-set locked-stakes
        { stake-owner: tx-sender, stake-identifier: new-stake-id }
        {
          locked-token-amount: stake-amount,
          staked-token-address: token-to-stake,
          unlock-block-height: calculated-unlock-height,
          applied-reward-rate: annual-staking-yield-bps,
          stake-creation-height: block-height
        }
      )

      (map-set user-total-stakes
        { account-holder: tx-sender }
        { stake-position-count: (+ current-user-stake-count u1) }
      )

      (ok new-stake-id)
    )
  )
)

;; Releases locked stake and distributes rewards
(define-public (release-locked-stake (stake-identifier uint))
  (let (
    (stake-position (unwrap! (map-get? locked-stakes { stake-owner: tx-sender, stake-identifier: stake-identifier }) ERR-NO-STAKE-FOUND))
    (principal-staked-amount (get locked-token-amount stake-position))
    (required-unlock-height (get unlock-block-height stake-position))
    (stake-start-height (get stake-creation-height stake-position))
    (applicable-reward-rate (get applied-reward-rate stake-position))
    (total-blocks-staked (- block-height stake-start-height))
    (calculated-reward-amount (/ (* principal-staked-amount applicable-reward-rate total-blocks-staked) (* u10000 u144)))
  )
    (asserts! (not (var-get emergency-pause-active)) ERR-PAUSED-PROTOCOL)
    (asserts! (> stake-identifier u0) ERR-INVALID-AMOUNT)
    (asserts! (>= block-height required-unlock-height) ERR-STAKING-PERIOD-NOT-ENDED)

    (try! (as-contract (stx-transfer? principal-staked-amount tx-sender tx-sender)))
    (try! (as-contract (stx-transfer? calculated-reward-amount tx-sender tx-sender)))

    (map-delete locked-stakes { stake-owner: tx-sender, stake-identifier: stake-identifier })

    (ok { amount: principal-staked-amount, reward: calculated-reward-amount })
  )
)

;; Retrieves complete pool information
(define-read-only (fetch-pool-details (pool-identifier uint))
  (if (pool-identifier-is-valid pool-identifier)
    (map-get? liquidity-pools { pool-identifier: pool-identifier })
    none
  )
)

;; Retrieves liquidity provider position details
(define-read-only (fetch-provider-position (provider-address principal) (pool-identifier uint))
  (if (pool-identifier-is-valid pool-identifier)
    (map-get? provider-shares { liquidity-provider: provider-address, pool-identifier: pool-identifier })
    none
  )
)

;; Retrieves staking position information
(define-read-only (fetch-stake-details (staker-address principal) (stake-identifier uint))
  (if (> stake-identifier u0)
    (map-get? locked-stakes { stake-owner: staker-address, stake-identifier: stake-identifier })
    none
  )
)

;; Returns total pools created
(define-read-only (fetch-total-pools)
  (var-get total-pools-created)
)

;; Returns current protocol fee rate
(define-read-only (fetch-current-fee-rate)
  (var-get default-trading-fee-bps)
)

;; Checks if protocol is paused
(define-read-only (check-pause-status)
  (var-get emergency-pause-active)
)

;; Returns accumulated protocol fees
(define-read-only (fetch-accumulated-fees)
  (var-get accumulated-protocol-fees)
)

;; Calculates swap output without execution
(define-read-only (estimate-swap-output (pool-identifier uint) (input-token-address principal) (input-amount uint))
  (if (and (pool-identifier-is-valid pool-identifier) (amount-is-valid input-amount))
    (match (map-get? liquidity-pools { pool-identifier: pool-identifier })
      current-pool-data
      (let (
        (is-primary-token-input (is-eq input-token-address (get primary-token current-pool-data)))
        (input-side-reserve (if is-primary-token-input (get primary-reserve current-pool-data) (get secondary-reserve current-pool-data)))
        (output-side-reserve (if is-primary-token-input (get secondary-reserve current-pool-data) (get primary-reserve current-pool-data)))
      )
        (if (or (is-eq input-token-address (get primary-token current-pool-data)) (is-eq input-token-address (get secondary-token current-pool-data)))
          (ok (compute-output-amount input-amount input-side-reserve output-side-reserve (get pool-fee-rate current-pool-data)))
          ERR-INVALID-TOKEN-PAIR
        )
      )
      ERR-POOL-NOT-EXISTS
    )
    (if (pool-identifier-is-valid pool-identifier)
      ERR-INVALID-AMOUNT
      ERR-INVALID-POOL-ID
    )
  )
)

;; Retrieves trading pair information
(define-read-only (fetch-trading-pair-info (first-token-address principal) (second-token-address principal))
  (map-get? registered-trading-pairs { primary-token: first-token-address, secondary-token: second-token-address })
)