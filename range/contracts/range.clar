;; ============================================================
;;   ___  _ __ __ _ _ __   __ _  ___  |  ___|__ | _____      __
;;  / _ \| '__/ _` | '_ \ / _` |/ _ \ | |_ / _ \| \ \ /\ / /
;; | (_) | | | (_| | | | | (_| |  __/ |  _| (_) | |\ V  V /
;;  \___/|_|  \__,_|_| |_|\__, |\___| |_|  \___/|_| \_/\_/
;;                          |___/
;;
;; OrangeFlow - Bitcoin DCA Protocol on Stacks
;; Automate recurring BTC purchases using STX, powered by Clarity.
;;
;; Core Flow:
;;   1. User deposits STX into the contract
;;   2. User creates a DCA plan (amount-per-run + interval in BTC blocks)
;;   3. A keeper bot (or anyone) calls execute-dca when interval elapses
;;   4. Contract swaps STX -> sBTC via integrated DEX and credits user
;;   5. User can withdraw sBTC anytime
;; ============================================================

;; ============================================================
;; DEX Trait (inline)
;; ============================================================

(define-trait dex-trait
  (
    (swap-exact-stx-for-sbtc (uint principal) (response uint uint))
    (get-quote (uint) (response uint uint))
  )
)

;; ============================================================
;; Constants
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

;; Errors
(define-constant ERR-NOT-AUTHORIZED       (err u100))
(define-constant ERR-PLAN-NOT-FOUND       (err u101))
(define-constant ERR-INSUFFICIENT-BALANCE (err u102))
(define-constant ERR-INVALID-AMOUNT       (err u103))
(define-constant ERR-INTERVAL-TOO-SHORT   (err u104))
(define-constant ERR-TOO-EARLY            (err u105))
(define-constant ERR-PLAN-EXISTS          (err u106))
(define-constant ERR-PLAN-NOT-ACTIVE      (err u107))
(define-constant ERR-ZERO-BALANCE         (err u108))
(define-constant ERR-PAUSED               (err u109))
(define-constant ERR-INVALID-FEE          (err u110))

;; Plan statuses
(define-constant STATUS-ACTIVE    u1)
(define-constant STATUS-PAUSED    u2)
(define-constant STATUS-CANCELLED u3)

;; Config
(define-constant MIN-INTERVAL  u144)      ;; ~1 Bitcoin day (~144 blocks)
(define-constant MIN-AMOUNT    u1000000)  ;; 1 STX minimum per execution
(define-constant MAX-FEE-BPS   u500)      ;; 5% max protocol fee cap

;; ============================================================
;; Storage
;; ============================================================

(define-map dca-plans
  principal
  {
    amount-per-interval:  uint,
    interval-blocks:      uint,
    last-executed-block:  uint,
    total-stx-deposited:  uint,
    total-stx-spent:      uint,
    total-sbtc-received:  uint,
    executions:           uint,
    status:               uint,
    created-at:           uint
  }
)

(define-map stx-balances principal uint)
(define-map sbtc-balances principal uint)

(define-data-var protocol-paused   bool  false)
(define-data-var fee-bps           uint  u30)
(define-data-var treasury          principal CONTRACT-OWNER)
(define-data-var total-plans-ever  uint  u0)
(define-data-var total-stx-volume  uint  u0)
(define-data-var total-sbtc-out    uint  u0)

(define-map approved-dex principal bool)

;; ============================================================
;; Read-only helpers
;; ============================================================

(define-read-only (get-plan (user principal))
  (map-get? dca-plans user))

(define-read-only (get-stx-balance (user principal))
  (default-to u0 (map-get? stx-balances user)))

(define-read-only (get-sbtc-balance (user principal))
  (default-to u0 (map-get? sbtc-balances user)))

(define-read-only (get-protocol-stats)
  {
    paused:           (var-get protocol-paused),
    fee-bps:          (var-get fee-bps),
    treasury:         (var-get treasury),
    total-plans-ever: (var-get total-plans-ever),
    total-stx-volume: (var-get total-stx-volume),
    total-sbtc-out:   (var-get total-sbtc-out)
  }
)

(define-read-only (is-dex-approved (dex principal))
  (default-to false (map-get? approved-dex dex)))

(define-read-only (is-executable (user principal))
  (match (map-get? dca-plans user)
    plan (and
           (is-eq (get status plan) STATUS-ACTIVE)
           (>= block-height
               (+ (get last-executed-block plan)
                  (get interval-blocks plan)))
           (>= (get-stx-balance user)
               (get amount-per-interval plan)))
    false))

(define-read-only (blocks-until-next-execution (user principal))
  (match (map-get? dca-plans user)
    plan
      (let ((next-block (+ (get last-executed-block plan)
                           (get interval-blocks plan))))
        (if (>= block-height next-block)
          u0
          (- next-block block-height)))
    u0))

;; ============================================================
;; Internal helpers
;; ============================================================

(define-private (calculate-fee (amount uint))
  (/ (* amount (var-get fee-bps)) u10000))

(define-private (add-stx-balance (user principal) (amount uint))
  (map-set stx-balances user (+ (get-stx-balance user) amount)))

(define-private (subtract-stx-balance (user principal) (amount uint))
  (let ((current (get-stx-balance user)))
    (asserts! (>= current amount) ERR-INSUFFICIENT-BALANCE)
    (map-set stx-balances user (- current amount))
    (ok true)))

(define-private (add-sbtc-balance (user principal) (amount uint))
  (map-set sbtc-balances user (+ (get-sbtc-balance user) amount)))

;; ============================================================
;; User actions
;; ============================================================

(define-public (deposit (amount uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED)
    (asserts! (>= amount MIN-AMOUNT) ERR-INVALID-AMOUNT)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (add-stx-balance tx-sender amount)
    (print { event: "deposit", user: tx-sender, amount: amount, block: block-height })
    (ok amount)))

(define-public (withdraw-stx (amount uint))
  (begin
    (asserts! (>= (get-stx-balance tx-sender) amount) ERR-INSUFFICIENT-BALANCE)
    (try! (subtract-stx-balance tx-sender amount))
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    (print { event: "withdraw-stx", user: tx-sender, amount: amount, block: block-height })
    (ok amount)))

(define-public (withdraw-sbtc (amount uint))
  (let ((balance (get-sbtc-balance tx-sender)))
    (asserts! (> balance u0) ERR-ZERO-BALANCE)
    (asserts! (>= balance amount) ERR-INSUFFICIENT-BALANCE)
    (map-set sbtc-balances tx-sender (- balance amount))
    ;; TODO: (try! (contract-call? .sbtc-token transfer amount (as-contract tx-sender) tx-sender none))
    (var-set total-sbtc-out (+ (var-get total-sbtc-out) amount))
    (print { event: "withdraw-sbtc", user: tx-sender, amount: amount, block: block-height })
    (ok amount)))

;; ============================================================
;; Plan management
;; ============================================================

(define-public (create-plan (amount-per-interval uint) (interval-blocks uint))
  (begin
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED)
    (asserts! (is-none (map-get? dca-plans tx-sender)) ERR-PLAN-EXISTS)
    (asserts! (>= amount-per-interval MIN-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (>= interval-blocks MIN-INTERVAL) ERR-INTERVAL-TOO-SHORT)
    (map-set dca-plans tx-sender {
      amount-per-interval:  amount-per-interval,
      interval-blocks:      interval-blocks,
      last-executed-block:  block-height,
      total-stx-deposited:  u0,
      total-stx-spent:      u0,
      total-sbtc-received:  u0,
      executions:           u0,
      status:               STATUS-ACTIVE,
      created-at:           block-height
    })
    (var-set total-plans-ever (+ (var-get total-plans-ever) u1))
    (print { event: "plan-created", user: tx-sender, amount-per-interval: amount-per-interval, interval-blocks: interval-blocks, block: block-height })
    (ok true)))

(define-public (update-plan (new-amount-per-interval uint) (new-interval-blocks uint))
  (let ((plan (unwrap! (map-get? dca-plans tx-sender) ERR-PLAN-NOT-FOUND)))
    (asserts! (not (is-eq (get status plan) STATUS-CANCELLED)) ERR-PLAN-NOT-ACTIVE)
    (asserts! (>= new-amount-per-interval MIN-AMOUNT) ERR-INVALID-AMOUNT)
    (asserts! (>= new-interval-blocks MIN-INTERVAL) ERR-INTERVAL-TOO-SHORT)
    (map-set dca-plans tx-sender
      (merge plan { amount-per-interval: new-amount-per-interval, interval-blocks: new-interval-blocks }))
    (print { event: "plan-updated", user: tx-sender, block: block-height })
    (ok true)))

(define-public (pause-plan)
  (let ((plan (unwrap! (map-get? dca-plans tx-sender) ERR-PLAN-NOT-FOUND)))
    (asserts! (is-eq (get status plan) STATUS-ACTIVE) ERR-PLAN-NOT-ACTIVE)
    (map-set dca-plans tx-sender (merge plan { status: STATUS-PAUSED }))
    (print { event: "plan-paused", user: tx-sender, block: block-height })
    (ok true)))

(define-public (resume-plan)
  (let ((plan (unwrap! (map-get? dca-plans tx-sender) ERR-PLAN-NOT-FOUND)))
    (asserts! (is-eq (get status plan) STATUS-PAUSED) ERR-PLAN-NOT-ACTIVE)
    (map-set dca-plans tx-sender (merge plan { status: STATUS-ACTIVE }))
    (print { event: "plan-resumed", user: tx-sender, block: block-height })
    (ok true)))

(define-public (cancel-plan)
  (let ((plan (unwrap! (map-get? dca-plans tx-sender) ERR-PLAN-NOT-FOUND)))
    (asserts! (not (is-eq (get status plan) STATUS-CANCELLED)) ERR-PLAN-NOT-ACTIVE)
    (map-set dca-plans tx-sender (merge plan { status: STATUS-CANCELLED }))
    (print { event: "plan-cancelled", user: tx-sender, block: block-height })
    (ok true)))

;; ============================================================
;; DCA Execution
;; ============================================================

(define-public (execute-dca (user principal) (dex <dex-trait>))
  (let (
    (plan            (unwrap! (map-get? dca-plans user) ERR-PLAN-NOT-FOUND))
    (stx-balance     (get-stx-balance user))
    (swap-amount     (get amount-per-interval plan))
    (next-exec-block (+ (get last-executed-block plan) (get interval-blocks plan)))
    (fee             (calculate-fee swap-amount))
    (net-swap        (- swap-amount fee))
  )
    (asserts! (not (var-get protocol-paused)) ERR-PAUSED)
    (asserts! (is-eq (get status plan) STATUS-ACTIVE) ERR-PLAN-NOT-ACTIVE)
    (asserts! (>= block-height next-exec-block) ERR-TOO-EARLY)
    (asserts! (>= stx-balance swap-amount) ERR-INSUFFICIENT-BALANCE)
    (asserts! (is-dex-approved (contract-of dex)) ERR-NOT-AUTHORIZED)
    (try! (subtract-stx-balance user swap-amount))
    (try! (as-contract (stx-transfer? fee tx-sender (var-get treasury))))
    (let ((sbtc-received (try! (contract-call? dex swap-exact-stx-for-sbtc net-swap user))))
      (add-sbtc-balance user sbtc-received)
      (map-set dca-plans user
        (merge plan {
          last-executed-block: block-height,
          total-stx-spent:     (+ (get total-stx-spent plan) swap-amount),
          total-sbtc-received: (+ (get total-sbtc-received plan) sbtc-received),
          executions:          (+ (get executions plan) u1)
        }))
      (var-set total-stx-volume (+ (var-get total-stx-volume) swap-amount))
      (print { event: "dca-executed", user: user, stx-spent: swap-amount, fee-taken: fee, sbtc-received: sbtc-received, block: block-height })
      (ok sbtc-received))))

;; ============================================================
;; Admin
;; ============================================================

(define-public (set-fee-bps (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (<= new-fee MAX-FEE-BPS) ERR-INVALID-FEE)
    (var-set fee-bps new-fee)
    (ok new-fee)))

(define-public (set-treasury (new-treasury principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set treasury new-treasury)
    (ok new-treasury)))

(define-public (approve-dex (dex principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set approved-dex dex true)
    (ok true)))

(define-public (revoke-dex (dex principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set approved-dex dex false)
    (ok true)))

(define-public (set-protocol-paused (paused bool))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set protocol-paused paused)
    (print { event: "protocol-pause-changed", paused: paused, block: block-height })
    (ok paused)))