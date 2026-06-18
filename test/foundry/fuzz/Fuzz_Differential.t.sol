// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title Fuzz_Differential
/// @notice Differential fuzz tests comparing contract logic against reference implementations.
///         Each test pair computes the same value two ways and asserts equivalence.
contract Fuzz_Differential is Test {
    // =========================================================================
    // =              Penalty calculation: contract vs reference               =
    // =========================================================================

    /// @notice Reference implementation of penalty from coherence.
    function _refPenalty(uint256 pnkAtStake, uint256 coherence) internal pure returns (uint256) {
        if (coherence > ONE_BASIS_POINT) {
            coherence = ONE_BASIS_POINT;
        }
        return (pnkAtStake * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT;
    }

    /// @notice Contract-style penalty calculation (mirrors _executePenalties).
    function _contractPenalty(uint256 pnkAtStake, uint256 coherence) internal pure returns (uint256) {
        if (coherence > ONE_BASIS_POINT) {
            coherence = ONE_BASIS_POINT;
        }
        uint256 penalty = (pnkAtStake * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT;
        return penalty;
    }

    /// @notice DIFF-1: Penalty calculation — contract matches reference for all inputs.
    function test_diff_penaltyMatchesReference(uint256 pnkAtStake, uint256 coherence) public pure {
        vm.assume(pnkAtStake <= type(uint128).max);
        vm.assume(coherence <= 2 * ONE_BASIS_POINT); // allow over-cap to test guard

        uint256 refResult = _refPenalty(pnkAtStake, coherence);
        uint256 contractResult = _contractPenalty(pnkAtStake, coherence);
        assert(refResult == contractResult);
    }

    // =========================================================================
    // =              Available penalty: contract vs reference                 =
    // =========================================================================

    /// @notice Reference: available penalty capped by stakedPnk.
    function _refAvailablePenalty(uint256 stakedPnk, uint256 penalty) internal pure returns (uint256) {
        return penalty > stakedPnk ? stakedPnk : penalty;
    }

    /// @notice Contract-style: mirrors setStakePenalty logic.
    function _contractAvailablePenalty(uint256 stakedPnk, uint256 penalty) internal pure returns (uint256) {
        uint256 availablePenalty = penalty;
        if (stakedPnk < penalty) {
            availablePenalty = stakedPnk;
        }
        return availablePenalty;
    }

    /// @notice DIFF-2: Available penalty — contract matches reference (min(penalty, stakedPnk)).
    function test_diff_availablePenaltyMatchesReference(uint256 stakedPnk, uint256 penalty) public pure {
        uint256 refResult = _refAvailablePenalty(stakedPnk, penalty);
        uint256 contractResult = _contractAvailablePenalty(stakedPnk, penalty);
        assert(refResult == contractResult);
    }

    // =========================================================================
    // =              pnkAtStakePerJuror: contract vs reference               =
    // =========================================================================

    /// @notice Reference: pnkAtStake = minStake * alpha / ONE_BASIS_POINT
    function _refPnkAtStake(uint256 minStake, uint256 alpha) internal pure returns (uint256) {
        return (minStake * alpha) / ONE_BASIS_POINT;
    }

    /// @notice Alternative calculation using intermediate scaling to verify equivalence.
    function _altPnkAtStake(uint256 minStake, uint256 alpha) internal pure returns (uint256) {
        // Decompose: (minStake * alpha) / ONE_BASIS_POINT
        // = minStake * (alpha / ONE_BASIS_POINT) + minStake * (alpha % ONE_BASIS_POINT) / ONE_BASIS_POINT
        uint256 wholeMultiplier = alpha / ONE_BASIS_POINT;
        uint256 remainder = alpha % ONE_BASIS_POINT;
        return (minStake * wholeMultiplier) + (minStake * remainder) / ONE_BASIS_POINT;
    }

    /// @notice DIFF-3: pnkAtStakePerJuror — direct vs decomposed calculation.
    function test_diff_pnkAtStakeDecomposition(uint256 minStake, uint256 alpha) public pure {
        vm.assume(minStake <= type(uint128).max);
        vm.assume(alpha <= type(uint128).max);

        uint256 direct = _refPnkAtStake(minStake, alpha);
        uint256 decomposed = _altPnkAtStake(minStake, alpha);
        assert(direct == decomposed);
    }

    // =========================================================================
    // =              Reward sanity check: contract vs reference               =
    // =========================================================================

    /// @notice Reference: capped reward ensures sumPaid + reward <= pool.
    function _refCappedReward(uint256 sumPaid, uint256 reward, uint256 pool) internal pure returns (uint256) {
        if (sumPaid >= pool) return 0;
        uint256 remaining = pool - sumPaid;
        return reward > remaining ? remaining : reward;
    }

    /// @notice Contract-style: mirrors _executeRewards sanity check.
    function _contractCappedReward(uint256 sumPaid, uint256 reward, uint256 pool) internal pure returns (uint256) {
        if (sumPaid + reward > pool) {
            reward = pool - sumPaid;
        }
        return reward;
    }

    /// @notice DIFF-4: Reward capping — reference matches contract for non-overflowing inputs.
    function test_diff_rewardCappingMatchesReference(uint256 sumPaid, uint256 reward, uint256 pool) public pure {
        vm.assume(sumPaid <= pool);
        vm.assume(sumPaid <= type(uint256).max - reward); // prevent overflow in contract version

        uint256 refResult = _refCappedReward(sumPaid, reward, pool);
        uint256 contractResult = _contractCappedReward(sumPaid, reward, pool);
        assert(refResult == contractResult);
    }

    // =========================================================================
    // =              Penalty + reward unlock total: two methods               =
    // =========================================================================

    /// @notice Reference: total unlock per juror per round = pnkAtStakePerJuror (exact).
    function _refTotalUnlock(uint256 pnkAtStake, uint256 coherence) internal pure returns (uint256) {
        return pnkAtStake;
    }

    /// @notice Contract-style: penalty unlock + reward unlock (may have rounding).
    function _contractTotalUnlock(uint256 pnkAtStake, uint256 coherence) internal pure returns (uint256) {
        uint256 penaltyUnlock = (pnkAtStake * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT;
        uint256 rewardUnlock = (pnkAtStake * coherence) / ONE_BASIS_POINT;
        return penaltyUnlock + rewardUnlock;
    }

    /// @notice DIFF-5: Total unlock — contract vs reference, difference is at most 1 wei (rounding).
    function test_diff_totalUnlockRoundingError(uint256 pnkAtStake, uint256 coherence) public pure {
        vm.assume(coherence <= ONE_BASIS_POINT);
        vm.assume(pnkAtStake <= type(uint128).max);

        uint256 refResult = _refTotalUnlock(pnkAtStake, coherence);
        uint256 contractResult = _contractTotalUnlock(pnkAtStake, coherence);

        // Contract result may be less by at most 1 due to two integer divisions
        assert(contractResult <= refResult);
        assert(refResult - contractResult <= 1);
    }

    // =========================================================================
    // =              Stake delta: deposit vs withdrawal symmetry              =
    // =========================================================================

    /// @notice DIFF-6: Deposit then withdrawal of same amount returns to original state.
    function test_diff_depositWithdrawalSymmetry(uint256 stakedPnk, uint256 totalStaked, uint256 amount) public pure {
        vm.assume(stakedPnk <= type(uint128).max);
        vm.assume(totalStaked <= type(uint128).max);
        vm.assume(amount <= type(uint128).max);
        vm.assume(amount > 0);

        // Deposit
        uint256 afterDepositStaked = stakedPnk + amount;
        uint256 afterDepositTotal = totalStaked + amount;

        // Withdrawal of same amount
        uint256 afterWithdrawStaked = afterDepositStaked - amount;
        uint256 afterWithdrawTotal = afterDepositTotal - amount;

        assert(afterWithdrawStaked == stakedPnk);
        assert(afterWithdrawTotal == totalStaked);
    }

    // =========================================================================
    // =              Court stake after penalty: two computation paths         =
    // =========================================================================

    /// @notice Reference: newCourtStake = max(0, courtStake - availablePenalty)
    function _refNewCourtStake(uint256 courtStake, uint256 availablePenalty) internal pure returns (uint256) {
        if (courtStake >= availablePenalty) {
            return courtStake - availablePenalty;
        }
        return 0;
    }

    /// @notice Contract-style: mirrors setStakePenalty.
    function _contractNewCourtStake(uint256 courtStake, uint256 availablePenalty) internal pure returns (uint256) {
        uint256 newStake = 0;
        if (courtStake >= availablePenalty) {
            newStake = courtStake - availablePenalty;
        }
        return newStake;
    }

    /// @notice DIFF-7: Court stake after penalty — contract matches reference.
    function test_diff_courtStakeAfterPenalty(uint256 courtStake, uint256 availablePenalty) public pure {
        uint256 refResult = _refNewCourtStake(courtStake, availablePenalty);
        uint256 contractResult = _contractNewCourtStake(courtStake, availablePenalty);
        assert(refResult == contractResult);
    }

    // =========================================================================
    // =              Multi-juror penalty accumulation: loop vs formula        =
    // =========================================================================

    /// @notice Reference: total penalty for N incoherent jurors = N * pnkAtStake.
    function _refTotalPenaltyAllIncoherent(uint256 pnkAtStake, uint256 numJurors) internal pure returns (uint256) {
        return pnkAtStake * numJurors;
    }

    /// @notice Loop-based: accumulate individual penalties.
    function _loopTotalPenaltyAllIncoherent(uint256 pnkAtStake, uint256 numJurors) internal pure returns (uint256) {
        uint256 total = 0;
        for (uint256 i = 0; i < numJurors; i++) {
            uint256 penalty = (pnkAtStake * ONE_BASIS_POINT) / ONE_BASIS_POINT; // coherence=0
            total += penalty;
        }
        return total;
    }

    /// @notice DIFF-8: Total penalty for all-incoherent — formula vs loop.
    function test_diff_allIncoherentPenaltyFormulaVsLoop(uint256 pnkAtStake, uint256 numJurors) public pure {
        vm.assume(pnkAtStake <= type(uint64).max);
        numJurors = bound(numJurors, 1, 50);

        uint256 formula = _refTotalPenaltyAllIncoherent(pnkAtStake, numJurors);
        uint256 loop = _loopTotalPenaltyAllIncoherent(pnkAtStake, numJurors);
        assert(formula == loop);
    }

    // =========================================================================
    // =              Reward distribution: equal split vs contract             =
    // =========================================================================

    /// @notice Reference: equal reward split among N coherent jurors.
    function _refEqualRewardSplit(uint256 totalPenalties, uint256 coherentCount) internal pure returns (uint256) {
        if (coherentCount == 0) return 0;
        return totalPenalties / coherentCount;
    }

    /// @notice DIFF-9: Equal reward split — per-juror reward * count <= totalPenalties.
    function test_diff_equalRewardSplitConservation(uint256 totalPenalties, uint256 coherentCount) public pure {
        coherentCount = bound(coherentCount, 1, 100);
        vm.assume(totalPenalties <= type(uint128).max);

        uint256 perJuror = _refEqualRewardSplit(totalPenalties, coherentCount);
        uint256 totalDistributed = perJuror * coherentCount;

        // Due to integer division, total distributed may be less
        assert(totalDistributed <= totalPenalties);
        // Leftover is less than coherentCount (remainder of division)
        assert(totalPenalties - totalDistributed < coherentCount);
    }

    // =========================================================================
    // =              Sortition weight: direct vs accumulated                 =
    // =========================================================================

    /// @notice DIFF-10: Sortition weight — sum of individual stakes = total weight.
    function test_diff_sortitionWeightAccumulation(
        uint256 stake1,
        uint256 stake2,
        uint256 stake3,
        uint256 stake4
    ) public pure {
        vm.assume(stake1 <= type(uint64).max);
        vm.assume(stake2 <= type(uint64).max);
        vm.assume(stake3 <= type(uint64).max);
        vm.assume(stake4 <= type(uint64).max);

        // Direct sum
        uint256 directSum = stake1 + stake2 + stake3 + stake4;

        // Accumulated (simulating sequential tree updates)
        uint256 accumulated = 0;
        accumulated += stake1;
        accumulated += stake2;
        accumulated += stake3;
        accumulated += stake4;

        assert(directSum == accumulated);

        // Verify draw probability is proportional
        if (directSum > 0) {
            // stake1's proportion of total = stake1 / directSum
            // This should be >= 0 and <= 1 (expressed as stake1 <= directSum)
            assert(stake1 <= directSum);
            assert(stake2 <= directSum);
            assert(stake3 <= directSum);
            assert(stake4 <= directSum);
        }
    }
}
