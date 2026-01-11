# Automated Market Maker Protocol with Multi-Curve Liquidity Pools

A decentralized exchange protocol built on Stacks blockchain featuring automated market making with configurable bonding curves, liquidity mining incentives, and time-locked token staking.

## Overview

This protocol implements a fully-featured AMM that supports multiple pricing models, dynamic fee structures, and yield generation for liquidity providers. It enables trustless token swaps while rewarding users who provide liquidity and stake tokens.

## Key Features

### Multi-Curve Pricing Models
- **Constant Product**: Traditional x*y=k automated market maker formula
- **Linear Pricing**: Price scales linearly with token quantity
- **Exponential Pricing**: Price increases exponentially based on supply

### Liquidity Provision
- Add liquidity to pools and receive LP tokens representing your share
- Earn trading fees proportional to your pool ownership
- Remove liquidity at any time by burning LP tokens
- Minimum initial liquidity requirement of 1000 units

### Token Swapping
- Execute swaps with slippage protection
- Deadline-based transaction expiry
- Dynamic fee calculation based on pool configuration
- Maximum transaction size limits for security

### Time-Locked Staking
- Lock tokens for specified duration to earn rewards
- Annual yield rate of 5% (500 basis points)
- Flexible lock periods from 144 to 525,600 blocks
- Rewards calculated based on lock duration

### Protocol Governance
- Emergency pause functionality for security incidents
- Configurable trading fees (maximum 100%)
- Protocol fee accumulation and tracking
- Maximum capacity of 1000 pools

## Technical Specifications

### Error Codes
- `ERR-UNAUTHORIZED-ACCESS (u1000)`: Caller lacks required permissions
- `ERR-INSUFFICIENT-BALANCE (u1001)`: Insufficient token balance
- `ERR-INVALID-AMOUNT (u1002)`: Amount is zero or exceeds limits
- `ERR-POOL-NOT-EXISTS (u1003)`: Pool identifier not found
- `ERR-POOL-ALREADY-EXISTS (u1004)`: Trading pair already registered
- `ERR-SLIPPAGE-EXCEEDED (u1005)`: Output below minimum expected
- `ERR-INSUFFICIENT-LIQUIDITY (u1006)`: Pool lacks sufficient reserves
- `ERR-INVALID-TOKEN-PAIR (u1007)`: Token pair validation failed
- `ERR-STAKING-PERIOD-NOT-ENDED (u1008)`: Lock period still active
- `ERR-NO-STAKE-FOUND (u1009)`: Stake position does not exist
- `ERR-INVALID-CURVE-PARAMETERS (u1010)`: Bonding curve parameters invalid
- `ERR-ZERO-LIQUIDITY (u1011)`: Calculated liquidity is zero
- `ERR-INVALID-FEE-RATE (u1012)`: Fee rate exceeds maximum
- `ERR-PAUSED-PROTOCOL (u1013)`: Protocol is emergency paused
- `ERR-INVALID-POOL-ID (u1014)`: Pool ID out of valid range
- `ERR-DEADLINE-EXCEEDED (u1015)`: Transaction deadline passed
- `ERR-ARITHMETIC-OVERFLOW (u1016)`: Calculation overflow detected
- `ERR-INVALID-CURVE-TYPE (u1017)`: Unsupported curve model

### Constants
- Basis points scale: 10,000
- Minimum initial liquidity: 1,000 units
- Maximum pool capacity: 1,000 pools
- Annual staking yield: 500 basis points (5%)
- Curve calculation multiplier: 1,000,000
- Maximum transaction size: 1,000,000,000,000,000,000 units
- Lock duration range: 144 to 525,600 blocks

## Public Functions

### Pool Management

#### initialize-liquidity-pool
Creates a new liquidity pool with specified parameters.

Parameters:
- `first-token`: Principal address of first token
- `second-token`: Principal address of second token
- `first-token-amount`: Initial amount of first token
- `second-token-amount`: Initial amount of second token
- `pool-trading-fee-bps`: Trading fee in basis points
- `pricing-curve-type`: Curve model ("constant", "linear", or "exponential")
- `alpha-curve-param`: Primary curve parameter
- `beta-curve-param`: Secondary curve parameter

