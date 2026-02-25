# BtcFarm

A dedicated automated market maker (AMM) for BTC yield farming strategies on the Stacks blockchain. BtcFarm tokenizes staked Bitcoin returns by minting ybBTC — a yield-bearing BTC token — and routes yield through capital-efficient on-chain liquidity positions. Liquidity providers earn ybBTC emissions that can themselves be staked for a second layer of protocol revenue.

---

## Features

- **Constant-product AMM** — permissioned pool creation for BTC-yield asset pairs with configurable per-pool swap fees
- **ybBTC yield token** — fungible token minted 1:1 on liquidity provision, burned on withdrawal, and emitted as farming rewards
- **LP staking with lock multipliers** — stake LP shares with optional lock periods (1 week to 4 months) for up to 2x yield boost
- **Second-layer ybBTC staking** — stake earned ybBTC for additional protocol revenue share with the same lock-multiplier system
- **Global emission index** — block-based ybBTC emission accounting using a weighted index that scales with total staked liquidity
- **Slippage protection** — all swaps and liquidity operations enforce minimum output parameters
- **Spot price oracle** — read-only price helpers returning PRECISION-scaled spot prices for both directions of any pool
- **Protocol fee treasury** — configurable swap fee (max 1%) accrued to a designated treasury address
- **Operator whitelist** — owner can delegate pause/pool-management authority to additional operator addresses
- **Emergency pause** — owner or operators can halt all user-facing operations instantly

---

## Contract Functions

### Admin

| Function | Parameters | Description |
|---|---|---|
| `set-paused` | `paused bool` | Pause or unpause the contract. Callable by owner or any active operator. |
| `set-protocol-fee` | `fee-bps uint` | Set the protocol swap fee in basis points. Maximum 100 bps (1%). Owner only. |
| `set-treasury` | `new-treasury principal` | Update the treasury address that receives protocol fees. Owner only. |
| `set-operator` | `address principal`, `active bool` | Grant or revoke operator privileges. Owner only. |
| `set-pool-active` | `pool-id uint`, `active bool` | Enable or disable an individual pool. Callable by owner or operator. |

### Pool Management

| Function | Parameters | Description |
|---|---|---|
| `create-pool` | `asset-x principal`, `asset-y principal`, `fee-bps uint` | Create a new AMM pool for a BTC-yield asset pair. Callable by owner or operator. Assets must differ; fee must not exceed MAX-FEE-BPS. |

### Liquidity Provision

| Function | Parameters | Description |
|---|---|---|
| `add-liquidity` | `pool-id uint`, `amount-x uint`, `amount-y uint`, `min-lp-out uint` | Deposit token X and Y into a pool. Mints LP shares proportionally (geometric mean on first deposit, minus MINIMUM-LIQUIDITY). Mints ybBTC 1:1 with LP shares to the caller. Enforces minimum LP output for slippage protection. |
| `remove-liquidity` | `pool-id uint`, `lp-shares uint`, `min-x-out uint`, `min-y-out uint` | Burn LP shares and withdraw proportional reserves. Burns ybBTC proportionally. Enforces minimum token output. Only unstaked shares may be withdrawn. |

### Swaps

| Function | Parameters | Description |
|---|---|---|
| `swap-x-for-y` | `pool-id uint`, `amount-in uint`, `min-amount-out uint` | Swap an exact amount of token X for token Y using the constant-product formula. Fee is deducted from input. |
| `swap-y-for-x` | `pool-id uint`, `amount-in uint`, `min-amount-out uint` | Swap an exact amount of token Y for token X. Fee is deducted from input. |

### Swap Quotes (read-only)

| Function | Parameters | Description |
|---|---|---|
| `quote-swap-x-for-y` | `pool-id uint`, `amount-in uint` | Returns the expected output amount for a given X input, inclusive of fee. |
| `quote-swap-y-for-x` | `pool-id uint`, `amount-in uint` | Returns the expected output amount for a given Y input, inclusive of fee. |
| `quote-exact-out-x-for-y` | `pool-id uint`, `amount-out uint` | Returns the required X input to receive an exact Y output. |

### LP Farming

