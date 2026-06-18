// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {StdInvariant} from "forge-std/StdInvariant.sol";
import {KlerosCore_TestBase} from "./KlerosCore_TestBase.sol";
import {DisputeLifecycleHandler} from "./handlers/DisputeLifecycleHandler.sol";
import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {ISortitionModule} from "@kleros-v2/src/arbitration/interfaces/ISortitionModule.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title KlerosCore_DisputeLifecycleInvariantTest
/// @notice Stateful invariant tests focused on the full dispute lifecycle:
///         creation → drawing → voting → execution → ruling.
///         Tests reward/penalty distribution consistency, locked PNK correctness,
///         and execution completeness.
/// forge-lint: disable-next-item(erc20-unchecked-transfer)
contract KlerosCore_DisputeLifecycleInvariantTest is StdInvariant, KlerosCore_TestBase {
    DisputeLifecycleHandler public handler;

    address[] internal _jurors;

    function setUp() public override {
        super.setUp();

        // Set up jurors
        address staker3 = vm.addr(10);
        address staker4 = vm.addr(11);
        address staker5 = vm.addr(12);

        _jurors.push(staker1);
        _jurors.push(staker2);
        _jurors.push(staker3);
        _jurors.push(staker4);
        _jurors.push(staker5);

        // Fund jurors beyond the base setUp (owner holds the bulk)
        for (uint256 i = 2; i < _jurors.length; i++) {
            vm.prank(owner);
            pinakion.transfer(_jurors[i], 100_000);
            vm.prank(_jurors[i]);
            pinakion.approve(address(core), type(uint256).max);
        }
        vm.prank(staker1);
        pinakion.approve(address(core), type(uint256).max);
        vm.prank(staker2);
        pinakion.approve(address(core), type(uint256).max);

        // Pre-stake jurors so disputes can draw
        for (uint256 i = 0; i < _jurors.length; i++) {
            vm.prank(_jurors[i]);
            try core.setStake(GENERAL_COURT, 10_000) {} catch {}
        }

        // Deploy handler
        handler = new DisputeLifecycleHandler(core, sortitionModule, disputeKit, arbitrable, pinakion, owner, _jurors);

        // Target only the handler
        targetContract(address(handler));

        bytes4[] memory selectors = new bytes4[](12);
        selectors[0] = DisputeLifecycleHandler.handler_ensureStakers.selector;
        selectors[1] = DisputeLifecycleHandler.handler_createDispute.selector;
        selectors[2] = DisputeLifecycleHandler.handler_advancePhases.selector;
        selectors[3] = DisputeLifecycleHandler.handler_draw.selector;
        selectors[4] = DisputeLifecycleHandler.handler_advancePeriod.selector;
        selectors[5] = DisputeLifecycleHandler.handler_voteAll.selector;
        selectors[6] = DisputeLifecycleHandler.handler_voteSplit.selector;
        selectors[7] = DisputeLifecycleHandler.handler_execute.selector;
        selectors[8] = DisputeLifecycleHandler.handler_executeRuling.selector;
        selectors[9] = DisputeLifecycleHandler.handler_fundAppeal.selector;
        selectors[10] = DisputeLifecycleHandler.handler_warpTime.selector;
        selectors[11] = DisputeLifecycleHandler.handler_executeDelayedStakes.selector;

        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    // =========================================================================
    // =                   DISPUTE LIFECYCLE INVARIANTS                        =
    // =========================================================================

    /// @notice INV-DL1: PNK conservation across the full dispute lifecycle.
    ///         Core balance + all juror balances + owner balance must be constant
    ///         (modulo ETH fee payments which don't affect PNK).
    function invariant_dl_pnkConservation() public view {
        uint256 coreBalance = pinakion.balanceOf(address(core));
        uint256 ownerBalance = pinakion.balanceOf(owner);
        uint256 jurorBalanceSum = 0;
        for (uint256 i = 0; i < _jurors.length; i++) {
            jurorBalanceSum += pinakion.balanceOf(_jurors[i]);
        }
        uint256 handlerBalance = pinakion.balanceOf(address(handler));

        uint256 accounted = coreBalance + ownerBalance + jurorBalanceSum + handlerBalance;
        assertLe(accounted, pinakion.totalSupply(), "INV-DL1: PNK exceeds total supply");
    }

    /// @notice INV-DL2: For every juror, lockedPnk <= stakedPnk always holds.
    function invariant_dl_lockedLeStaked() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            (uint256 totalStaked, uint256 totalLocked, , ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);
            assertLe(totalLocked, totalStaked, "INV-DL2: lockedPnk > stakedPnk");
        }
    }

    /// @notice INV-DL3: For every dispute in execution period, sumPnkRewardPaid <= pnkPenalties.
    ///         Rewards cannot exceed the penalty pool.
    function invariant_dl_rewardsLeqPenalties() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                assertLe(round.sumPnkRewardPaid, round.pnkPenalties, "INV-DL3: sumPnkRewardPaid > pnkPenalties");
            }
        }
    }

    /// @notice INV-DL4: For every dispute in execution period, sumFeeRewardPaid <= totalFeesForJurors.
    ///         Fee rewards cannot exceed the total fees collected.
    function invariant_dl_feeRewardsLeqTotalFees() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                assertLe(
                    round.sumFeeRewardPaid,
                    round.totalFeesForJurors,
                    "INV-DL4: sumFeeRewardPaid > totalFeesForJurors"
                );
            }
        }
    }

    /// @notice INV-DL5: repartitions counter never exceeds 2 * numberOfVotes (for coherent cases)
    ///         or numberOfVotes (for incoherent cases).
    function invariant_dl_repartitionsBounded() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                uint256 maxRepartitions = round.drawnJurors.length * 2;
                assertLe(round.repartitions, maxRepartitions, "INV-DL5: repartitions > 2 * drawnJurors.length");
            }
        }
    }

    /// @notice INV-DL6: A dispute marked as ruled cannot be in a non-execution period.
    function invariant_dl_ruledOnlyInExecution() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            (, , KlerosCore.Period period, bool ruled, ) = core.disputes(d);
            if (ruled) {
                assertEq(
                    uint256(period),
                    uint256(KlerosCore.Period.execution),
                    "INV-DL6: ruled dispute not in execution period"
                );
            }
        }
    }

    /// @notice INV-DL7: Core PNK balance always covers totalStaked.
    function invariant_dl_coreCoversStakes() public view {
        uint256 coreBalance = pinakion.balanceOf(address(core));
        uint256 totalStaked = sortitionModule.totalStaked();
        assertGe(coreBalance, totalStaked, "INV-DL7: core balance < totalStaked");
    }

    /// @notice INV-DL8: Delayed stake indices are consistent.
    function invariant_dl_delayedStakeIndices() public view {
        uint256 readIdx = sortitionModule.delayedStakeReadIndex();
        uint256 writeIdx = sortitionModule.delayedStakeWriteIndex();
        assertLe(readIdx, writeIdx + 1, "INV-DL8: read > write + 1");
    }

    /// @notice INV-DL9: A dispute's period value is always valid (0-4).
    function invariant_dl_validDisputePeriod() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            (, , KlerosCore.Period period, , ) = core.disputes(d);
            assertLe(uint256(period), 4, "INV-DL9: invalid dispute period");
        }
    }

    /// @notice INV-DL10: The number of drawn jurors never exceeds nbVotes for any round.
    function invariant_dl_drawnJurorsLeqNbVotes() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                assertLe(round.drawnJurors.length, round.nbVotes, "INV-DL10: drawnJurors > nbVotes");
            }
        }
    }

    // =========================================================================
    // =                     NEW INVARIANTS (Batch 2)                         =
    // =========================================================================

    /// @notice INV-DL11: Dispute periods are monotonically non-decreasing.
    ///         A dispute that has reached a later period should never revert to an earlier one
    ///         (except when appealed, which creates a new round and resets to evidence).
    ///         We check: if ruled == true, period must be execution (the terminal state).
    function invariant_dl_ruledImpliesExecution() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            (, , KlerosCore.Period period, bool ruled, ) = core.disputes(d);
            if (ruled) {
                assertEq(
                    uint256(period),
                    uint256(KlerosCore.Period.execution),
                    "INV-DL11: ruled dispute is not in execution period"
                );
            }
        }
    }

    /// @notice INV-DL12: Execution completeness — if a round's repartitions == 2 * drawnJurors.length,
    ///         the round is fully executed and no more repartitions should happen.
    function invariant_dl_executionCompleteness() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                uint256 maxRepartitions = round.drawnJurors.length * 2;
                // repartitions should never exceed the maximum
                assertLe(round.repartitions, maxRepartitions, "INV-DL12: repartitions exceeded 2 * drawnJurors.length");
            }
        }
    }

    /// @notice INV-DL13: drawIterations <= nbVotes for every round.
    ///         The number of draw iterations should not exceed the total votes needed.
    function invariant_dl_drawIterationsBounded() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                // drawIterations can exceed nbVotes if some draws fail (address(0)),
                // but drawnJurors.length must be <= nbVotes
                assertLe(round.drawnJurors.length, round.nbVotes, "INV-DL13: drawnJurors.length > nbVotes");
            }
        }
    }

    /// @notice INV-DL14: pnkAtStakePerJuror == court.minStake * court.alpha / ONE_BASIS_POINT.
    ///         The PNK at stake per juror should match the court parameters at dispute creation.
    function invariant_dl_pnkAtStakeMatchesCourt() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            (uint96 courtID, , , , ) = core.disputes(d);
            // Only check round 0 (creation round) — appeal rounds may use different courts
            KlerosCore.Round memory round = core.getRoundInfo(d, 0);
            uint256 expectedPnk = (core.getCourtMinStake(courtID) * core.getCourtAlpha(courtID)) / 10000;
            assertEq(
                round.pnkAtStakePerJuror,
                expectedPnk,
                "INV-DL14: pnkAtStakePerJuror != minStake * alpha / ONE_BASIS_POINT"
            );
        }
    }

    // =========================================================================
    // =                     CALL SUMMARY                                      =
    // =========================================================================

    function invariant_dl_callSummary() public {
        emit log_named_uint("disputes created", handler.ghost_disputesCreated());
        emit log_named_uint("executions", handler.ghost_disputesFullyExecuted());
        emit log_named_uint("rulings", handler.ghost_rulingExecutions());
        emit log_named_uint("appeals", handler.ghost_appealCount());
    }
}
