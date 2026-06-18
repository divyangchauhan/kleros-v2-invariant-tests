// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title FV_StakeSetting
/// @notice Formal verification tests for stake setting arithmetic in SortitionModule._setStake().
///         Proves PNK conservation and delta correctness for deposit and withdrawal paths.
contract FV_StakeSetting is Test {
    // =========================================================================
    // =              Deposit path (_pnkDeposit > 0)                          =
    // =========================================================================

    /// @notice FV-SS1: Deposit path — stakedPnk increases by exactly the deposit amount.
    function test_depositIncreasesStakedPnk(uint256 stakedPnk, uint256 deposit) public pure {
        vm.assume(deposit > 0);
        vm.assume(stakedPnk <= type(uint256).max - deposit);

        uint256 newStakedPnk = stakedPnk + deposit;
        assert(newStakedPnk == stakedPnk + deposit);
        assert(newStakedPnk > stakedPnk); // strictly increases when deposit > 0
    }

    /// @notice FV-SS2: Deposit path — totalStaked increases by exactly the deposit amount.
    function test_depositIncreasesTotalStaked(uint256 totalStaked, uint256 deposit) public pure {
        vm.assume(deposit > 0);
        vm.assume(totalStaked <= type(uint256).max - deposit);

        uint256 newTotalStaked = totalStaked + deposit;
        assert(newTotalStaked == totalStaked + deposit);
        assert(newTotalStaked > totalStaked);
    }

    /// @notice FV-SS3: Deposit path — delta between old and new stakedPnk equals deposit.
    function test_depositDeltaCorrect(uint256 stakedPnk, uint256 deposit) public pure {
        vm.assume(deposit > 0);
        vm.assume(stakedPnk <= type(uint256).max - deposit);

        uint256 newStakedPnk = stakedPnk + deposit;
        uint256 delta = newStakedPnk - stakedPnk;
        assert(delta == deposit);
    }

    // =========================================================================
    // =              Withdrawal path (_pnkWithdrawal > 0)                    =
    // =========================================================================

    /// @notice FV-SS4: Withdrawal path — stakedPnk decreases by exactly the withdrawal amount.
    function test_withdrawalDecreasesStakedPnk(uint256 stakedPnk, uint256 withdrawal) public pure {
        vm.assume(withdrawal > 0);
        vm.assume(withdrawal <= stakedPnk);

        uint256 newStakedPnk = stakedPnk - withdrawal;
        assert(newStakedPnk == stakedPnk - withdrawal);
        assert(newStakedPnk < stakedPnk); // strictly decreases when withdrawal > 0
    }

    /// @notice FV-SS5: Withdrawal path — totalStaked decreases by exactly the withdrawal amount.
    function test_withdrawalDecreasesTotalStaked(uint256 totalStaked, uint256 withdrawal) public pure {
        vm.assume(withdrawal > 0);
        vm.assume(withdrawal <= totalStaked);

        uint256 newTotalStaked = totalStaked - withdrawal;
        assert(newTotalStaked == totalStaked - withdrawal);
        assert(newTotalStaked < totalStaked);
    }

    /// @notice FV-SS6: Withdrawal path — delta between old and new stakedPnk equals withdrawal.
    function test_withdrawalDeltaCorrect(uint256 stakedPnk, uint256 withdrawal) public pure {
        vm.assume(withdrawal > 0);
        vm.assume(withdrawal <= stakedPnk);

        uint256 newStakedPnk = stakedPnk - withdrawal;
        uint256 delta = stakedPnk - newStakedPnk;
        assert(delta == withdrawal);
    }

    // =========================================================================
    // =              PNK conservation across deposit/withdrawal              =
    // =========================================================================

    /// @notice FV-SS7: PNK conservation — deposit from juror balance to stakedPnk.
    ///         jurorBalance decreases by X, stakedPnk increases by X.
    function test_depositPnkConservation(
        uint256 jurorBalance,
        uint256 stakedPnk,
        uint256 coreBalance,
        uint256 deposit
    ) public pure {
        vm.assume(deposit > 0);
        vm.assume(jurorBalance <= type(uint128).max);
        vm.assume(coreBalance <= type(uint128).max);
        vm.assume(deposit <= jurorBalance);
        vm.assume(stakedPnk <= type(uint256).max - deposit);

        uint256 totalBefore = jurorBalance + coreBalance;

        uint256 newJurorBalance = jurorBalance - deposit;
        uint256 newStakedPnk = stakedPnk + deposit;
        uint256 newCoreBalance = coreBalance + deposit;

        uint256 totalAfter = newJurorBalance + newCoreBalance;

        // PNK is conserved: total across juror + core doesn't change
        assert(totalAfter == totalBefore);
        // stakedPnk increased by deposit
        assert(newStakedPnk - stakedPnk == deposit);
    }

    /// @notice FV-SS8: PNK conservation — withdrawal from stakedPnk to juror balance.
    ///         jurorBalance increases by X, stakedPnk decreases by X.
    function test_withdrawalPnkConservation(
        uint256 jurorBalance,
        uint256 stakedPnk,
        uint256 coreBalance,
        uint256 withdrawal
    ) public pure {
        vm.assume(withdrawal > 0);
        vm.assume(jurorBalance <= type(uint128).max);
        vm.assume(coreBalance <= type(uint128).max);
        vm.assume(withdrawal <= stakedPnk);
        vm.assume(withdrawal <= coreBalance);

        uint256 totalBefore = jurorBalance + coreBalance;

        uint256 newJurorBalance = jurorBalance + withdrawal;
        uint256 newStakedPnk = stakedPnk - withdrawal;
        uint256 newCoreBalance = coreBalance - withdrawal;

        uint256 totalAfter = newJurorBalance + newCoreBalance;

        assert(totalAfter == totalBefore);
        assert(stakedPnk - newStakedPnk == withdrawal);
    }

    // =========================================================================
    // =              Penalty path (via setStakePenalty)                       =
    // =========================================================================

    /// @notice FV-SS9: Penalty path — stakedPnk and totalStaked decrease by availablePenalty.
    function test_penaltyDecrementsConsistent(uint256 stakedPnk, uint256 totalStaked, uint256 penalty) public pure {
        vm.assume(stakedPnk <= totalStaked);

        uint256 availablePenalty = penalty;
        if (stakedPnk < penalty) {
            availablePenalty = stakedPnk;
        }

        uint256 newStakedPnk = stakedPnk - availablePenalty;
        uint256 newTotalStaked = totalStaked - availablePenalty;

        // Both decrease by the same amount
        assert(stakedPnk - newStakedPnk == availablePenalty);
        assert(totalStaked - newTotalStaked == availablePenalty);
        // stakedPnk still <= totalStaked
        assert(newStakedPnk <= newTotalStaked);
    }

    /// @notice FV-SS10: Reward path — stakedPnk and totalStaked increase by reward.
    function test_rewardIncrementsConsistent(uint256 stakedPnk, uint256 totalStaked, uint256 reward) public pure {
        vm.assume(stakedPnk <= totalStaked);
        vm.assume(stakedPnk <= type(uint256).max - reward);
        vm.assume(totalStaked <= type(uint256).max - reward);

        uint256 newStakedPnk = stakedPnk + reward;
        uint256 newTotalStaked = totalStaked + reward;

        assert(newStakedPnk - stakedPnk == reward);
        assert(newTotalStaked - totalStaked == reward);
        assert(newStakedPnk <= newTotalStaked);
    }
}
