;; BatteryTrace - Battery Lifecycle Tokenization Contract
;; Tracks manufacturing origin and recycling metrics as composable environmental derivatives
;; Built for the Stacks blockchain using Clarity 2+

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED       (err u100))
(define-constant ERR-BATTERY-NOT-FOUND    (err u101))
(define-constant ERR-ALREADY-REGISTERED   (err u102))
(define-constant ERR-INVALID-STATUS       (err u103))
(define-constant ERR-INVALID-PARAM        (err u104))
(define-constant ERR-NOT-OWNER            (err u105))
(define-constant ERR-ALREADY-RECYCLED     (err u106))
(define-constant ERR-TRANSFER-FAILED      (err u107))
(define-constant ERR-DERIVATIVE-NOT-FOUND (err u108))
(define-constant ERR-INSUFFICIENT-BALANCE (err u109))
(define-constant ERR-OPERATOR-NOT-FOUND   (err u110))

;; Battery lifecycle statuses
(define-constant STATUS-MANUFACTURED u1)
(define-constant STATUS-IN-USE       u2)
(define-constant STATUS-DEGRADED     u3)
(define-constant STATUS-END-OF-LIFE  u4)
(define-constant STATUS-RECYCLED     u5)

;; Derivative types
(define-constant DERIV-CARBON-CREDIT   u1)
(define-constant DERIV-RECYCLE-REWARD  u2)
(define-constant DERIV-HEALTH-TOKEN    u3)

;; Scoring thresholds (basis points, 10000 = 100%)
(define-constant MAX-HEALTH-SCORE u10000)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Global counters
(define-data-var battery-nonce      uint u0)
(define-data-var derivative-nonce   uint u0)
(define-data-var total-batteries    uint u0)
(define-data-var total-recycled     uint u0)

;; Approved manufacturers / recyclers
(define-map approved-manufacturers principal bool)
(define-map approved-recyclers      principal bool)

;; Core battery record
(define-map batteries
  { battery-id: uint }
  {
    serial-number:       (string-ascii 64),
    manufacturer:        principal,
    chemistry-type:      (string-ascii 32),
    capacity-mwh:        uint,
    manufacture-block:   uint,
    manufacture-country: (string-ascii 3),
    current-owner:       principal,
    status:              uint,
    health-score:        uint,
    cycle-count:         uint,
    last-updated-block:  uint,
    is-recycled:         bool,
    recycler:            (optional principal),
    recycle-block:       (optional uint)
  }
)

;; Map serial number -> battery-id for uniqueness checks
(define-map serial-to-id (string-ascii 64) uint)

;; Battery ownership index
(define-map owner-battery-count principal uint)
(define-map owner-battery-index { owner: principal, idx: uint } uint)

;; Recycling metrics per battery
(define-map recycling-metrics
  { battery-id: uint }
  {
    recovered-lithium-g:   uint,
    recovered-cobalt-g:    uint,
    recovered-nickel-g:    uint,
    recovered-manganese-g: uint,
    co2-saved-grams:       uint,
    recycler:              principal,
    recycle-block:         uint,
    purity-score:          uint
  }
)

;; Environmental derivative tokens
(define-map derivatives
  { derivative-id: uint }
  {
    battery-id:     uint,
    deriv-type:     uint,
    amount:         uint,
    owner:          principal,
    issued-block:   uint,
    redeemed:       bool,
    redeemed-block: (optional uint)
  }
)

;; Derivative balance per (principal, type)
(define-map derivative-balances
  { holder: principal, deriv-type: uint }
  uint
)

;; Operator approvals: owner -> operator -> approved
(define-map operator-approvals
  { owner: principal, operator: principal }
  bool
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-approved-manufacturer (addr principal))
  (default-to false (map-get? approved-manufacturers addr))
)

(define-private (is-approved-recycler (addr principal))
  (default-to false (map-get? approved-recyclers addr))
)

(define-private (get-owner-count (owner principal))
  (default-to u0 (map-get? owner-battery-count owner))
)

