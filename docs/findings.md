# Findings

This document summarizes the issues surfaced by the invariant, formal, differential, and Echidna tests. It is not an audit report.

## Summary

| ID | Severity | Finding | Primary tests |
| --- | --- | --- | --- |
| F-1 | Medium | Stale sortition tree after multi-court penalty | `INV-10`, `INV-ST4`, `echidna_courtStakeSumConsistency` |
| F-2 | Medium | Parent court tree value can be lower than child court value | `INV-ST1`, `echidna_parentGeChildTreeValue` |
| F-3 | Low | `lockedPnk` can exceed `stakedPnk` and core PNK balance | `INV-2`, `FV-LU8`, `echidna_coreCoversLocked` |
| F-4 | Info | Integer division rounding can leave up to 1 wei locked | `FV-LU11`, `DIFF-5` |

## F-1: Stale Sortition Tree After Multi-Court Penalty

When a juror is staked in multiple courts and a penalty is applied in one court, `SortitionModule.setStakePenalty()` reduces aggregate `stakedPnk` by the full available penalty. The tree update path only touches the penalized court path, so other court tree values can remain stale.

Example observed by fuzzing:

1. A juror stakes 5918 PNK across two courts.
2. A 3000 PNK penalty is applied to one court.
3. Aggregate `stakedPnk` drops from 5918 to 2918.
4. The penalized court tree value drops, but the other court tree value remains 3000.
5. The sum of per-court tree values is now greater than aggregate `stakedPnk`.

Impact: the sortition tree can temporarily overweight the juror in unpunished courts. This is partially mitigated by forced unstake paths, but a window of inconsistent draw weight exists.

## F-2: Parent Court Tree Value Lower Than Child Court Value

The same root cause can make a parent court's tree value lower than a child court's tree value for the same juror. Since child stakes propagate upward, the parent weight is expected to be greater than or equal to the child weight.

Impact: parent-court draw probabilities can underrepresent stake that remains visible in a child court.

## F-3: Locked PNK Can Exceed Stake And Core Balance

`SortitionModule.lockStake()` increments `lockedPnk` without checking whether the juror's stake or the core contract balance can back the full lock. If a juror is drawn into several disputes, cumulative locks can exceed the available stake.

Impact: execution caps penalties with available stake, so this does not necessarily revert. The accounting can still describe a virtual lock obligation that cannot be fully honored.

## F-4: Integer Division Rounding Loss In Unlock

Penalty unlock and reward unlock amounts are computed with independent truncating divisions. The formal tests show that `penalty + rewardUnlock` can be up to 1 wei less than `pnkAtStakePerJuror`.

Impact: a negligible amount of PNK may remain locked per juror per round. A conservation-preserving implementation can derive one side from the other instead of dividing twice.