| Function | Parameters | Description |
|---|---|---|
| `stake-lp-shares` | `pool-id uint`, `shares uint`, `lock-period uint` | Stake unstaked LP shares to earn ybBTC block emissions. Accepts lock periods: `0` (no lock), `1008` (~1 week, 1.25x), `4320` (~1 month, 1.5x), `17280` (~4 months, 2x). Settles pending rewards before adjusting position. |
| `unstake-lp-shares` | `pool-id uint`, `shares uint` | Unstake LP shares. Lock expiry is enforced. Settles and mints any pending rewards before updating the position. |
| `claim-lp-rewards` | `pool-id uint` | Claim pending ybBTC rewards for a staked LP position without modifying the staked amount. |

### ybBTC Staking

| Function | Parameters | Description |
|---|---|---|
| `stake-ybbtc` | `amount uint`, `lock-period uint` | Stake ybBTC for a second layer of protocol emissions. Burns the staked amount from the caller's balance. Accepts the same lock periods and multipliers as LP staking. Settles pending rewards before adjusting. |
| `unstake-ybbtc` | `amount uint` | Unstake ybBTC principal. Lock expiry is enforced. Mints the principal back to the caller and settles any pending rewards. |
| `claim-stake-rewards` | — | Claim pending ybBTC staking rewards without touching the staked principal. |

### Reward Queries (read-only)

| Function | Parameters | Description |
|---|---|---|
| `pending-lp-rewards` | `pool-id uint`, `owner principal` | Returns the unclaimed ybBTC rewards accrued for an LP staking position. |
| `pending-stake-rewards` | `owner principal` | Returns the unclaimed ybBTC rewards accrued for a ybBTC staking position. |

### Price Oracle (read-only)

| Function | Parameters | Description |
|---|---|---|
| `get-spot-price-x-in-y` | `pool-id uint` | Returns the spot price of token X denominated in Y, scaled by 1e8. |
| `get-spot-price-y-in-x` | `pool-id uint` | Returns the spot price of token Y denominated in X, scaled by 1e8. |

### Accessors (read-only)

| Function | Parameters | Description |
|---|---|---|
| `get-contract-owner` | — | Returns the immutable contract owner principal. |
| `is-paused` | — | Returns the current pause state. |
| `get-protocol-fee-bps` | — | Returns the current protocol fee in basis points. |
| `get-treasury` | — | Returns the current treasury principal. |
| `get-yield-token-supply` | — | Returns the total ybBTC supply tracked by the contract. |
| `get-pool` | `pool-id uint` | Returns full pool state by numeric ID. |
| `get-pool-by-assets` | `asset-x principal`, `asset-y principal` | Returns pool state by asset pair principals. |
| `get-pool-id-by-assets` | `asset-x principal`, `asset-y principal` | Returns the pool ID for an asset pair. |
| `get-lp-position` | `pool-id uint`, `owner principal` | Returns the LP position record for a user in a pool. |
| `get-stake-position` | `owner principal` | Returns the ybBTC staking position for a user. |
| `get-ybbtc-balance` | `owner principal` | Returns the ybBTC fungible token balance of a principal. |
| `get-protocol-stats` | — | Returns aggregate protocol statistics: pool count, ybBTC supply, total fees collected, emission index, weighted LP total, and current block. |
| `get-pool-snapshot` | `pool-id uint` | Returns reserves, LP share total, fee, and active status for a pool. |
| `get-user-farm-summary` | `pool-id uint`, `owner principal` | Returns a combined view of a user's LP shares, staked/unstaked amounts, lock details, pending rewards, and ybBTC balance for a given pool. |

### Token Transfer

| Function | Parameters | Description |
|---|---|---|
| `transfer-ybbtc` | `amount uint`, `sender principal`, `recipient principal` | Transfer ybBTC between principals. Caller must be the sender. Provides a SIP-010-compatible interface. |

---

## Lock Periods and Multipliers

| Period | Blocks | Approximate Duration | Yield Multiplier |
|---|---|---|---|
| None | 0 | No lock | 1.00x |
| Short | 1,008 | ~1 week | 1.25x |
| Medium | 4,320 | ~1 month | 1.50x |
| Long | 17,280 | ~4 months | 2.00x |

