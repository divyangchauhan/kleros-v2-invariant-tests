// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {StdInvariant} from "forge-std/StdInvariant.sol";
import {KlerosCore_TestBase} from "./KlerosCore_TestBase.sol";
import {StakingHandler} from "./handlers/StakingHandler.sol";
import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {ISortitionModule} from "@kleros-v2/src/arbitration/interfaces/ISortitionModule.sol";
import {SortitionTrees, TreeKey, CourtID} from "@kleros-v2/src/libraries/SortitionTrees.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title KlerosCore_SortitionTreeInvariantTest
/// @notice Stateful invariant tests focused on sortition tree integrity.
///         Verifies that tree values stay consistent with juror stakes across
///         staking, unstaking, penalties, rewards, and delayed stake execution.
/// forge-lint: disable-next-item(erc20-unchecked-transfer)
contract KlerosCore_SortitionTreeInvariantTest is StdInvariant, KlerosCore_TestBase {
    StakingHandler public handler;

    address[] internal _jurors;
    uint96[] internal _courtIDs;

    function setUp() public override {
        super.setUp();

        address staker3 = vm.addr(10);
        address staker4 = vm.addr(11);

        _jurors.push(staker1);
        _jurors.push(staker2);
        _jurors.push(staker3);
        _jurors.push(staker4);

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

        // Create two child courts for multi-court staking
        uint96 childCourt1 = _createStandardCourt(GENERAL_COURT, minStake, alpha, feeForJuror, jurorsForCourtJump);
        uint96 childCourt2 = _createStandardCourt(GENERAL_COURT, minStake, alpha, feeForJuror, jurorsForCourtJump);

        _courtIDs.push(GENERAL_COURT);
        _courtIDs.push(childCourt1);
        _courtIDs.push(childCourt2);

        handler = new StakingHandler(
            core,
            sortitionModule,
            disputeKit,
            arbitrable,
            pinakion,
            owner,
            _jurors,
            _courtIDs
        );

        targetContract(address(handler));

        bytes4[] memory selectors = new bytes4[](10);
        selectors[0] = StakingHandler.handler_setStake.selector;
        selectors[1] = StakingHandler.handler_createDispute.selector;
        selectors[2] = StakingHandler.handler_passPhase.selector;
        selectors[3] = StakingHandler.handler_warpTime.selector;
        selectors[4] = StakingHandler.handler_draw.selector;
        selectors[5] = StakingHandler.handler_passPeriod.selector;
        selectors[6] = StakingHandler.handler_castVote.selector;
        selectors[7] = StakingHandler.handler_execute.selector;
        selectors[8] = StakingHandler.handler_executeDelayedStakes.selector;
        selectors[9] = StakingHandler.handler_withdrawLeftoverPNK.selector;

        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    // =========================================================================
    // =                   SORTITION TREE INVARIANTS                           =
    // =========================================================================

    /// @notice INV-ST1: AUDIT FINDING — General court tree value should be >= any child court
    ///         tree value for the same juror. After setStakePenalty reduces stakedPnk but only
    ///         updates the penalized court's tree, the general court tree can become stale
    ///         and inconsistent with child court values.
    function invariant_st_parentCourtReflectsChildStakes() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory jurorCourts = sortitionModule.getJurorCourtIDs(_jurors[i]);

            // The general court stake should be >= any child court stake
            (, , uint256 generalCourtStake, ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);

            for (uint256 j = 0; j < jurorCourts.length; j++) {
                if (jurorCourts[j] == GENERAL_COURT) continue;

                (, , uint256 childStake, ) = sortitionModule.getJurorBalance(_jurors[i], jurorCourts[j]);

                // The general court tree should reflect child court stakes
                // Since stakes propagate up, generalCourtStake >= any single child stake
                assertGe(generalCourtStake, childStake, "INV-ST1: general court stake < child court stake for juror");
            }
        }
    }

    /// @notice INV-ST2: The sum of all jurors' per-court stakes in GENERAL_COURT
    ///         should equal totalStaked (when no jurors exist outside our tracked set).
    function invariant_st_generalCourtSumEqTotalStaked() public view {
        uint256 sumGeneralCourt = 0;
        for (uint256 i = 0; i < _jurors.length; i++) {
            (, , uint256 stakedInCourt, ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);
            sumGeneralCourt += stakedInCourt;
        }

        // Our jurors' sum should be <= totalStaked
        // (Could be < if owner or other addresses also staked)
        assertLe(sumGeneralCourt, sortitionModule.totalStaked(), "INV-ST2: general court sum > totalStaked");
    }

    /// @notice INV-ST3: If a juror has 0 stake in a court, they should not appear
    ///         in that court's courtIDs list.
    function invariant_st_zeroStakeNotInCourtList() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory jurorCourts = sortitionModule.getJurorCourtIDs(_jurors[i]);

            for (uint256 j = 0; j < jurorCourts.length; j++) {
                (, , uint256 stakedInCourt, ) = sortitionModule.getJurorBalance(_jurors[i], jurorCourts[j]);
                assertGt(stakedInCourt, 0, "INV-ST3: juror in court list with 0 stake");
            }
        }
    }

    /// @notice INV-ST4: AUDIT FINDING — stakedPnk should equal sum of individual court stakes.
    ///         After penalty execution on one court, stakedPnk is reduced by the full penalty
    ///         but only the penalized court's tree value changes. Other court tree values
    ///         remain stale, causing sum(courtStakes) > stakedPnk.
    function invariant_st_stakedPnkEqSumOfCourtStakes() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            (uint256 totalStakedPnk, , , ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);
            uint96[] memory jurorCourts = sortitionModule.getJurorCourtIDs(_jurors[i]);

            uint256 sumCourtStakes = 0;
            for (uint256 j = 0; j < jurorCourts.length; j++) {
                (, , uint256 stakedInCourt, ) = sortitionModule.getJurorBalance(_jurors[i], jurorCourts[j]);
                sumCourtStakes += stakedInCourt;
            }

            assertEq(sumCourtStakes, totalStakedPnk, "INV-ST4: sum of court stakes != totalStakedPnk");
        }
    }

    /// @notice INV-ST5: The number of courts returned by getJurorCourtIDs matches
    ///         the nbCourts returned by getJurorBalance.
    function invariant_st_courtCountConsistency() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory jurorCourts = sortitionModule.getJurorCourtIDs(_jurors[i]);
            (, , , uint256 nbCourts) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);

            assertEq(jurorCourts.length, nbCourts, "INV-ST5: courtIDs.length != nbCourts");
        }
    }

    /// @notice INV-ST6: No duplicate court IDs in a juror's courtIDs array.
    function invariant_st_noDuplicateCourts() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory jurorCourts = sortitionModule.getJurorCourtIDs(_jurors[i]);

            for (uint256 j = 0; j < jurorCourts.length; j++) {
                for (uint256 k = j + 1; k < jurorCourts.length; k++) {
                    assertTrue(jurorCourts[j] != jurorCourts[k], "INV-ST6: duplicate court ID in juror's courtIDs");
                }
            }
        }
    }

    // =========================================================================
    // =                     NEW INVARIANTS (Batch 2)                         =
    // =========================================================================

    /// @notice INV-ST7: Vote count consistency — for every dispute round,
    ///         totalVoted in the dispute kit must be <= nbVoters (votes.length).
    function invariant_st_voteCountConsistency() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                // getRoundInfo(disputeID, roundID, choice=0) returns totalVoted and nbVoters
                (, , uint256 totalVoted, , uint256 nbVoters, ) = disputeKit.getRoundInfo(d, r, 0);
                assertLe(totalVoted, nbVoters, "INV-ST7: totalVoted > nbVoters in dispute kit");
            }
        }
    }

    /// @notice INV-ST8: Choice counts sum consistency — sum of counts for choices 0, 1, 2
    ///         must be <= totalVoted for every round.
    function invariant_st_choiceCountsSumLeqTotalVoted() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                (, , uint256 totalVoted, , , ) = disputeKit.getRoundInfo(d, r, 0);
                uint256 sumCounts = 0;
                // Check choices 0, 1, 2 (refuse to arbitrate + 2 standard choices)
                for (uint256 choice = 0; choice <= 2; choice++) {
                    (, , , , , uint256 choiceCount) = disputeKit.getRoundInfo(d, r, choice);
                    sumCounts += choiceCount;
                }
                assertLe(sumCounts, totalVoted, "INV-ST8: sum of choice counts > totalVoted");
            }
        }
    }

    /// @notice INV-ST9: No orphan disputes — every dispute's courtID must reference a valid court.
    function invariant_st_noOrphanDisputes() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        uint256 courtCount = core.getCourtCount();
        for (uint256 d = 0; d < numDisputes; d++) {
            (uint96 courtID, , , , ) = core.disputes(d);
            assertLt(uint256(courtID), courtCount, "INV-ST9: dispute references invalid courtID");
            assertGe(uint256(courtID), uint256(GENERAL_COURT), "INV-ST9: dispute courtID < GENERAL_COURT");
        }
    }

    /// @notice INV-ST10: Every round's disputeKitID must reference a valid dispute kit.
    function invariant_st_validDisputeKitInRounds() public view {
        uint256 numDisputes = handler.ghost_disputesCreated();
        for (uint256 d = 0; d < numDisputes; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                // disputeKitID should be a valid index (>= 1 since 0 is NULL_DISPUTE_KIT)
                assertGe(round.disputeKitID, 1, "INV-ST10: round references NULL_DISPUTE_KIT");
            }
        }
    }

    // =========================================================================
    // =                     CALL SUMMARY                                      =
    // =========================================================================

    function invariant_st_callSummary() public {
        emit log_named_uint("handler_setStake calls", handler.ghost_stakeCalls());
        emit log_named_uint("handler_draw calls", handler.ghost_drawCalls());
        emit log_named_uint("handler_execute calls", handler.ghost_executeCalls());
        emit log_named_uint("handler_delayedStakes calls", handler.ghost_delayedStakeCalls());
    }
}