Returns: Pool identifier (uint)

#### deposit-liquidity
Adds liquidity to an existing pool and mints LP tokens.

Parameters:
- `pool-identifier`: Target pool ID
- `first-token-deposit`: Amount of first token to deposit
- `second-token-deposit`: Amount of second token to deposit
- `minimum-lp-tokens-expected`: Minimum LP tokens to receive (slippage protection)

Returns: LP tokens minted (uint)

#### withdraw-liquidity
Removes liquidity from pool by burning LP tokens.

Parameters:
- `pool-identifier`: Target pool ID
- `lp-tokens-to-burn`: Amount of LP tokens to burn
- `minimum-first-token`: Minimum first token to receive
- `minimum-second-token`: Minimum second token to receive

Returns: Object containing withdrawn amounts

### Trading

#### execute-token-swap
Swaps one token for another with slippage and deadline protection.

Parameters:
- `pool-identifier`: Target pool ID
- `input-token-address`: Token being sold
- `input-token-amount`: Amount to swap
- `minimum-output-expected`: Minimum tokens to receive
- `transaction-deadline`: Block height deadline

Returns: Output token amount (uint)

### Staking

#### create-locked-stake
Locks tokens for specified duration to earn rewards.

Parameters:
- `token-to-stake`: Token principal address
- `stake-amount`: Amount to lock
- `lock-duration-blocks`: Lock period in blocks

Returns: Stake identifier (uint)

#### release-locked-stake
Unlocks staked tokens and claims rewards.

Parameters:
- `stake-identifier`: Stake position ID

Returns: Object containing principal and reward amounts

### Administration

#### activate-emergency-pause
Pauses all protocol operations (admin only).

#### deactivate-emergency-pause
Resumes protocol operations (admin only).

#### update-trading-fee
Updates the default trading fee rate (admin only).

Parameters:
- `new-fee-basis-points`: New fee rate in basis points

## Read-Only Functions

### fetch-pool-details
Retrieves complete information about a pool.

Parameters:
- `pool-identifier`: Pool ID to query

Returns: Pool data object or none

### fetch-provider-position
Gets liquidity provider's position in a pool.

Parameters:
- `provider-address`: LP's principal address
- `pool-identifier`: Pool ID

Returns: Position data object or none

### fetch-stake-details
Retrieves staking position information.

Parameters:
- `staker-address`: Staker's principal address
- `stake-identifier`: Stake position ID

Returns: Stake data object or none

### estimate-swap-output
Calculates expected output for a swap without executing.

Parameters:
- `pool-identifier`: Pool ID
- `input-token-address`: Input token principal
- `input-amount`: Amount to swap

Returns: Estimated output amount

### fetch-total-pools
Returns total number of pools created.

### fetch-current-fee-rate
Returns current protocol-wide fee rate.

### check-pause-status
Returns whether protocol is paused.

### fetch-accumulated-fees
Returns total protocol fees collected.

### fetch-trading-pair-info
Gets information about a registered trading pair.

Parameters:
- `first-token-address`: First token principal
- `second-token-address`: Second token principal

Returns: Trading pair data or none

## Security Features

- Arithmetic overflow protection on all calculations
- Slippage protection on swaps and liquidity operations
- Transaction deadline enforcement
- Maximum transaction size limits
- Emergency pause mechanism
- Admin-only privileged functions
- Duplicate pool prevention
- Lock period validation for staking

## Usage Example

### Creating a Pool

```clarity
(contract-call? .amm-protocol initialize-liquidity-pool
  .token-a
  .token-b
  u1000000
  u1000000
  u30
  "constant"
  u1000000
  u0
)
```

### Executing a Swap

```clarity
(contract-call? .amm-protocol execute-token-swap
  u1
  .token-a
  u10000
  u9500
  u1000000
)
```

### Staking Tokens

```clarity
(contract-call? .amm-protocol create-locked-stake
  .token-a
  u100000
  u52560
)
```