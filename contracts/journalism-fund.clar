;; Ethical Journalism Fund Smart Contract
;; A decentralized platform for rewarding accurate, verifiable journalism in underrepresented regions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-stake (err u103))
(define-constant err-not-verifier (err u104))
(define-constant err-already-verified (err u105))
(define-constant err-not-verified (err u106))
(define-constant err-insufficient-funds (err u107))
(define-constant err-paused (err u108))
(define-constant err-invalid-region (err u109))
(define-constant err-already-claimed (err u110))
(define-constant err-verification-incomplete (err u111))
(define-constant err-invalid-amount (err u112))
(define-constant err-stake-locked (err u113))
(define-constant err-invalid-vote (err u114))

;; Minimum stake required to become a verifier (1000 tokens)
(define-data-var minimum-verifier-stake uint u1000000000)

;; Base reward per verified report (500 tokens)
(define-data-var base-report-reward uint u500000000)

;; Percentage of report reward that verifiers earn (10%)
(define-data-var verifier-reward-percentage uint u10)

;; Minimum verifications required to approve a report
(define-data-var required-verifications uint u3)

;; Contract pause status for emergency situations
(define-data-var contract-paused bool false)

;; Total fund pool balance
(define-data-var fund-pool-balance uint u0)

;; Report counter for unique IDs
(define-data-var report-counter uint u0)

;; Regional budget allocations (string key for region name)
(define-map regional-budgets
  { region: (string-ascii 50) }
  { allocated: uint, spent: uint }
)

;; Journalist profiles
(define-map journalists
  { journalist: principal }
  {
    reports-submitted: uint,
    reports-verified: uint,
    reputation-score: uint,
    primary-region: (string-ascii 50),
    total-earned: uint,
    join-block: uint
  }
)

;; Verifier profiles
(define-map verifiers
  { verifier: principal }
  {
    staked-amount: uint,
    verifications-performed: uint,
    correct-verifications: uint,
    total-rewards: uint,
    stake-locked-until: uint
  }
)

;; Report data structure
(define-map reports
  { report-id: uint }
  {
    journalist: principal,
    content-hash: (string-ascii 64),
    region: (string-ascii 50),
    submission-block: uint,
    verification-status: (string-ascii 20),
    approve-votes: uint,
    reject-votes: uint,
    reward-amount: uint,
    reward-claimed: bool
  }
)

;; Track individual verifier votes on reports
(define-map verification-votes
  { report-id: uint, verifier: principal }
  { vote: bool, vote-block: uint }
)

;; Fund contributions tracking
(define-map contributor-totals
  { contributor: principal }
  { total-contributed: uint }
)

;; Read-only functions

(define-read-only (get-journalist-profile (journalist principal))
  (map-get? journalists { journalist: journalist })
)

(define-read-only (get-verifier-profile (verifier principal))
  (map-get? verifiers { verifier: verifier })
)

(define-read-only (get-report (report-id uint))
  (map-get? reports { report-id: report-id })
)

(define-read-only (get-verification-vote (report-id uint) (verifier principal))
  (map-get? verification-votes { report-id: report-id, verifier: verifier })
)

(define-read-only (get-regional-budget (region (string-ascii 50)))
  (map-get? regional-budgets { region: region })
)

(define-read-only (get-fund-balance)
  (ok (var-get fund-pool-balance))
)

(define-read-only (get-minimum-stake)
  (ok (var-get minimum-verifier-stake))
)

(define-read-only (get-base-reward)
  (ok (var-get base-report-reward))
)