Multipliers apply to both LP staking and ybBTC staking positions. Stacked lock effects increase weighted contribution to the global emission index.

---

## Error Codes

| Code | Constant | Meaning |
|---|---|---|
| u100 | ERR-NOT-OWNER | Caller is not the contract owner |
| u101 | ERR-NOT-AUTHORIZED | Caller is not the owner or an active operator |
| u102 | ERR-ZERO-AMOUNT | Amount parameter is zero |
| u103 | ERR-INSUFFICIENT-BALANCE | Caller does not hold enough tokens or shares |
| u104 | ERR-INSUFFICIENT-LIQUIDITY | Pool reserves or computed output are too low |
| u105 | ERR-POOL-ALREADY-EXISTS | A pool for this asset pair already exists |
| u106 | ERR-POOL-NOT-FOUND | No pool exists for the given ID or asset pair |
| u107 | ERR-SLIPPAGE-EXCEEDED | Output is below the caller's minimum threshold |
| u108 | ERR-PAUSED | Contract or pool is paused |
| u109 | ERR-INVALID-FEE | Fee exceeds the 100 bps protocol maximum |
| u110 | ERR-NO-REWARDS | No rewards are pending for this position |
| u111 | ERR-LOCK-NOT-EXPIRED | Lock period has not yet elapsed |
| u112 | ERR-INVALID-PARAMS | Parameters are invalid or inconsistent |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0.0 or later
- Node.js 18+ (for test runner integration)

### Setup

```bash
# Install Clarinet via Homebrew (macOS/Linux)
brew install clarinet

# Or via cargo
cargo install clarinet-cli

# Clone the repository
git clone https://github.com/your-org/btcfarm
cd btcfarm

# Verify the contract
clarinet check
```

### Project Structure

```
btcfarm/
├── contracts/
│   └── btc-farm.clar
├── tests/
│   └── btc-farm.test.ts
├── settings/
│   ├── Devnet.toml
│   ├── Testnet.toml
│   └── Mainnet.toml
└── Clarinet.toml
```

### Running Tests

```bash
# Run all tests against a simulated chain
clarinet test

# Run with coverage output
clarinet test --coverage
```

### Local Console

```bash
# Launch an interactive REPL with the contract deployed
clarinet console
```

---

## Deployment

### Devnet

```bash
# Start a local Stacks devnet node and deploy all contracts
clarinet integrate
```

### Testnet

1. Fund your deployer address with testnet STX from the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).
2. Set the `STACKS_PRIVATE_KEY` environment variable to your deployer private key.

```bash
clarinet deployments apply --manifest deployments/testnet.yaml
```

### Mainnet

1. Review all constants, especially `MAX-FEE-BPS`, `BASE-EMISSION-PER-BLOCK`, and the initial `CONTRACT-OWNER` before deploying to mainnet.
2. Ensure the deployer wallet holds sufficient STX to cover transaction fees.
3. Deploy using Clarinet or the Hiro Platform:

```bash
clarinet deployments apply --manifest deployments/mainnet.yaml
```

4. After deployment, call `set-treasury` to point fees to a dedicated multisig treasury address.
5. Call `set-operator` to assign operational keys separate from the owner key.
6. Call `create-pool` for each initial BTC-yield asset pair to activate the AMM.

---

## Architecture Notes

**Token transfers** — `add-liquidity` and `remove-liquidity` update internal reserve accounting but do not execute SIP-010 `transfer` calls on the underlying assets. The caller or a vault/router contract is responsible for moving tokens into and out of the contract before and after these calls.

**Emission accounting** — ybBTC rewards accumulate via a global emission index that advances in proportion to blocks elapsed and total weighted LP. Weights are the product of staked shares and the lock multiplier divided by 10,000. Pending rewards are settled (minted) automatically on every stake, unstake, and claim operation.

**MINIMUM-LIQUIDITY** — On the first deposit to any pool, 1,000 LP shares are permanently burned (subtracted from the geometric mean) to prevent rounding exploits at very low liquidity.

**Precision** — All reserve math, price calculations, and emission deltas use a fixed-point precision factor of 1e8, matching the satoshi denomination of Bitcoin.

---

## License

MIT