(define-private (add-to-owner-index (owner principal) (battery-id uint))
  (let ((idx (get-owner-count owner)))
    (map-set owner-battery-index { owner: owner, idx: idx } battery-id)
    (map-set owner-battery-count owner (+ idx u1))
  )
)

(define-private (get-derivative-balance (holder principal) (deriv-type uint))
  (default-to u0 (map-get? derivative-balances { holder: holder, deriv-type: deriv-type }))
)

(define-private (add-derivative-balance (holder principal) (deriv-type uint) (amount uint))
  (map-set derivative-balances
    { holder: holder, deriv-type: deriv-type }
    (+ (get-derivative-balance holder deriv-type) amount)
  )
)

(define-private (sub-derivative-balance (holder principal) (deriv-type uint) (amount uint))
  (let ((bal (get-derivative-balance holder deriv-type)))
    (if (>= bal amount)
      (begin
        (map-set derivative-balances
          { holder: holder, deriv-type: deriv-type }
          (- bal amount)
        )
        (ok true)
      )
      ERR-INSUFFICIENT-BALANCE
    )
  )
)

;; Calculate carbon credits based on battery capacity and recycling purity
(define-private (calc-carbon-credits (capacity-mwh uint) (purity-score uint))
  (/ (* capacity-mwh purity-score) u10000)
)

;; Calculate recycle reward tokens from recovered material weights
;; Weights: lithium=3x, cobalt=5x, nickel=2x, manganese=1x
(define-private (calc-recycle-reward
    (lithium-g   uint)
    (cobalt-g    uint)
    (nickel-g    uint)
    (manganese-g uint))
  (+ (* lithium-g u3) (* cobalt-g u5) (* nickel-g u2) manganese-g)
)

;; ============================================================
;; ADMIN FUNCTIONS
;; ============================================================

(define-public (add-manufacturer (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set approved-manufacturers addr true)
    (ok true)
  )
)

(define-public (remove-manufacturer (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set approved-manufacturers addr false)
    (ok true)
  )
)

(define-public (add-recycler (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set approved-recyclers addr true)
    (ok true)
  )
)

(define-public (remove-recycler (addr principal))
  (begin
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set approved-recyclers addr false)
    (ok true)
  )
)

;; ============================================================
;; BATTERY REGISTRATION
;; ============================================================

;; Register a new battery on-chain. Only approved manufacturers may call this.
(define-public (register-battery
    (serial-number       (string-ascii 64))
    (chemistry-type      (string-ascii 32))
    (capacity-mwh        uint)
    (manufacture-country (string-ascii 3))
    (initial-owner       principal))
  (let (
    (caller tx-sender)
    (new-id (+ (var-get battery-nonce) u1))
  )
    (asserts! (is-approved-manufacturer caller) ERR-NOT-AUTHORIZED)
    (asserts! (> (len serial-number) u0)        ERR-INVALID-PARAM)
    (asserts! (> capacity-mwh u0)               ERR-INVALID-PARAM)
    (asserts! (is-none (map-get? serial-to-id serial-number)) ERR-ALREADY-REGISTERED)

    (map-set batteries
      { battery-id: new-id }
      {
        serial-number:       serial-number,
        manufacturer:        caller,
        chemistry-type:      chemistry-type,
        capacity-mwh:        capacity-mwh,
        manufacture-block:   stacks-block-height,
        manufacture-country: manufacture-country,
        current-owner:       initial-owner,
        status:              STATUS-MANUFACTURED,
        health-score:        MAX-HEALTH-SCORE,
        cycle-count:         u0,
        last-updated-block:  stacks-block-height,
        is-recycled:         false,
        recycler:            none,
        recycle-block:       none
      }
    )

    (map-set serial-to-id serial-number new-id)
    (add-to-owner-index initial-owner new-id)
    (var-set battery-nonce new-id)
    (var-set total-batteries (+ (var-get total-batteries) u1))

    (print {
      event:      "battery-registered",
      battery-id: new-id,
      serial:     serial-number,
      owner:      initial-owner,
      block:      stacks-block-height
    })

    (ok new-id)
  )
)

;; ============================================================
;; BATTERY LIFECYCLE UPDATES
;; ============================================================

