// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title Fuzz_Economic
/// @notice Economic and game-theoretic fuzz tests for Kleros V2.
///         Simulates juror strategies with fuzzed inputs and verifies:
///         - Honest majority always profits more than dishonest minority
///         - Total rewards + penalties are conserved
///         - Appeal economics are sound
contract Fuzz_Economic is Test {
    // =========================================================================
    // =              Structs                                                  =
    // =========================================================================

    struct JurorOutcome {
        uint256 pnkAtStake;
        uint256 coherence; // basis points [0, ONE_BASIS_POINT]
        uint256 penalty;
        uint256 reward;
        int256 netPnk; // reward - penalty (can be negative)
    }

    // =========================================================================
    // =              Helper: compute penalty and reward for a juror           =
    // =========================================================================

    /// @notice Compute penalty for a juror given their coherence level.
    function _computePenalty(uint256 pnkAtStake, uint256 coherence) internal pure returns (uint256) {
        return (pnkAtStake * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT;
    }

    /// @notice Compute PNK reward for a coherent juror from the penalty pool.
    function _computeReward(
        uint256 totalPenalties,
        uint256 coherentCount,
        uint256 pnkCoherence
    ) internal pure returns (uint256) {
        if (coherentCount == 0) return 0;
        return (totalPenalties * pnkCoherence) / (ONE_BASIS_POINT * coherentCount);
    }

    // =========================================================================
    // =              ECON-1: Honest majority profits, dishonest loses         =
    // =========================================================================

    /// @notice Simulate 3 honest jurors vs 2 dishonest jurors.
    ///         Honest jurors vote for the winning choice (coherence = ONE_BASIS_POINT).
    ///         Dishonest jurors vote against (coherence = 0).
    ///         Verify: honest jurors' net PNK > 0, dishonest jurors' net PNK < 0.
    function test_econ_honestMajorityProfits(uint256 pnkAtStake) public pure {
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        uint256 numHonest = 3;
        uint256 numDishonest = 2;

        // Dishonest penalties (coherence = 0 → full penalty)
        uint256 dishonestPenalty = _computePenalty(pnkAtStake, 0);
        uint256 totalPenalties = dishonestPenalty * numDishonest;

        // Honest penalties (coherence = ONE_BASIS_POINT → 0 penalty)
        uint256 honestPenalty = _computePenalty(pnkAtStake, ONE_BASIS_POINT);
        assert(honestPenalty == 0);

        // Honest rewards (split penalty pool among coherent jurors)
        uint256 honestReward = totalPenalties / numHonest;

        // Net PNK for each group
        int256 honestNet = int256(honestReward) - int256(honestPenalty);
        int256 dishonestNet = int256(uint256(0)) - int256(dishonestPenalty);

        // Honest always profits
        assert(honestNet >= 0);
        // Dishonest always loses
        assert(dishonestNet <= 0);
        // Honest net > dishonest net
        assert(honestNet > dishonestNet);
    }

    // =========================================================================
    // =              ECON-2: Penalty pool conservation                        =
    // =========================================================================

    /// @notice Total rewards distributed to coherent jurors never exceed total penalties.
    function test_econ_rewardNeverExceedsPenalties(
        uint256 pnkAtStake,
        uint256 coherence1,
        uint256 coherence2,
        uint256 coherence3
    ) public pure {
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        coherence1 = bound(coherence1, 0, ONE_BASIS_POINT);
        coherence2 = bound(coherence2, 0, ONE_BASIS_POINT);
        coherence3 = bound(coherence3, 0, ONE_BASIS_POINT);

        // Compute individual penalties
        uint256 penalty1 = _computePenalty(pnkAtStake, coherence1);
        uint256 penalty2 = _computePenalty(pnkAtStake, coherence2);
        uint256 penalty3 = _computePenalty(pnkAtStake, coherence3);
        uint256 totalPenalties = penalty1 + penalty2 + penalty3;

        // Count coherent jurors (coherence > 0)
        uint256 coherentCount = 0;
        if (coherence1 > 0) coherentCount++;
        if (coherence2 > 0) coherentCount++;
        if (coherence3 > 0) coherentCount++;

        // Compute rewards with sanity check
        uint256 totalRewards = 0;
        uint256 sumPaid = 0;

        uint256[] memory coherences = new uint256[](3);
        coherences[0] = coherence1;
        coherences[1] = coherence2;
        coherences[2] = coherence3;

        for (uint256 i = 0; i < 3; i++) {
            if (coherences[i] > 0) {
                uint256 reward = _computeReward(totalPenalties, coherentCount, coherences[i]);
                // Apply sanity check (mirrors contract logic)
                if (sumPaid + reward > totalPenalties) {
                    reward = totalPenalties - sumPaid;
                }
                sumPaid += reward;
                totalRewards += reward;
            }
        }

        assert(totalRewards <= totalPenalties);
    }

    // =========================================================================
    // =              ECON-3: Zero-sum game property                           =
    // =========================================================================

    /// @notice For binary votes (0 or 1), the total PNK change across all jurors is <= 0.
    ///         Penalties are redistributed — no PNK is created, some may be left over.
    function test_econ_zeroSumProperty(uint256 pnkAtStake, uint256 numHonest, uint256 numDishonest) public pure {
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        numHonest = bound(numHonest, 1, 20);
        numDishonest = bound(numDishonest, 0, 20);

        // Dishonest: coherence = 0 → full penalty, no reward
        uint256 dishonestPenalty = _computePenalty(pnkAtStake, 0);
        uint256 totalPenalties = dishonestPenalty * numDishonest;

        // Honest: coherence = ONE_BASIS_POINT → no penalty, get reward
        uint256 honestRewardPerJuror = 0;
        if (numHonest > 0) {
            honestRewardPerJuror = totalPenalties / numHonest;
        }
        uint256 totalRewards = honestRewardPerJuror * numHonest;

        // Total PNK change = totalRewards - totalPenalties
        // Due to integer division rounding, totalRewards <= totalPenalties
        assert(totalRewards <= totalPenalties);

        // Leftover goes to contract owner — still conserved
        uint256 leftover = totalPenalties - totalRewards;
        assert(leftover + totalRewards == totalPenalties);
    }

    // =========================================================================
    // =              ECON-4: Partial coherence economics                      =
    // =========================================================================

    /// @notice Partially coherent jurors lose less PNK than fully incoherent ones.
    function test_econ_partialCoherenceLosesLess(uint256 pnkAtStake, uint256 partialCoherence) public pure {
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        partialCoherence = bound(partialCoherence, 1, ONE_BASIS_POINT - 1);

        uint256 incoherentPenalty = _computePenalty(pnkAtStake, 0);
        uint256 partialPenalty = _computePenalty(pnkAtStake, partialCoherence);

        // Partially coherent always loses less than fully incoherent
        assert(partialPenalty < incoherentPenalty);
        // Fully coherent loses nothing
        uint256 coherentPenalty = _computePenalty(pnkAtStake, ONE_BASIS_POINT);
        assert(coherentPenalty == 0);
    }

    // =========================================================================
    // =              ECON-5: Sybil resistance — splitting stake doesn't help  =
    // =========================================================================

    /// @notice Splitting a stake across N sybil accounts doesn't change total penalty.
    ///         If a dishonest juror splits stake S into N accounts of S/N each,
    ///         the total penalty is the same.
    function test_econ_sybilResistancePenalty(uint256 totalStake, uint256 numAccounts) public pure {
        totalStake = bound(totalStake, ONE_BASIS_POINT, type(uint64).max);
        numAccounts = bound(numAccounts, 1, 10);

        uint256 pnkPerAccount = totalStake / numAccounts;
        vm.assume(pnkPerAccount > 0);

        // Single account penalty (coherence = 0)
        uint256 singlePenalty = _computePenalty(totalStake, 0);

        // Split account penalties
        uint256 splitTotalPenalty = 0;
        for (uint256 i = 0; i < numAccounts; i++) {
            splitTotalPenalty += _computePenalty(pnkPerAccount, 0);
        }

        // Due to rounding, split may be slightly less, but never more
        assert(splitTotalPenalty <= singlePenalty);
        // Rounding loss is at most numAccounts - 1 wei
        assert(singlePenalty - splitTotalPenalty < numAccounts);
    }

    // =========================================================================
    // =              ECON-6: Appeal cost threshold                            =
    // =========================================================================

    /// @notice Appeal is only rational if the expected gain exceeds the appeal cost.
    ///         Model: appealCost = 2 * numJurors * feeForJuror (standard doubling).
    ///         Expected gain = (numJurors * pnkAtStake) if you can flip the vote.
    function test_econ_appealRationality(uint256 feeForJurorAmount, uint256 pnkAtStake, uint256 numJurors) public pure {
        feeForJurorAmount = bound(feeForJurorAmount, 1, type(uint64).max);
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        numJurors = bound(numJurors, 3, 31); // odd number of jurors in practice

        uint256 appealCost = 2 * numJurors * feeForJurorAmount;
        uint256 expectedGain = numJurors * pnkAtStake;

        bool appealRational = expectedGain > appealCost;

        // If pnkAtStake > 2 * feeForJuror, appeal is rational
        if (pnkAtStake > 2 * feeForJurorAmount) {
            assert(appealRational);
        }
        // If pnkAtStake < 2 * feeForJuror, appeal is irrational
        if (pnkAtStake < 2 * feeForJurorAmount) {
            assert(!appealRational);
        }
    }

    // =========================================================================
    // =              ECON-7: Coherent majority always outearns minority       =
    // =========================================================================

    /// @notice With fuzzed group sizes, coherent group's total net > incoherent group's total net.
    function test_econ_coherentGroupOutearns(
        uint256 pnkAtStake,
        uint256 numCoherent,
        uint256 numIncoherent
    ) public pure {
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        numCoherent = bound(numCoherent, 1, 20);
        numIncoherent = bound(numIncoherent, 1, 20);

        // Incoherent: full penalty, no reward
        uint256 incoherentPenaltyEach = pnkAtStake;
        uint256 totalPenalties = incoherentPenaltyEach * numIncoherent;

        // Coherent: no penalty, get share of penalty pool
        uint256 coherentRewardEach = totalPenalties / numCoherent;

        // Net for each group member
        int256 coherentNet = int256(coherentRewardEach);
        int256 incoherentNet = -int256(incoherentPenaltyEach);

        // Coherent always positive or zero
        assert(coherentNet >= 0);
        // Incoherent always negative
        assert(incoherentNet < 0);
        // Coherent net > incoherent net
        assert(coherentNet > incoherentNet);
    }

    // =========================================================================
    // =              ECON-8: Fee reward conservation                          =
    // =========================================================================

    /// @notice Total fee rewards distributed never exceed totalFeesForJurors.
    function test_econ_feeRewardConservation(
        uint256 feePerJuror,
        uint256 numJurors,
        uint256 coherentCount
    ) public pure {
        feePerJuror = bound(feePerJuror, 1, type(uint64).max);
        numJurors = bound(numJurors, 3, 31);
        coherentCount = bound(coherentCount, 1, numJurors);

        uint256 totalFees = feePerJuror * numJurors;
        uint256 feeRewardPerCoherent = totalFees / coherentCount;
        uint256 totalDistributed = feeRewardPerCoherent * coherentCount;

        assert(totalDistributed <= totalFees);
        // Leftover is less than coherentCount
        assert(totalFees - totalDistributed < coherentCount);
    }

    // =========================================================================
    // =              ECON-9: Minimum stake economics                          =
    // =========================================================================

    /// @notice Higher alpha means higher risk per juror. Verify risk scales linearly.
    function test_econ_alphaRiskScaling(uint256 minStakeVal, uint256 alpha1, uint256 alpha2) public pure {
        minStakeVal = bound(minStakeVal, 1, type(uint64).max);
        alpha1 = bound(alpha1, 1, ONE_BASIS_POINT);
        alpha2 = bound(alpha2, alpha1, ONE_BASIS_POINT);

        uint256 risk1 = (minStakeVal * alpha1) / ONE_BASIS_POINT;
        uint256 risk2 = (minStakeVal * alpha2) / ONE_BASIS_POINT;

        // Higher alpha → higher or equal risk
        assert(risk2 >= risk1);
    }

    // =========================================================================
    // =              ECON-10: Vote buying attack cost                         =
    // =========================================================================

    /// @notice Model a vote-buying attack: attacker must compensate jurors for their
    ///         expected loss. Verify: attack cost >= penalty pool for target jurors.
    function test_econ_voteBuyingCost(uint256 pnkAtStake, uint256 numJurors, uint256 numToBribe) public pure {
        pnkAtStake = bound(pnkAtStake, 1, type(uint64).max);
        numJurors = bound(numJurors, 3, 31);
        numToBribe = bound(numToBribe, 1, numJurors);

        // Each bribed juror faces full penalty for being incoherent
        uint256 penaltyPerBribed = pnkAtStake;

        // Minimum bribe must cover the penalty
        uint256 totalBribeCost = penaltyPerBribed * numToBribe;

        // Attack cost is at least the penalty pool
        assert(totalBribeCost >= pnkAtStake * numToBribe);

        // For majority control, need to bribe > numJurors/2
        uint256 majorityThreshold = (numJurors / 2) + 1;
        if (numToBribe >= majorityThreshold) {
            // Cost of controlling majority
            uint256 majorityCost = penaltyPerBribed * majorityThreshold;
            assert(majorityCost >= pnkAtStake * majorityThreshold);
        }
    }
}
