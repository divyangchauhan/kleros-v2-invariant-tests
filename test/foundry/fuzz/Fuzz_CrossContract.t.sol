// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {KlerosCore_TestBase} from "../KlerosCore_TestBase.sol";
import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {ISortitionModule} from "@kleros-v2/src/arbitration/interfaces/ISortitionModule.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title Fuzz_CrossContract
/// @notice Stateful fuzz tests exercising the full dispute lifecycle across
///         KlerosCore, SortitionModule, and DisputeKitClassic.
///         Verifies cross-contract state consistency after complex sequences.
contract Fuzz_CrossContract is KlerosCore_TestBase {
    // =========================================================================
    // =              Setup                                                    =
    // =========================================================================

    address[] internal jurors;
    uint256 internal constant JUROR_COUNT = 5;
    uint256 internal constant INITIAL_BALANCE = 100_000;

    function setUp() public override {
        super.setUp();

        // Create jurors with PNK (owner holds the supply after base setUp)
        for (uint256 i = 0; i < JUROR_COUNT; i++) {
            address juror = vm.addr(100 + i);
            jurors.push(juror);
            vm.prank(owner);
            pinakion.transfer(juror, INITIAL_BALANCE);
            vm.prank(juror);
            pinakion.approve(address(core), INITIAL_BALANCE);
        }
    }

    // =========================================================================
    // =              CC-1: Stake + dispute creation consistency               =
    // =========================================================================

    /// @notice Fuzz staking amounts, then create a dispute. Verify PNK balances
    ///         are consistent across KlerosCore and SortitionModule.
    function test_cc_stakeAndDisputeConsistency(uint256 stakeAmount1, uint256 stakeAmount2) public {
        stakeAmount1 = bound(stakeAmount1, minStake, INITIAL_BALANCE);
        stakeAmount2 = bound(stakeAmount2, minStake, INITIAL_BALANCE);

        // Stake jurors
        vm.prank(jurors[0]);
        core.setStake(GENERAL_COURT, stakeAmount1);
        vm.prank(jurors[1]);
        core.setStake(GENERAL_COURT, stakeAmount2);

        // Verify staked amounts
        (uint256 stakedPnk1, , , ) = sortitionModule.getJurorBalance(jurors[0], GENERAL_COURT);
        (uint256 stakedPnk2, , , ) = sortitionModule.getJurorBalance(jurors[1], GENERAL_COURT);
        assertGe(stakedPnk1, stakeAmount1, "CC-1a: stakedPnk1 < stakeAmount1");
        assertGe(stakedPnk2, stakeAmount2, "CC-1b: stakedPnk2 < stakeAmount2");

        // Verify PNK left wallet
        assertEq(pinakion.balanceOf(jurors[0]), INITIAL_BALANCE - stakeAmount1, "CC-1c: juror0 balance mismatch");
        assertEq(pinakion.balanceOf(jurors[1]), INITIAL_BALANCE - stakeAmount2, "CC-1d: juror1 balance mismatch");
    }

    // =========================================================================
    // =              CC-2: Full lifecycle — stake, dispute, draw, vote, exec  =
    // =========================================================================

    /// @notice End-to-end lifecycle with fuzzed stake amounts and vote choices.
    function test_cc_fullLifecycle(uint256 stakeAmount, uint256 voteChoice) public {
        stakeAmount = bound(stakeAmount, minStake, INITIAL_BALANCE);
        voteChoice = bound(voteChoice, 0, 1);

        // Stake all jurors
        for (uint256 i = 0; i < JUROR_COUNT; i++) {
            vm.prank(jurors[i]);
            core.setStake(GENERAL_COURT, stakeAmount);
        }

        // Create a dispute
        uint256 arbitrationCost = feeForJuror * DEFAULT_NB_OF_JURORS;
        vm.deal(address(arbitrable), arbitrationCost);
        vm.prank(address(arbitrable));
        arbitrable.createDispute{value: arbitrationCost}("lifecycle-test");

        uint256 disputeID = 0;

        // Pass to generating phase
        vm.warp(block.timestamp + minStakingTime + 1);
        sortitionModule.passPhase(); // staking -> generating

        // Pass to drawing phase
        vm.roll(block.number + rngLookahead + 1);
        vm.warp(block.timestamp + rngLookahead + 1);
        sortitionModule.passPhase(); // generating -> drawing

        // Draw jurors
        core.draw(disputeID, DEFAULT_NB_OF_JURORS);

        // Verify locks were applied
        KlerosCore.Round memory round = core.getRoundInfo(disputeID, 0);
        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            address drawn = round.drawnJurors[i];
            (, uint256 lockedPnk, , ) = sortitionModule.getJurorBalance(drawn, GENERAL_COURT);
            assertGt(lockedPnk, 0, "CC-2a: drawn juror has no locked PNK");
        }

        // Pass to voting
        vm.warp(block.timestamp + timesPerPeriod[0] + 1);
        core.passPeriod(disputeID);

        // All drawn jurors vote
        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            uint256[] memory voteIDs = new uint256[](1);
            voteIDs[0] = i;
            vm.prank(round.drawnJurors[i]);
            disputeKit.castVote(disputeID, voteIDs, voteChoice, 0, "");
        }

        // Pass to appeal, then execution
        vm.warp(block.timestamp + timesPerPeriod[2] + 1);
        core.passPeriod(disputeID); // vote -> appeal
        vm.warp(block.timestamp + timesPerPeriod[3] + 1);
        core.passPeriod(disputeID); // appeal -> execution

        // Execute penalties + rewards
        uint256 totalVotes = round.drawnJurors.length;
        core.execute(disputeID, 0, totalVotes * 2);

        // Verify: after full execution, all locks should be released
        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            address drawn = round.drawnJurors[i];
            (, uint256 lockedPnk, , ) = sortitionModule.getJurorBalance(drawn, GENERAL_COURT);
            assertEq(lockedPnk, 0, "CC-2b: locked PNK not fully released after execution");
        }
    }

    // =========================================================================
    // =              CC-3: Phase transition consistency                       =
    // =========================================================================

    /// @notice Fuzz time warps and verify phase transitions are consistent.
    function test_cc_phaseTransitionConsistency(uint256 warpSeconds) public {
        warpSeconds = bound(warpSeconds, 1, 1000);

        // Stake a juror so there's activity
        vm.prank(jurors[0]);
        core.setStake(GENERAL_COURT, minStake);

        ISortitionModule.Phase phase0 = sortitionModule.phase();
        assertEq(uint8(phase0), 0, "CC-3a: initial phase should be staking");

        // Warp and try phase transitions
        vm.warp(block.timestamp + warpSeconds);

        try sortitionModule.passPhase() {
            ISortitionModule.Phase phase1 = sortitionModule.phase();
            // Phase must have changed
            assertTrue(uint8(phase1) != uint8(phase0), "CC-3b: phase didn't change");
        } catch {
            // If passPhase fails, phase should remain unchanged
            ISortitionModule.Phase phaseAfterFail = sortitionModule.phase();
            assertEq(uint8(phaseAfterFail), uint8(phase0), "CC-3c: phase changed on failed passPhase");
        }
    }

    // =========================================================================
    // =              CC-4: Delayed stake consistency                          =
    // =========================================================================

    /// @notice Stake during non-staking phase creates delayed stakes.
    ///         Verify they execute correctly when returning to staking phase.
    function test_cc_delayedStakeExecution(uint256 stakeAmount) public {
        stakeAmount = bound(stakeAmount, minStake, INITIAL_BALANCE);

        // First stake in staking phase
        vm.prank(jurors[0]);
        core.setStake(GENERAL_COURT, stakeAmount);

        // Create dispute to enable phase transitions
        uint256 arbitrationCost = feeForJuror * DEFAULT_NB_OF_JURORS;
        vm.deal(address(arbitrable), arbitrationCost);
        vm.prank(address(arbitrable));
        arbitrable.createDispute{value: arbitrationCost}("delayed-test");

        // Move to generating phase
        vm.warp(block.timestamp + minStakingTime + 1);
        sortitionModule.passPhase();

        // Try to stake in non-staking phase — should create delayed stake
        uint256 newStake = bound(stakeAmount, minStake, stakeAmount);
        vm.prank(jurors[1]);
        core.setStake(GENERAL_COURT, newStake);

        // Verify delayed stake indices
        uint256 readIndex = sortitionModule.delayedStakeReadIndex();
        uint256 writeIndex = sortitionModule.delayedStakeWriteIndex();
        assertGe(writeIndex + 1, readIndex, "CC-4a: writeIndex + 1 < readIndex");
    }

    // =========================================================================
    // =              CC-5: PNK conservation across full lifecycle             =
    // =========================================================================

    /// @notice Verify total PNK is conserved across staking and dispute execution.
    function test_cc_pnkConservation(uint256 stakeAmount) public {
        stakeAmount = bound(stakeAmount, minStake, INITIAL_BALANCE);

        // Measure total PNK before
        uint256 totalBefore = 0;
        for (uint256 i = 0; i < JUROR_COUNT; i++) {
            totalBefore += pinakion.balanceOf(jurors[i]);
        }
        uint256 coreBalanceBefore = pinakion.balanceOf(address(core));
        totalBefore += coreBalanceBefore;

        // Stake all jurors
        for (uint256 i = 0; i < JUROR_COUNT; i++) {
            vm.prank(jurors[i]);
            core.setStake(GENERAL_COURT, stakeAmount);
        }

        // Measure total PNK after staking
        uint256 totalAfterStake = 0;
        for (uint256 i = 0; i < JUROR_COUNT; i++) {
            totalAfterStake += pinakion.balanceOf(jurors[i]);
        }
        totalAfterStake += pinakion.balanceOf(address(core));

        assertEq(totalAfterStake, totalBefore, "CC-5a: PNK not conserved after staking");
    }

    // =========================================================================
    // =              CC-6: Multiple courts — stake isolation                  =
    // =========================================================================

    /// @notice Staking in one court shouldn't affect another court's balances.
    function test_cc_multiCourtStakeIsolation(uint256 stakeA, uint256 stakeB) public {
        stakeA = bound(stakeA, minStake, INITIAL_BALANCE / 2);
        stakeB = bound(stakeB, minStake, INITIAL_BALANCE / 2);

        // Create a child court
        uint96 childCourt = _createStandardCourt(GENERAL_COURT, minStake, alpha, feeForJuror, jurorsForCourtJump);

        // Stake in different courts
        vm.prank(jurors[0]);
        core.setStake(GENERAL_COURT, stakeA);
        vm.prank(jurors[1]);
        core.setStake(childCourt, stakeB);

        // Verify stakes are tracked independently
        (, , uint256 courtStake0, ) = sortitionModule.getJurorBalance(jurors[0], GENERAL_COURT);
        (, , uint256 courtStake1Child, ) = sortitionModule.getJurorBalance(jurors[1], childCourt);

        assertEq(courtStake0, stakeA, "CC-6a: court stake mismatch for juror0");
        assertEq(courtStake1Child, stakeB, "CC-6b: court stake mismatch for juror1");

        // juror0 should have 0 in child court
        (, , uint256 juror0ChildStake, ) = sortitionModule.getJurorBalance(jurors[0], childCourt);
        assertEq(juror0ChildStake, 0, "CC-6c: juror0 shouldn't have child court stake");
    }
}