;; Update battery health score and cycle count.
;; Callable by the current owner or an approved operator.
(define-public (update-health
    (battery-id   uint)
    (health-score uint)
    (cycle-count  uint))
  (let (
    (battery (unwrap! (map-get? batteries { battery-id: battery-id }) ERR-BATTERY-NOT-FOUND))
    (caller  tx-sender)
  )
    (asserts! (not (get is-recycled battery))    ERR-ALREADY-RECYCLED)
    (asserts! (<= health-score MAX-HEALTH-SCORE) ERR-INVALID-PARAM)
    (asserts!
      (or
        (is-eq caller (get current-owner battery))
        (default-to false
          (map-get? operator-approvals
            { owner: (get current-owner battery), operator: caller }))
      )
      ERR-NOT-AUTHORIZED
    )

    (let ((new-status
      (if (<= health-score u2000)
        STATUS-END-OF-LIFE
        (if (<= health-score u5000)
          STATUS-DEGRADED
          (if (is-eq (get status battery) STATUS-MANUFACTURED)
            STATUS-IN-USE
            (get status battery)
          )
        )
      )
    ))
      (map-set batteries
        { battery-id: battery-id }
        (merge battery {
          health-score:       health-score,
          cycle-count:        cycle-count,
          status:             new-status,
          last-updated-block: stacks-block-height
        })
      )

      (print {
        event:        "health-updated",
        battery-id:   battery-id,
        health-score: health-score,
        cycle-count:  cycle-count,
        new-status:   new-status,
        block:        stacks-block-height
      })

      (ok new-status)
    )
  )
)

;; Transfer battery ownership to a new principal.
(define-public (transfer-battery (battery-id uint) (new-owner principal))
  (let (
    (battery (unwrap! (map-get? batteries { battery-id: battery-id }) ERR-BATTERY-NOT-FOUND))
    (caller  tx-sender)
  )
    (asserts! (not (get is-recycled battery)) ERR-ALREADY-RECYCLED)
    (asserts!
      (or
        (is-eq caller (get current-owner battery))
        (default-to false
          (map-get? operator-approvals
            { owner: (get current-owner battery), operator: caller }))
      )
      ERR-NOT-AUTHORIZED
    )

    (map-set batteries
      { battery-id: battery-id }
      (merge battery {
        current-owner:      new-owner,
        last-updated-block: stacks-block-height
      })
    )

    (add-to-owner-index new-owner battery-id)

    (print {
      event:      "battery-transferred",
      battery-id: battery-id,
      from:       (get current-owner battery),
      to:         new-owner,
      block:      stacks-block-height
    })

    (ok true)
  )
)

;; Approve or revoke a third-party operator to act on the caller's batteries.
(define-public (set-operator-approval (operator principal) (approved bool))
  (begin
    (map-set operator-approvals { owner: tx-sender, operator: operator } approved)
    (print {
      event:    "operator-approval",
      owner:    tx-sender,
      operator: operator,
      approved: approved
    })
    (ok true)
  )
)

;; ============================================================
;; RECYCLING
;; ============================================================

