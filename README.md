# BatteryTrace

On-chain battery lifecycle tokenization for the Stacks blockchain. BatteryTrace records manufacturing origin, tracks health degradation, and mints composable environmental derivative tokens when batteries are recycled — creating an auditable, incentivized supply chain for battery end-of-life management.

---

## Features

- Register batteries with manufacturing metadata (chemistry, capacity, country of origin)
- Track lifecycle status: manufactured, in-use, degraded, end-of-life, recycled
- Update health scores and cycle counts with automatic status transitions
- Transfer battery ownership with operator delegation support
- Submit recycling data (recovered materials, CO2 savings, purity score)
- Automatically issue carbon credits to battery owners on recycling
- Automatically issue recycle reward tokens to recyclers based on recovered material weights
- Issue health tokens for active batteries (manufacturer privilege)
- Transfer and redeem derivative token balances
- Query global stats, per-owner battery indexes, and derivative balances

---

## Contract Overview

### Constants

| Constant | Value | Description |
|---|---|---|
| `STATUS-MANUFACTURED` | `u1` | Battery just registered |
| `STATUS-IN-USE` | `u2` | Battery in active use |
| `STATUS-DEGRADED` | `u3` | Health score <= 50% |
| `STATUS-END-OF-LIFE` | `u4` | Health score <= 20% |
| `STATUS-RECYCLED` | `u5` | Battery has been recycled |
| `DERIV-CARBON-CREDIT` | `u1` | Carbon credit derivative type |
| `DERIV-RECYCLE-REWARD` | `u2` | Recycle reward derivative type |
| `DERIV-HEALTH-TOKEN` | `u3` | Health token derivative type |
| `MAX-HEALTH-SCORE` | `u10000` | 100% health in basis points |

### Derivative Issuance Formulas

**Carbon Credits** (issued to battery owner on recycle):
```
carbon_credits = (capacity_mwh * purity_score) / 10000
```

**Recycle Reward** (issued to recycler):
```
reward = (lithium_g * 3) + (cobalt_g * 5) + (nickel_g * 2) + manganese_g
```

---

## Contract Functions

### Admin

#### `add-manufacturer (addr principal)`
Registers a principal as an approved manufacturer. Only the contract owner may call this.

#### `remove-manufacturer (addr principal)`
Revokes manufacturer approval for a principal. Only the contract owner may call this.

#### `add-recycler (addr principal)`
Registers a principal as an approved recycler. Only the contract owner may call this.

#### `remove-recycler (addr principal)`
Revokes recycler approval for a principal. Only the contract owner may call this.

---

### Battery Registration

#### `register-battery`
```
(serial-number string-ascii 64)
(chemistry-type string-ascii 32)
(capacity-mwh uint)
(manufacture-country string-ascii 3)
(initial-owner principal)
```
Registers a new battery on-chain. Caller must be an approved manufacturer. The serial number must be unique. Returns the new battery ID as `uint`. Sets initial status to `STATUS-MANUFACTURED` and health score to `u10000`.

---

### Battery Lifecycle

#### `update-health (battery-id uint) (health-score uint) (cycle-count uint)`
Updates the battery's health score and cycle count. Callable by the current owner or an approved operator. Automatically transitions status based on health thresholds:
- `> u5000`: in-use (if previously manufactured)
- `<= u5000`: degraded
- `<= u2000`: end-of-life

Returns the new status as `uint`.

#### `transfer-battery (battery-id uint) (new-owner principal)`
Transfers battery ownership to a new principal. Callable by the current owner or an approved operator. The battery must not be recycled.

#### `set-operator-approval (operator principal) (approved bool)`
Grants or revokes a third-party operator's ability to act on the caller's batteries. The operator can call `update-health` and `transfer-battery` on behalf of the owner.

---

### Recycling

#### `recycle-battery`
```
(battery-id uint)
(recovered-lithium-g uint)
(recovered-cobalt-g uint)
(recovered-nickel-g uint)
(recovered-manganese-g uint)
(co2-saved-grams uint)
(purity-score uint)
```
Submits recycling data for a battery. Caller must be an approved recycler. Battery must have status `STATUS-DEGRADED` or `STATUS-END-OF-LIFE`. Records material recovery metrics, marks the battery as recycled, and automatically issues:
- Carbon credits to the battery owner
- Recycle reward tokens to the recycler

`purity-score` is expressed in basis points (0–10000).

---

### Environmental Derivatives

#### `issue-health-token (battery-id uint)`
Issues a health token to the battery's current owner. Amount equals the battery's current health score. Callable only by the manufacturer who registered the battery. Battery must not be recycled.

#### `transfer-derivative (deriv-type uint) (amount uint) (recipient principal)`
Transfers an amount of a derivative token type from the caller's balance to a recipient. `deriv-type` is `u1` (carbon credit), `u2` (recycle reward), or `u3` (health token).

#### `redeem-derivative (derivative-id uint)`
Burns a specific derivative token instance by ID. Caller must be the owner of that derivative record. Deducts the amount from the caller's balance and marks the derivative as redeemed.

---

### Read-Only

