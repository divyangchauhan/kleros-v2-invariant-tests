# Invariants And Properties

## Foundry Invariant Suites

### `KlerosCore_StakingInvariant.t.sol`

- PNK conservation across core, owner, jurors, and handler balances.
- Core balance coverage for total locked PNK and total staked PNK.
- Consistency between tracked juror stake and `SortitionModule.totalStaked()`.
- Delayed stake read/write cursor bounds.
- Maximum stake-path limit.
- Zero-stake cleanup for court IDs and locked PNK.
- Valid sortition phase values.
- Bounded `disputesWithoutJurors`.
- Per-court stake sum consistency.
- Court minimum stake enforcement.
- No locks before dispute creation.
- Court parent validity.

### `KlerosCore_DisputeLifecycleInvariant.t.sol`

- PNK conservation through create, draw, vote, execute, and rule sequences.
- Per-juror lock bounds in the single-court lifecycle model.
- PNK rewards do not exceed collected penalties.
- Fee rewards do not exceed total juror fees.
- Repartition counters are bounded by drawn jurors.
- Ruled disputes are in execution period.
- Core balance covers total stake.
- Dispute periods remain in the valid range.
- Drawn jurors do not exceed `nbVotes`.
- PNK at stake matches court parameters.

### `KlerosCore_SortitionTreeInvariant.t.sol`

- Parent court tree values reflect child stakes.
- General court stake sum does not exceed total stake.
- Zero-stake jurors do not remain in court lists.
- Aggregate `stakedPnk` matches the sum of court stakes.
- Court counts and juror court lists stay consistent.
- Jurors do not have duplicate court IDs.
- Vote counts and choice counts are bounded.
- Disputes reference valid courts and non-null dispute kits.

## Halmos / Formal Suites

| File | Focus |
| --- | --- |
| `FV_PenaltyBounds.t.sol` | Penalty capping, coherence formula bounds, no arithmetic underflow, PNK-at-stake bounds |
| `FV_LockUnlock.t.sol` | Lock/unlock arithmetic, round-trip behavior, lock-over-stake discovery, rounding loss |
| `FV_RewardDistribution.t.sol` | PNK and fee reward caps, leftover non-negativity, reward coherence guards |
| `FV_StakeSetting.t.sol` | Deposit/withdrawal deltas, PNK conservation, penalty and reward stake deltas |
| `FV_PnkAtStake.t.sol` | `minStake * alpha / ONE_BASIS_POINT` properties and overflow bounds |
| `FV_PhaseTransitions.t.sol` | Sortition phase cycle, dispute period monotonicity, draw preconditions |
| `FV_DelayedStakes.t.sol` | Delayed stake queue cursor invariants and execution bounds |

## Foundry Fuzz Models

| File | Focus |
| --- | --- |
| `Fuzz_Differential.t.sol` | Compares contract arithmetic to reference implementations |
| `Fuzz_CrossContract.t.sol` | Checks state consistency across `KlerosCore`, `SortitionModule`, and `DisputeKitClassic` |
| `Fuzz_Economic.t.sol` | Models penalty/reward incentives, sybil splitting, appeal thresholds, and vote-buying costs |

## Echidna Harness

`test/echidna/EchidnaStaking.sol` drives random sequences of staking, unstaking, dispute creation, phase passing, drawing, voting, execution, and delayed-stake processing through juror proxy contracts.

Properties include:

- `echidna_pnkConservation`
- `echidna_coreBalanceCoversStakes`
- `echidna_delayedStakeIndices`
- `echidna_validPhase`
- `echidna_stakedPnkGeCourtStake`
- `echidna_lockedLeStaked`
- `echidna_disputesBounded`
- `echidna_parentGeChildTreeValue`
- `echidna_courtStakeSumConsistency`
- `echidna_rewardLeqPenalties`
- `echidna_zeroStakeCleanup`
- `echidna_coreCoversLocked`
- `echidna_executedDisputeInExecution`
