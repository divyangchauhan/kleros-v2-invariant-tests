// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title FV_RewardDistribution
/// @notice Formal verification tests for reward distribution arithmetic in KlerosCore._executeRewards().
///         Proves that reward sanity checks correctly prevent over-distribution.
contract FV_RewardDistribution is Test {
    // =========================================================================
    // =              PNK reward sanity check                                  =
    // =========================================================================

    /// @notice FV-RD1: PNK reward sanity check — sumPnkRewardPaid never exceeds pnkPenalties.
    ///         Models: `if (sumPnkRewardPaid + pnkReward > pnkPenaltiesInRound) {
    ///                     pnkReward = pnkPenaltiesInRound - sumPnkRewardPaid; }`
    function test_pnkRewardSanityCheck(
        uint256 sumPnkRewardPaid,
        uint256 pnkReward,
        uint256 pnkPenaltiesInRound
    ) public pure {
        // Precondition: sumPnkRewardPaid <= pnkPenaltiesInRound (maintained by previous iterations)
        vm.assume(sumPnkRewardPaid <= pnkPenaltiesInRound);
        // Precondition: no overflow in the addition check
        vm.assume(sumPnkRewardPaid <= type(uint256).max - pnkReward);

        // Apply the sanity check (exact contract logic)
        if (sumPnkRewardPaid + pnkReward > pnkPenaltiesInRound) {
            pnkReward = pnkPenaltiesInRound - sumPnkRewardPaid;
        }
        uint256 newSumPnkRewardPaid = sumPnkRewardPaid + pnkReward;

        // Postconditions
        assert(newSumPnkRewardPaid <= pnkPenaltiesInRound);
        assert(pnkReward <= pnkPenaltiesInRound - sumPnkRewardPaid);
    }

    /// @notice FV-RD2: Fee reward sanity check — sumFeeRewardPaid never exceeds totalFeesForJurors.
    ///         Models: `if (sumFeeRewardPaid + feeReward > totalFeesForJurors) {
    ///                     feeReward = totalFeesForJurors - sumFeeRewardPaid; }`
    function test_feeRewardSanityCheck(
        uint256 sumFeeRewardPaid,
        uint256 feeReward,
        uint256 totalFeesForJurors
    ) public pure {
        vm.assume(sumFeeRewardPaid <= totalFeesForJurors);
        vm.assume(sumFeeRewardPaid <= type(uint256).max - feeReward);

        if (sumFeeRewardPaid + feeReward > totalFeesForJurors) {
            feeReward = totalFeesForJurors - sumFeeRewardPaid;
        }
        uint256 newSumFeeRewardPaid = sumFeeRewardPaid + feeReward;

        assert(newSumFeeRewardPaid <= totalFeesForJurors);
        assert(feeReward <= totalFeesForJurors - sumFeeRewardPaid);
    }

    // =========================================================================
    // =              Sequential reward distribution (N jurors)                =
    // =========================================================================

    /// @notice FV-RD3: Sequential PNK rewards across 3 jurors never exceed penalty pool.
    ///         Models 3 iterations of the reward loop with the sanity check.
    function test_sequentialPnkRewards3Jurors(
        uint256 pnkPenalties,
        uint256 reward1,
        uint256 reward2,
        uint256 reward3
    ) public pure {
        vm.assume(pnkPenalties <= type(uint128).max);
        vm.assume(reward1 <= type(uint128).max);
        vm.assume(reward2 <= type(uint128).max);
        vm.assume(reward3 <= type(uint128).max);
        uint256 sumPaid = 0;

        // Juror 1
        if (sumPaid + reward1 > pnkPenalties) {
            reward1 = pnkPenalties - sumPaid;
        }
        sumPaid += reward1;

        // Juror 2
        if (sumPaid + reward2 > pnkPenalties) {
            reward2 = pnkPenalties - sumPaid;
        }
        sumPaid += reward2;

        // Juror 3
        if (sumPaid + reward3 > pnkPenalties) {
            reward3 = pnkPenalties - sumPaid;
        }
        sumPaid += reward3;

        assert(sumPaid <= pnkPenalties);
    }

    /// @notice FV-RD4: Sequential fee rewards across 3 jurors never exceed fee pool.
    function test_sequentialFeeRewards3Jurors(uint256 totalFees, uint256 fee1, uint256 fee2, uint256 fee3) public pure {
        vm.assume(totalFees <= type(uint128).max);
        vm.assume(fee1 <= type(uint128).max);
        vm.assume(fee2 <= type(uint128).max);
        vm.assume(fee3 <= type(uint128).max);
        uint256 sumPaid = 0;

        // Juror 1
        if (sumPaid + fee1 > totalFees) {
            fee1 = totalFees - sumPaid;
        }
        sumPaid += fee1;

        // Juror 2
        if (sumPaid + fee2 > totalFees) {
            fee2 = totalFees - sumPaid;
        }
        sumPaid += fee2;

        // Juror 3
        if (sumPaid + fee3 > totalFees) {
            fee3 = totalFees - sumPaid;
        }
        sumPaid += fee3;

        assert(sumPaid <= totalFees);
    }

    // =========================================================================
    // =              Leftover rewards                                        =
    // =========================================================================

    /// @notice FV-RD5: Leftover PNK reward is non-negative after all distributions.
    ///         Models: `leftoverPnkReward = pnkPenaltiesInRound - sumPnkRewardPaid`
    function test_leftoverPnkNonNegative(uint256 pnkPenalties, uint256 sumPnkRewardPaid) public pure {
        // Precondition maintained by sanity checks
        vm.assume(sumPnkRewardPaid <= pnkPenalties);

        uint256 leftover = pnkPenalties - sumPnkRewardPaid;
        assert(leftover <= pnkPenalties);
        // No underflow
        assert(pnkPenalties >= sumPnkRewardPaid);
    }

    /// @notice FV-RD6: Leftover fee reward is non-negative after all distributions.
    function test_leftoverFeeNonNegative(uint256 totalFees, uint256 sumFeeRewardPaid) public pure {
        vm.assume(sumFeeRewardPaid <= totalFees);

        uint256 leftover = totalFees - sumFeeRewardPaid;
        assert(leftover <= totalFees);
        assert(totalFees >= sumFeeRewardPaid);
    }

    // =========================================================================
    // =              Reward coherence calculation                            =
    // =========================================================================

    /// @notice FV-RD7: PNK locked amount for reward unlock is bounded by pnkAtStakePerJuror.
    ///         Models: `pnkLocked = (pnkAtStakePerJuror * pnkCoherence) / ONE_BASIS_POINT`
    function test_pnkLockedForRewardBounded(uint256 pnkAtStakePerJuror, uint256 pnkCoherence) public pure {
        vm.assume(pnkCoherence <= ONE_BASIS_POINT);
        vm.assume(pnkAtStakePerJuror <= type(uint256).max / ONE_BASIS_POINT);

        uint256 pnkLocked = (pnkAtStakePerJuror * pnkCoherence) / ONE_BASIS_POINT;
        assert(pnkLocked <= pnkAtStakePerJuror);
    }

    /// @notice FV-RD8: Coherence guards — both pnkCoherence and feeCoherence are capped.
    function test_rewardCoherenceGuards(uint256 pnkCoherence, uint256 feeCoherence) public pure {
        if (pnkCoherence > ONE_BASIS_POINT) {
            pnkCoherence = ONE_BASIS_POINT;
        }
        if (feeCoherence > ONE_BASIS_POINT) {
            feeCoherence = ONE_BASIS_POINT;
        }
        assert(pnkCoherence <= ONE_BASIS_POINT);
        assert(feeCoherence <= ONE_BASIS_POINT);
    }

    // =========================================================================
    // =              Penalty accumulation                                    =
    // =========================================================================

    /// @notice FV-RD9: Accumulated penalties from N jurors — each penalty is at most pnkAtStakePerJuror,
    ///         so total penalties <= N * pnkAtStakePerJuror.
    function test_accumulatedPenaltiesBounded(
        uint256 pnkAtStakePerJuror,
        uint256 coherence1,
        uint256 coherence2,
        uint256 coherence3
    ) public pure {
        uint256 numJurors = 3;
        vm.assume(coherence1 <= ONE_BASIS_POINT);
        vm.assume(coherence2 <= ONE_BASIS_POINT);
        vm.assume(coherence3 <= ONE_BASIS_POINT);
        vm.assume(pnkAtStakePerJuror <= type(uint256).max / (ONE_BASIS_POINT * 4));

        uint256 penalty1 = (pnkAtStakePerJuror * (ONE_BASIS_POINT - coherence1)) / ONE_BASIS_POINT;
        uint256 penalty2 = (pnkAtStakePerJuror * (ONE_BASIS_POINT - coherence2)) / ONE_BASIS_POINT;
        uint256 penalty3 = (pnkAtStakePerJuror * (ONE_BASIS_POINT - coherence3)) / ONE_BASIS_POINT;

        uint256 totalPenalties = penalty1 + penalty2 + penalty3;
        assert(totalPenalties <= pnkAtStakePerJuror * numJurors);
    }
}