#### `get-battery (battery-id uint)`
Returns the full battery record for a given ID, or `none` if not found.

#### `get-battery-by-serial (serial-number string-ascii 64)`
Returns the full battery record for a given serial number, or `none` if not found.

#### `get-recycling-metrics (battery-id uint)`
Returns the recycling metrics record for a battery, or `none` if not yet recycled.

#### `get-derivative (derivative-id uint)`
Returns the derivative token record for a given derivative ID.

#### `get-derivative-balance-of (holder principal) (deriv-type uint)`
Returns the aggregate derivative token balance for a holder and type.

#### `get-owner-battery-count (owner principal)`
Returns the number of batteries associated with an owner across all transfers.

#### `get-owner-battery-at (owner principal) (idx uint)`
Returns the battery ID at a given index in the owner's battery index.

#### `get-global-stats`
Returns a map of global counters: `total-batteries`, `total-recycled`, `battery-nonce`, `derivative-nonce`.

#### `is-manufacturer (addr principal)`
Returns `true` if the address is an approved manufacturer.

#### `is-recycler (addr principal)`
Returns `true` if the address is an approved recycler.

#### `is-operator-approved (owner principal) (operator principal)`
Returns `true` if the operator is approved to act on behalf of the owner.

#### `get-battery-status-label (battery-id uint)`
Returns a human-readable status string: `"manufactured"`, `"in-use"`, `"degraded"`, `"end-of-life"`, `"recycled"`, or `"unknown"`.

#### `estimate-recycle-derivatives`
```
(battery-id uint)
(recovered-lithium-g uint)
(recovered-cobalt-g uint)
(recovered-nickel-g uint)
(recovered-manganese-g uint)
(purity-score uint)
```
Returns estimated `estimated-carbon-credits` and `estimated-recycle-reward` values without writing state. Useful for off-chain UI previews before submitting a recycle transaction.

---

## Error Codes

| Code | Constant | Description |
|---|---|---|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller lacks required role or ownership |
| `u101` | `ERR-BATTERY-NOT-FOUND` | No battery exists for given ID |
| `u102` | `ERR-ALREADY-REGISTERED` | Serial number already exists |
| `u103` | `ERR-INVALID-STATUS` | Operation not valid for current status |
| `u104` | `ERR-INVALID-PARAM` | Parameter out of range or empty |
| `u105` | `ERR-NOT-OWNER` | Caller is not the battery owner |
| `u106` | `ERR-ALREADY-RECYCLED` | Battery has already been recycled |
| `u107` | `ERR-TRANSFER-FAILED` | Transfer operation failed |
| `u108` | `ERR-DERIVATIVE-NOT-FOUND` | No derivative exists for given ID |
| `u109` | `ERR-INSUFFICIENT-BALANCE` | Caller has insufficient derivative balance |
| `u110` | `ERR-OPERATOR-NOT-FOUND` | Operator record not found |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0+
- [Node.js](https://nodejs.org/) v18+ (optional, for test scripts)
- [Stacks CLI](https://docs.hiro.so/stacks-cli) (for mainnet/testnet deployment)

### Setup

Clone the repository and install Clarinet:

```bash
git clone https://github.com/your-org/battery-trace
cd battery-trace
```

If you do not have Clarinet installed:

```bash
# macOS
brew install clarinet

# or via cargo
cargo install clarinet
```

Initialize the project (if starting from scratch):

```bash
clarinet new battery-trace
cd battery-trace
```

Place the contract file at `contracts/battery-trace.clar`, then register it in `Clarinet.toml`:

```toml
[contracts.battery-trace]
path = "contracts/battery-trace.clar"
clarity_version = 2
epoch = "3.0"
```

### Check and Test

```bash
# Syntax and type check
clarinet check

# Launch interactive console
clarinet console

# Run tests
clarinet test
```

---

## Deployment

### Local Devnet

Start a local Stacks devnet and deploy all contracts:

```bash
clarinet devnet start
```

The contract will be deployed automatically using the addresses configured in `settings/Devnet.toml`.

### Testnet

1. Fund a testnet wallet using the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Deploy using Clarinet:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

3. Verify deployment on the [Stacks Explorer (testnet)](https://explorer.hiro.so/?chain=testnet).

### Mainnet

1. Generate the deployment plan:

```bash
clarinet deployments generate --mainnet
```

2. Review the generated plan in `deployments/default.mainnet-plan.yaml`.

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

Deployments require STX to cover transaction fees. Ensure your deployer wallet is funded before applying.

---

## Typical Workflow

1. Contract owner calls `add-manufacturer` and `add-recycler` to authorize participants.
2. Manufacturer calls `register-battery` with serial number, chemistry, capacity, and initial owner.
3. Owner or operator calls `update-health` periodically as the battery degrades.
4. When status reaches `degraded` or `end-of-life`, an approved recycler calls `recycle-battery` with material recovery data.
5. Carbon credits are minted to the battery owner; recycle reward tokens are minted to the recycler.
6. Token holders call `transfer-derivative` to trade balances or `redeem-derivative` to burn specific token instances.

---

## License

MIT