;; Submit a battery for recycling with recovered material data.
;; Only approved recyclers may call this, and only for degraded or end-of-life batteries.
(define-public (recycle-battery
    (battery-id            uint)
    (recovered-lithium-g   uint)
    (recovered-cobalt-g    uint)
    (recovered-nickel-g    uint)
    (recovered-manganese-g uint)
    (co2-saved-grams       uint)
    (purity-score          uint))
  (let (
    (battery (unwrap! (map-get? batteries { battery-id: battery-id }) ERR-BATTERY-NOT-FOUND))
    (caller  tx-sender)
  )
    (asserts! (is-approved-recycler caller)       ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-recycled battery))     ERR-ALREADY-RECYCLED)
    (asserts! (<= purity-score MAX-HEALTH-SCORE)  ERR-INVALID-PARAM)
    (asserts!
      (or
        (is-eq (get status battery) STATUS-END-OF-LIFE)
        (is-eq (get status battery) STATUS-DEGRADED)
      )
      ERR-INVALID-STATUS
    )

    ;; Record material recovery data
    (map-set recycling-metrics
      { battery-id: battery-id }
      {
        recovered-lithium-g:   recovered-lithium-g,
        recovered-cobalt-g:    recovered-cobalt-g,
        recovered-nickel-g:    recovered-nickel-g,
        recovered-manganese-g: recovered-manganese-g,
        co2-saved-grams:       co2-saved-grams,
        recycler:              caller,
        recycle-block:         stacks-block-height,
        purity-score:          purity-score
      }
    )

    ;; Mark battery as recycled
    (map-set batteries
      { battery-id: battery-id }
      (merge battery {
        status:             STATUS-RECYCLED,
        is-recycled:        true,
        recycler:           (some caller),
        recycle-block:      (some stacks-block-height),
        last-updated-block: stacks-block-height
      })
    )

    (var-set total-recycled (+ (var-get total-recycled) u1))

    ;; Issue carbon credits to the battery owner
    (let ((carbon-amount (calc-carbon-credits (get capacity-mwh battery) purity-score)))
      (try! (issue-derivative battery-id DERIV-CARBON-CREDIT carbon-amount (get current-owner battery)))
    )

    ;; Issue recycle reward tokens to the recycler
    (let ((reward-amount (calc-recycle-reward
            recovered-lithium-g
            recovered-cobalt-g
            recovered-nickel-g
            recovered-manganese-g)))
      (try! (issue-derivative battery-id DERIV-RECYCLE-REWARD reward-amount caller))
    )

    (print {
      event:      "battery-recycled",
      battery-id: battery-id,
      recycler:   caller,
      co2-saved:  co2-saved-grams,
      purity:     purity-score,
      block:      stacks-block-height
    })

    (ok true)
  )
)

;; ============================================================
;; ENVIRONMENTAL DERIVATIVES
;; ============================================================

;; Internal: mint a derivative token and credit it to a recipient.
(define-private (issue-derivative
    (battery-id uint)
    (deriv-type uint)
    (amount     uint)
    (recipient  principal))
  (let ((new-id (+ (var-get derivative-nonce) u1)))
    (asserts! (> amount u0) ERR-INVALID-PARAM)

    (map-set derivatives
      { derivative-id: new-id }
      {
        battery-id:     battery-id,
        deriv-type:     deriv-type,
        amount:         amount,
        owner:          recipient,
        issued-block:   stacks-block-height,
        redeemed:       false,
        redeemed-block: none
      }
    )

    (add-derivative-balance recipient deriv-type amount)
    (var-set derivative-nonce new-id)

    (print {
      event:         "derivative-issued",
      derivative-id: new-id,
      battery-id:    battery-id,
      deriv-type:    deriv-type,
      amount:        amount,
      recipient:     recipient,
      block:         stacks-block-height
    })

    (ok new-id)
  )
)

;; Issue a health token for an active battery (manufacturer privilege).
(define-public (issue-health-token (battery-id uint))
  (let (
    (battery (unwrap! (map-get? batteries { battery-id: battery-id }) ERR-BATTERY-NOT-FOUND))
    (caller  tx-sender)
  )
    (asserts! (is-approved-manufacturer caller)            ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-recycled battery))              ERR-ALREADY-RECYCLED)
    (asserts! (is-eq (get manufacturer battery) caller)    ERR-NOT-AUTHORIZED)

    (let ((token-amount (get health-score battery)))
      (try! (issue-derivative battery-id DERIV-HEALTH-TOKEN token-amount (get current-owner battery)))
      (ok token-amount)
    )
  )
)

;; Transfer derivative token balance from caller to recipient.
(define-public (transfer-derivative
    (deriv-type uint)
    (amount     uint)
    (recipient  principal))
  (let ((caller tx-sender))
    (asserts! (> amount u0) ERR-INVALID-PARAM)
    (try! (sub-derivative-balance caller deriv-type amount))
    (add-derivative-balance recipient deriv-type amount)

    (print {
      event:      "derivative-transferred",
      deriv-type: deriv-type,
      amount:     amount,
      from:       caller,
      to:         recipient,
      block:      stacks-block-height
    })

    (ok true)
  )
)