(define-read-only (get-required-verifications)
  (ok (var-get required-verifications))
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

(define-read-only (get-report-counter)
  (ok (var-get report-counter))
)

(define-read-only (calculate-verifier-accuracy (verifier principal))
  (let
    (
      (verifier-data (unwrap! (map-get? verifiers { verifier: verifier }) (err u0)))
      (total-verifications (get verifications-performed verifier-data))
      (correct-verifications (get correct-verifications verifier-data))
    )
    (if (is-eq total-verifications u0)
      (ok u0)
      (ok (/ (* correct-verifications u100) total-verifications))
    )
  )
)

(define-read-only (get-contributor-total (contributor principal))
  (map-get? contributor-totals { contributor: contributor })
)

;; Public functions

;; Initialize journalist profile
(define-public (register-journalist (primary-region (string-ascii 50)))
  (let
    (
      (journalist tx-sender)
    )
    (asserts! (is-none (map-get? journalists { journalist: journalist })) err-already-exists)
    (asserts! (not (var-get contract-paused)) err-paused)
    (ok (map-set journalists
      { journalist: journalist }
      {
        reports-submitted: u0,
        reports-verified: u0,
        reputation-score: u100,
        primary-region: primary-region,
        total-earned: u0,
        join-block: stacks-block-height
      }
    ))
  )
)

;; Submit a new journalism report
(define-public (submit-report (content-hash (string-ascii 64)) (region (string-ascii 50)))
  (let
    (
      (journalist tx-sender)
      (new-report-id (+ (var-get report-counter) u1))
      (journalist-data (unwrap! (map-get? journalists { journalist: journalist }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (> (len content-hash) u0) err-invalid-amount)
    (asserts! (> (len region) u0) err-invalid-region)
    
    ;; Create report entry
    (map-set reports
      { report-id: new-report-id }
      {
        journalist: journalist,
        content-hash: content-hash,
        region: region,
        submission-block: stacks-block-height,
        verification-status: "pending",
        approve-votes: u0,
        reject-votes: u0,
        reward-amount: (var-get base-report-reward),
        reward-claimed: false
      }
    )
    
    ;; Update journalist stats
    (map-set journalists
      { journalist: journalist }
      (merge journalist-data { reports-submitted: (+ (get reports-submitted journalist-data) u1) })
    )
    
    ;; Increment report counter
    (var-set report-counter new-report-id)
    (ok new-report-id)
  )
)

;; Stake tokens to become a verifier
(define-public (stake-as-verifier (stake-amount uint))
  (let
    (
      (verifier tx-sender)
      (min-stake (var-get minimum-verifier-stake))
      (existing-verifier (map-get? verifiers { verifier: verifier }))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (>= stake-amount min-stake) err-insufficient-stake)
    
    (if (is-some existing-verifier)
      ;; Add to existing stake
      (let
        (
          (verifier-data (unwrap-panic existing-verifier))
        )
        (map-set verifiers
          { verifier: verifier }
          (merge verifier-data {
            staked-amount: (+ (get staked-amount verifier-data) stake-amount),
            stake-locked-until: (+ stacks-block-height u144)
          })
        )
        (ok true)
      )
      ;; Create new verifier profile
      (begin
        (map-set verifiers
          { verifier: verifier }
          {
            staked-amount: stake-amount,
            verifications-performed: u0,
            correct-verifications: u0,
            total-rewards: u0,
            stake-locked-until: (+ stacks-block-height u144)
          }
        )
        (ok true)
      )
    )
  )
)

;; Verify a report (vote approve or reject)
(define-public (verify-report (report-id uint) (approve bool))
  (let
    (
      (verifier tx-sender)
      (report-data (unwrap! (map-get? reports { report-id: report-id }) err-not-found))
      (verifier-data (unwrap! (map-get? verifiers { verifier: verifier }) err-not-verifier))
      (existing-vote (map-get? verification-votes { report-id: report-id, verifier: verifier }))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-none existing-vote) err-already-verified)
    (asserts! (is-eq (get verification-status report-data) "pending") err-already-verified)
    
    ;; Record the vote
    (map-set verification-votes
      { report-id: report-id, verifier: verifier }
      { vote: approve, vote-block: stacks-block-height }
    )
    
    ;; Update report vote counts
    (let
      (
        (new-approve-votes (if approve (+ (get approve-votes report-data) u1) (get approve-votes report-data)))
        (new-reject-votes (if approve (get reject-votes report-data) (+ (get reject-votes report-data) u1)))
        (total-votes (+ new-approve-votes new-reject-votes))
        (required-votes (var-get required-verifications))
      )
      (map-set reports
        { report-id: report-id }
        (merge report-data {
          approve-votes: new-approve-votes,
          reject-votes: new-reject-votes
        })
      )
      
      ;; Update verifier stats
      (map-set verifiers
        { verifier: verifier }
        (merge verifier-data {
          verifications-performed: (+ (get verifications-performed verifier-data) u1)
        })
      )
      
      ;; Check if verification is complete
      (if (>= total-votes required-votes)
        (finalize-verification report-id new-approve-votes new-reject-votes)
        (ok true)
      )
    )
  )
)

;; Finalize report verification status
(define-private (finalize-verification (report-id uint) (approve-votes uint) (reject-votes uint))
  (let
    (
      (report-data (unwrap! (map-get? reports { report-id: report-id }) err-not-found))
      (journalist (get journalist report-data))
      (journalist-data (unwrap! (map-get? journalists { journalist: journalist }) err-not-found))
      (verified (> approve-votes reject-votes))
    )
    ;; Update report status
    (map-set reports
      { report-id: report-id }
      (merge report-data {
        verification-status: (if verified "verified" "rejected")
      })
    )
    
    ;; Update journalist stats if verified
    (if verified
      (begin
        (map-set journalists
          { journalist: journalist }
          (merge journalist-data {
            reports-verified: (+ (get reports-verified journalist-data) u1),
            reputation-score: (+ (get reputation-score journalist-data) u10)
          })
        )
        (ok true)
      )
      (ok true)
    )
  )
)

;; Claim reward for verified report
(define-public (claim-reward (report-id uint))
  (let
    (
      (journalist tx-sender)
      (report-data (unwrap! (map-get? reports { report-id: report-id }) err-not-found))
      (journalist-data (unwrap! (map-get? journalists { journalist: journalist }) err-not-found))
      (reward-amount (get reward-amount report-data))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (is-eq (get journalist report-data) journalist) err-owner-only)
    (asserts! (is-eq (get verification-status report-data) "verified") err-not-verified)
    (asserts! (not (get reward-claimed report-data)) err-already-claimed)
    (asserts! (>= (var-get fund-pool-balance) reward-amount) err-insufficient-funds)
    
    ;; Mark reward as claimed
    (map-set reports
      { report-id: report-id }
      (merge report-data { reward-claimed: true })
    )
    
    ;; Update journalist earnings
    (map-set journalists
      { journalist: journalist }
      (merge journalist-data {
        total-earned: (+ (get total-earned journalist-data) reward-amount)
      })
    )
    
    ;; Update fund pool
    (var-set fund-pool-balance (- (var-get fund-pool-balance) reward-amount))
    
    ;; Update regional budget spending
    (let
      (
        (region (get region report-data))
        (regional-data (default-to { allocated: u0, spent: u0 } (map-get? regional-budgets { region: region })))
      )
      (map-set regional-budgets
        { region: region }
        { allocated: (get allocated regional-data), spent: (+ (get spent regional-data) reward-amount) }
      )
    )
    
    (ok reward-amount)
  )
)

;; Withdraw verifier stake
(define-public (withdraw-stake (amount uint))
  (let
    (
      (verifier tx-sender)
      (verifier-data (unwrap! (map-get? verifiers { verifier: verifier }) err-not-verifier))
      (staked-amount (get staked-amount verifier-data))
      (locked-until (get stake-locked-until verifier-data))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (<= amount staked-amount) err-insufficient-stake)
    (asserts! (>= stacks-block-height locked-until) err-stake-locked)
    
    (map-set verifiers
      { verifier: verifier }
      (merge verifier-data {
        staked-amount: (- staked-amount amount)
      })
    )
    (ok amount)
  )
)

;; Contribute tokens to the fund pool
(define-public (contribute-to-fund (amount uint))
  (let
    (
      (contributor tx-sender)
      (existing-total (default-to { total-contributed: u0 } (map-get? contributor-totals { contributor: contributor })))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Update fund pool
    (var-set fund-pool-balance (+ (var-get fund-pool-balance) amount))
    
    ;; Track contributor
    (map-set contributor-totals
      { contributor: contributor }
      { total-contributed: (+ (get total-contributed existing-total) amount) }
    )
    (ok true)
  )
)

;; Allocate budget for a specific region
(define-public (allocate-regional-budget (region (string-ascii 50)) (amount uint))
  (let
    (
      (existing-budget (default-to { allocated: u0, spent: u0 } (map-get? regional-budgets { region: region })))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (> amount u0) err-invalid-amount)
    
    (ok (map-set regional-budgets
      { region: region }
      { allocated: amount, spent: (get spent existing-budget) }
    ))
  )
)

;; Update journalist primary region
(define-public (update-primary-region (new-region (string-ascii 50)))
  (let
    (
      (journalist tx-sender)
      (journalist-data (unwrap! (map-get? journalists { journalist: journalist }) err-not-found))
    )
    (asserts! (not (var-get contract-paused)) err-paused)
    (asserts! (> (len new-region) u0) err-invalid-region)
    
    (ok (map-set journalists
      { journalist: journalist }
      (merge journalist-data { primary-region: new-region })
    ))
  )
)

;; Administrative functions

(define-public (set-minimum-stake (new-minimum uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-minimum u0) err-invalid-amount)
    (ok (var-set minimum-verifier-stake new-minimum))
  )
)

(define-public (set-base-reward (new-reward uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-reward u0) err-invalid-amount)
    (ok (var-set base-report-reward new-reward))
  )
)

(define-public (set-required-verifications (new-required uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-required u0) err-invalid-amount)
    (ok (var-set required-verifications new-required))
  )
)

(define-public (set-verifier-reward-percentage (new-percentage uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-percentage u100) err-invalid-amount)
    (ok (var-set verifier-reward-percentage new-percentage))
  )
)

(define-public (emergency-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-paused true))
  )
)

(define-public (resume-operations)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-paused false))
  )
)

;; title: journalism-fund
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

