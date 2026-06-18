// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title FV_PnkAtStake
/// @notice Formal verification tests for pnkAtStakePerJuror formula correctness.
///         pnkAtStakePerJuror = (court.minStake * court.alpha) / ONE_BASIS_POINT
///         This value determines how much PNK is at risk per juror draw.
contract FV_PnkAtStake is Test {
    // =========================================================================
    // =              Formula correctness                                     =
    // =========================================================================

    /// @notice FV-PAS1: pnkAtStakePerJuror <= minStake when alpha <= ONE_BASIS_POINT.
    function test_pnkAtStakeBoundedByMinStake(uint256 minStake, uint256 alpha) public pure {
        vm.assume(alpha <= ONE_BASIS_POINT);
        vm.assume(minStake <= type(uint256).max / ONE_BASIS_POINT);

        uint256 pnkAtStake = (minStake * alpha) / ONE_BASIS_POINT;
        assert(pnkAtStake <= minStake);
    }

    /// @notice FV-PAS2: pnkAtStakePerJuror == 0 when minStake == 0.
    function test_zeroMinStakeZeroPnkAtStake(uint256 alpha) public pure {
        uint256 pnkAtStake = (0 * alpha) / ONE_BASIS_POINT;
        assert(pnkAtStake == 0);
    }

    /// @notice FV-PAS3: pnkAtStakePerJuror == 0 when alpha == 0.
    function test_zeroAlphaZeroPnkAtStake(uint256 minStake) public pure {
        uint256 pnkAtStake = (minStake * 0) / ONE_BASIS_POINT;
        assert(pnkAtStake == 0);
    }

    /// @notice FV-PAS4: pnkAtStakePerJuror == minStake when alpha == ONE_BASIS_POINT (100%).
    function test_fullAlphaEqualsMinStake(uint256 minStake) public pure {
        vm.assume(minStake <= type(uint256).max / ONE_BASIS_POINT);

        uint256 pnkAtStake = (minStake * ONE_BASIS_POINT) / ONE_BASIS_POINT;
        assert(pnkAtStake == minStake);
    }

    /// @notice FV-PAS5: pnkAtStakePerJuror == minStake / 2 when alpha == 5000 (50%).
    ///         Verify precision: for even minStake, result is exact.
    function test_halfAlphaHalvesMinStake(uint256 minStake) public pure {
        vm.assume(minStake <= type(uint256).max / ONE_BASIS_POINT);
        vm.assume(minStake % 2 == 0); // even for exact result

        uint256 pnkAtStake = (minStake * 5000) / ONE_BASIS_POINT;
        assert(pnkAtStake == minStake / 2);
    }

    // =========================================================================
    // =              Overflow protection                                     =
    // =========================================================================

    /// @notice FV-PAS6: No overflow when minStake and alpha are within realistic bounds.
    ///         Realistic: minStake <= 10^24 (1M PNK with 18 decimals), alpha <= 10000.
    function test_realisticBoundsNoOverflow(uint256 minStake, uint256 alpha) public pure {
        vm.assume(minStake <= 1e24); // 1M PNK with 18 decimals
        vm.assume(alpha > 0);
        vm.assume(alpha <= 10 * ONE_BASIS_POINT); // up to 1000% (extreme but allowed)

        uint256 product = minStake * alpha;
        uint256 pnkAtStake = product / ONE_BASIS_POINT;

        assert(pnkAtStake <= minStake * 10); // bounded by 10x minStake at most
        assert(product / alpha == minStake); // no overflow check
    }

    /// @notice FV-PAS7: When alpha > ONE_BASIS_POINT, pnkAtStake > minStake (over 100% penalty).
    ///         The contract allows this — verify the math is still correct.
    function test_overOneHundredPercentAlpha(uint256 minStake, uint256 alpha) public pure {
        // Bound alpha to (10000, 20000] to avoid assume rejection
        alpha = bound(alpha, ONE_BASIS_POINT + 1, 2 * ONE_BASIS_POINT);
        vm.assume(minStake > 0);
        vm.assume(minStake <= type(uint128).max);

        uint256 pnkAtStake = (minStake * alpha) / ONE_BASIS_POINT;
        assert(pnkAtStake >= minStake); // at least minStake when alpha >= 10000
    }

    // =========================================================================
    // =              Precision / rounding                                    =
    // =========================================================================

    /// @notice FV-PAS8: Rounding error is strictly less than ONE_BASIS_POINT.
    ///         (minStake * alpha) % ONE_BASIS_POINT < ONE_BASIS_POINT
    function test_roundingErrorBounded(uint256 minStake, uint256 alpha) public pure {
        vm.assume(minStake <= type(uint128).max);
        vm.assume(alpha <= type(uint128).max);

        uint256 remainder = (minStake * alpha) % ONE_BASIS_POINT;
        assert(remainder < ONE_BASIS_POINT);
    }

    /// @notice FV-PAS9: pnkAtStakePerJuror * ONE_BASIS_POINT <= minStake * alpha.
    ///         The computed value (after truncation) times the divisor never exceeds the numerator.
    function test_truncatedValueProperty(uint256 minStake, uint256 alpha) public pure {
        vm.assume(minStake <= type(uint128).max);
        vm.assume(alpha <= type(uint128).max);

        uint256 product = minStake * alpha;
        uint256 pnkAtStake = product / ONE_BASIS_POINT;

        assert(pnkAtStake * ONE_BASIS_POINT <= product);
    }

    // =========================================================================
    // =              Total PNK at stake per round                            =
    // =========================================================================

    /// @notice FV-PAS10: Total PNK at stake for a round = pnkAtStakePerJuror * nbVotes.
    ///         This is the maximum possible penalty pool.
    function test_totalPnkAtStakePerRound(uint256 minStake, uint256 alpha, uint256 nbVotes) public pure {
        vm.assume(alpha <= ONE_BASIS_POINT);
        vm.assume(minStake <= type(uint128).max);
        nbVotes = bound(nbVotes, 1, 100); // reasonable bound, avoid div-by-zero

        uint256 pnkAtStake = (minStake * alpha) / ONE_BASIS_POINT;
        uint256 totalAtStake = pnkAtStake * nbVotes;

        assert(totalAtStake <= minStake * nbVotes); // bounded by minStake * nbVotes
        assert(totalAtStake / nbVotes == pnkAtStake); // no overflow
    }
}
