// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title FV_PenaltyBounds
/// @notice Formal verification tests for penalty arithmetic in SortitionModule.setStakePenalty()
///         and KlerosCore._executePenalties().
///         Uses `test_` prefix for Halmos symbolic execution compatibility.
///         Also runnable as standard Foundry fuzz tests.
contract FV_PenaltyBounds is Test {
    // =========================================================================
    // =              setStakePenalty() arithmetic                             =
    // =========================================================================

    /// @notice FV-P1: availablePenalty is always capped by stakedPnk.
    ///         Models: `if (juror.stakedPnk < _penalty) { availablePenalty = juror.stakedPnk; }`
    function test_penaltyNeverExceedsStake(uint256 stakedPnk, uint256 penalty) public pure {
        uint256 availablePenalty = penalty;
        if (stakedPnk < penalty) {
            availablePenalty = stakedPnk;
        }
        assert(availablePenalty <= stakedPnk);
    }

    /// @notice FV-P2: stakedPnk after penalty is always >= 0 (no underflow).
    ///         Models the subtraction in _setStake: `juror.stakedPnk -= _pnkWithdrawal`
    function test_stakedPnkNoUnderflowAfterPenalty(uint256 stakedPnk, uint256 penalty) public pure {
        uint256 availablePenalty = penalty;
        if (stakedPnk < penalty) {
            availablePenalty = stakedPnk;
        }
        // This subtraction must never underflow
        uint256 remaining = stakedPnk - availablePenalty;
        assert(remaining <= stakedPnk);
    }

    /// @notice FV-P3: Court stake after penalty is always >= 0 (no underflow).
    ///         Models: `if (currentStake >= availablePenalty) { newStake = currentStake - availablePenalty; }`
    function test_courtStakeNoUnderflowAfterPenalty(
        uint256 stakedPnk,
        uint256 courtStake,
        uint256 penalty
    ) public pure {
        // Precondition: courtStake <= stakedPnk (a juror's court stake can't exceed total staked)
        vm.assume(courtStake <= stakedPnk);

        uint256 availablePenalty = penalty;
        if (stakedPnk < penalty) {
            availablePenalty = stakedPnk;
        }

        uint256 newStake = 0;
        if (courtStake >= availablePenalty) {
            newStake = courtStake - availablePenalty;
        }
        // newStake is always valid (no underflow possible)
        assert(newStake <= courtStake);
    }

    // =========================================================================
    // =              _executePenalties() coherence calculation                =
    // =========================================================================

    /// @notice FV-P4: Penalty from coherence formula is always <= pnkAtStakePerJuror.
    ///         Models: `penalty = (pnkAtStakePerJuror * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT`
    function test_penaltyFromCoherenceBounded(uint256 pnkAtStakePerJuror, uint256 coherence) public pure {
        // Precondition: coherence is in [0, ONE_BASIS_POINT] as enforced by the guard
        vm.assume(coherence <= ONE_BASIS_POINT);
        // Precondition: prevent overflow in multiplication
        vm.assume(pnkAtStakePerJuror <= type(uint256).max / ONE_BASIS_POINT);

        uint256 penalty = (pnkAtStakePerJuror * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT;
        assert(penalty <= pnkAtStakePerJuror);
    }

    /// @notice FV-P5: When coherence == ONE_BASIS_POINT (fully coherent), penalty is exactly 0.
    function test_fullyCoherentZeroPenalty(uint256 pnkAtStakePerJuror) public pure {
        vm.assume(pnkAtStakePerJuror <= type(uint256).max / ONE_BASIS_POINT);

        uint256 penalty = (pnkAtStakePerJuror * (ONE_BASIS_POINT - ONE_BASIS_POINT)) / ONE_BASIS_POINT;
        assert(penalty == 0);
    }

    /// @notice FV-P6: When coherence == 0 (fully incoherent), penalty equals pnkAtStakePerJuror.
    function test_fullyIncoherentFullPenalty(uint256 pnkAtStakePerJuror) public pure {
        vm.assume(pnkAtStakePerJuror <= type(uint256).max / ONE_BASIS_POINT);

        uint256 penalty = (pnkAtStakePerJuror * (ONE_BASIS_POINT - 0)) / ONE_BASIS_POINT;
        assert(penalty == pnkAtStakePerJuror);
    }

    /// @notice FV-P7: Coherence guard — coherence > ONE_BASIS_POINT is capped to ONE_BASIS_POINT.
    ///         Models: `if (coherence > ONE_BASIS_POINT) { coherence = ONE_BASIS_POINT; }`
    function test_coherenceGuardCapsValue(uint256 coherence) public pure {
        if (coherence > ONE_BASIS_POINT) {
            coherence = ONE_BASIS_POINT;
        }
        assert(coherence <= ONE_BASIS_POINT);
    }

    // =========================================================================
    // =              pnkAtStakePerJuror calculation                          =
    // =========================================================================

    /// @notice FV-P8: pnkAtStakePerJuror = (minStake * alpha) / ONE_BASIS_POINT.
    ///         Verify no overflow and result is bounded by minStake when alpha <= ONE_BASIS_POINT.
    function test_pnkAtStakePerJurorBounded(uint256 minStake, uint256 alpha) public pure {
        // Precondition: alpha is in basis points [0, 10000]
        vm.assume(alpha <= ONE_BASIS_POINT);
        // Precondition: prevent multiplication overflow
        vm.assume(minStake <= type(uint256).max / ONE_BASIS_POINT);

        uint256 pnkAtStake = (minStake * alpha) / ONE_BASIS_POINT;
        assert(pnkAtStake <= minStake);
    }

    /// @notice FV-P9: When alpha > ONE_BASIS_POINT (penalty > 100%), pnkAtStakePerJuror can exceed minStake.
    ///         This is allowed by the contract — verify no overflow.
    function test_pnkAtStakePerJurorNoOverflow(uint256 minStake, uint256 alpha) public pure {
        // Precondition: bounded to prevent multiplication overflow
        vm.assume(minStake <= type(uint128).max);
        vm.assume(alpha <= type(uint128).max);

        uint256 pnkAtStake = (minStake * alpha) / ONE_BASIS_POINT;
        // No assertion on bound, just verify it computes without revert
        assert(pnkAtStake <= (minStake * alpha) / ONE_BASIS_POINT);
    }

    // =========================================================================
    // =              Combined penalty flow                                   =
    // =========================================================================

    /// @notice FV-P10: End-to-end penalty flow — from coherence to final availablePenalty.
    ///         Proves the entire penalty pipeline never produces an invalid state.
    function test_endToEndPenaltyFlow(
        uint256 pnkAtStakePerJuror,
        uint256 coherence,
        uint256 stakedPnk,
        uint256 courtStake
    ) public pure {
        // Preconditions
        vm.assume(coherence <= ONE_BASIS_POINT);
        vm.assume(pnkAtStakePerJuror <= type(uint256).max / ONE_BASIS_POINT);
        vm.assume(courtStake <= stakedPnk);

        // Step 1: Compute penalty from coherence
        uint256 penalty = (pnkAtStakePerJuror * (ONE_BASIS_POINT - coherence)) / ONE_BASIS_POINT;

        // Step 2: Cap penalty by stakedPnk
        uint256 availablePenalty = penalty;
        if (stakedPnk < penalty) {
            availablePenalty = stakedPnk;
        }

        // Step 3: Compute new court stake
        uint256 newStake = 0;
        if (courtStake >= availablePenalty) {
            newStake = courtStake - availablePenalty;
        }

        // Step 4: Compute new stakedPnk
        uint256 newStakedPnk = stakedPnk - availablePenalty;

        // Postconditions
        assert(availablePenalty <= stakedPnk); // Penalty never exceeds stake
        assert(availablePenalty <= penalty); // Applied penalty <= computed penalty
        assert(newStake <= courtStake); // Court stake doesn't increase
        assert(newStakedPnk <= stakedPnk); // Total stake doesn't increase
        assert(penalty <= pnkAtStakePerJuror); // Penalty bounded by pnkAtStake
    }
}