;; Redeem (burn) a specific derivative token instance.
(define-public (redeem-derivative (derivative-id uint))
  (let (
    (deriv  (unwrap! (map-get? derivatives { derivative-id: derivative-id }) ERR-DERIVATIVE-NOT-FOUND))
    (caller tx-sender)
  )
    (asserts! (is-eq caller (get owner deriv)) ERR-NOT-AUTHORIZED)
    (asserts! (not (get redeemed deriv))        ERR-INVALID-STATUS)

    (try! (sub-derivative-balance caller (get deriv-type deriv) (get amount deriv)))

    (map-set derivatives
      { derivative-id: derivative-id }
      (merge deriv {
        redeemed:       true,
        redeemed-block: (some stacks-block-height)
      })
    )

    (print {
      event:         "derivative-redeemed",
      derivative-id: derivative-id,
      deriv-type:    (get deriv-type deriv),
      amount:        (get amount deriv),
      redeemer:      caller,
      block:         stacks-block-height
    })

    (ok (get amount deriv))
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

(define-read-only (get-battery (battery-id uint))
  (map-get? batteries { battery-id: battery-id })
)

(define-read-only (get-battery-by-serial (serial-number (string-ascii 64)))
  (match (map-get? serial-to-id serial-number)
    id   (map-get? batteries { battery-id: id })
    none
  )
)

(define-read-only (get-recycling-metrics (battery-id uint))
  (map-get? recycling-metrics { battery-id: battery-id })
)

(define-read-only (get-derivative (derivative-id uint))
  (map-get? derivatives { derivative-id: derivative-id })
)

(define-read-only (get-derivative-balance-of (holder principal) (deriv-type uint))
  (get-derivative-balance holder deriv-type)
)

(define-read-only (get-owner-battery-count (owner principal))
  (get-owner-count owner)
)

(define-read-only (get-owner-battery-at (owner principal) (idx uint))
  (map-get? owner-battery-index { owner: owner, idx: idx })
)

(define-read-only (get-global-stats)
  {
    total-batteries:  (var-get total-batteries),
    total-recycled:   (var-get total-recycled),
    battery-nonce:    (var-get battery-nonce),
    derivative-nonce: (var-get derivative-nonce)
  }
)

(define-read-only (is-manufacturer (addr principal))
  (is-approved-manufacturer addr)
)

(define-read-only (is-recycler (addr principal))
  (is-approved-recycler addr)
)

(define-read-only (is-operator-approved (owner principal) (operator principal))
  (default-to false (map-get? operator-approvals { owner: owner, operator: operator }))
)

;; Returns a human-readable status label for a battery.
(define-read-only (get-battery-status-label (battery-id uint))
  (match (map-get? batteries { battery-id: battery-id })
    battery
      (let ((s (get status battery)))
        (if (is-eq s STATUS-MANUFACTURED) (ok "manufactured")
        (if (is-eq s STATUS-IN-USE)       (ok "in-use")
        (if (is-eq s STATUS-DEGRADED)     (ok "degraded")
        (if (is-eq s STATUS-END-OF-LIFE)  (ok "end-of-life")
        (if (is-eq s STATUS-RECYCLED)     (ok "recycled")
          (ok "unknown")
        )))))
      )
    ERR-BATTERY-NOT-FOUND
  )
)

;; Preview how many derivatives would be issued if a battery were recycled now.
(define-read-only (estimate-recycle-derivatives
    (battery-id            uint)
    (recovered-lithium-g   uint)
    (recovered-cobalt-g    uint)
    (recovered-nickel-g    uint)
    (recovered-manganese-g uint)
    (purity-score          uint))
  (match (map-get? batteries { battery-id: battery-id })
    battery
      {
        estimated-carbon-credits:
          (calc-carbon-credits (get capacity-mwh battery) purity-score),
        estimated-recycle-reward:
          (calc-recycle-reward
            recovered-lithium-g
            recovered-cobalt-g
            recovered-nickel-g
            recovered-manganese-g)
      }
    { estimated-carbon-credits: u0, estimated-recycle-reward: u0 }
  )
)
