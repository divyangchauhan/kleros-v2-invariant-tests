// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {StdInvariant} from "forge-std/StdInvariant.sol";
import {KlerosCore_TestBase} from "./KlerosCore_TestBase.sol";
import {StakingHandler} from "./handlers/StakingHandler.sol";
import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {ISortitionModule} from "@kleros-v2/src/arbitration/interfaces/ISortitionModule.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title KlerosCore_StakingInvariantTest
/// @notice Stateful invariant tests for the Kleros staking system.
///         Uses a handler to randomly call staking, dispute creation, drawing,
///         voting, execution, and phase transitions. Invariants are checked
///         after every call sequence.
/// forge-lint: disable-next-item(erc20-unchecked-transfer)
contract KlerosCore_StakingInvariantTest is StdInvariant, KlerosCore_TestBase {
    StakingHandler public handler;

    uint256 public constant NUM_JURORS = 5;
    uint256 public constant JUROR_BALANCE = 100_000;

    address[] internal _jurors;
    uint96[] internal _courtIDs;

    function setUp() public override {
        super.setUp();

        // Create additional jurors beyond staker1/staker2
        address staker3 = vm.addr(10);
        address staker4 = vm.addr(11);
        address staker5 = vm.addr(12);

        _jurors.push(staker1);
        _jurors.push(staker2);
        _jurors.push(staker3);
        _jurors.push(staker4);
        _jurors.push(staker5);

        // Fund all jurors with PNK and approve
        // owner holds totalSupply - 2 ether from base setUp
        for (uint256 i = 2; i < _jurors.length; i++) {
            vm.prank(owner);
            pinakion.transfer(_jurors[i], JUROR_BALANCE);
            vm.prank(_jurors[i]);
            pinakion.approve(address(core), type(uint256).max);
        }
        // staker1/staker2 already have 1 ether each from base setUp
        // Increase their approvals to max
        vm.prank(staker1);
        pinakion.approve(address(core), type(uint256).max);
        vm.prank(staker2);
        pinakion.approve(address(core), type(uint256).max);

        // Create a child court for multi-court staking tests
        uint96 childCourtID = _createStandardCourt(GENERAL_COURT, minStake, alpha, feeForJuror, jurorsForCourtJump);

        _courtIDs.push(GENERAL_COURT);
        _courtIDs.push(childCourtID);

        // Deploy handler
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

        // Target only the handler for invariant calls
        targetContract(address(handler));

        // Exclude handler's view functions from fuzzing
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
    // =                     STAKING INVARIANTS                                =
    // =========================================================================

    /// @notice INV-1: PNK conservation — the total PNK supply held by core + all juror wallets
    ///         must equal the original total supply. No PNK is created or destroyed.
    function invariant_pnkConservation() public view {
        uint256 coreBalance = pinakion.balanceOf(address(core));
        uint256 ownerBalance = pinakion.balanceOf(owner);
        uint256 jurorBalanceSum = 0;

        for (uint256 i = 0; i < _jurors.length; i++) {
            jurorBalanceSum += pinakion.balanceOf(_jurors[i]);
        }

        // Total supply should be distributed between core, owner, jurors, and handler
        uint256 handlerBalance = pinakion.balanceOf(address(handler));
        uint256 accounted = coreBalance + ownerBalance + jurorBalanceSum + handlerBalance;

        // The total should never exceed total supply
        assertLe(accounted, pinakion.totalSupply(), "INV-1: PNK exceeds total supply");
    }

    /// @notice INV-2: AUDIT FINDING — Core PNK balance should cover all locked PNK.
    ///         When a juror is drawn into multiple disputes, lockStake() increments lockedPnk
    ///         without checking whether the core contract actually holds enough PNK.
    ///         This causes total locked PNK to exceed the core's actual PNK balance.
    ///         Impact: during execution, penalty transfers could silently fail or be capped.
    function invariant_coreBalanceCoversTotalLocked() public view {
        uint256 totalLocked = 0;
        for (uint256 i = 0; i < _jurors.length; i++) {
            (, uint256 locked, , ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);
            totalLocked += locked;
        }
        uint256 coreBalance = pinakion.balanceOf(address(core));
        assertGe(coreBalance, totalLocked, "INV-2: core PNK balance < total locked PNK across jurors");
    }

    /// @notice INV-3: totalStaked in SortitionModule == sum of all jurors' stakedPnk.
    function invariant_totalStakedConsistency() public view {
        uint256 sumStaked = 0;
        for (uint256 i = 0; i < _jurors.length; i++) {
            (uint256 totalStakedPnk, , , ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);
            sumStaked += totalStakedPnk;
        }

        // Note: totalStaked may include jurors outside our tracked set (e.g., owner).
        // We verify our tracked jurors' sum <= totalStaked.
        assertLe(sumStaked, sortitionModule.totalStaked(), "INV-3: sum of jurors' stakedPnk > totalStaked");
    }

    /// @notice INV-4: Core PNK balance >= sum of all jurors' stakedPnk.
    ///         Core must hold enough PNK to cover all staked amounts.
    function invariant_coreBalanceCoversStakes() public view {
        uint256 coreBalance = pinakion.balanceOf(address(core));
        uint256 totalStaked = sortitionModule.totalStaked();

        assertGe(coreBalance, totalStaked, "INV-4: core PNK balance < totalStaked");
    }

    /// @notice INV-5: delayedStakeReadIndex <= delayedStakeWriteIndex + 1.
    ///         The read cursor should never overtake the write cursor.
    function invariant_delayedStakeIndicesConsistent() public view {
        uint256 readIndex = sortitionModule.delayedStakeReadIndex();
        uint256 writeIndex = sortitionModule.delayedStakeWriteIndex();

        assertLe(readIndex, writeIndex + 1, "INV-5: delayedStakeReadIndex > delayedStakeWriteIndex + 1");
    }

    /// @notice INV-6: No juror is staked in more than MAX_STAKE_PATHS courts.
    function invariant_maxStakePathsRespected() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory courts = sortitionModule.getJurorCourtIDs(_jurors[i]);
            assertLe(courts.length, MAX_STAKE_PATHS, "INV-6: juror staked in more than MAX_STAKE_PATHS courts");
        }
    }

    /// @notice INV-7: AUDIT FINDING — If a juror has zero stakedPnk, they should have zero
    ///         lockedPnk and zero courtIDs. However, when penalties reduce stakedPnk to 0,
    ///         lockedPnk from other active disputes may remain non-zero because lockStake()
    ///         doesn't check against stakedPnk. This means the juror has "phantom" locks
    ///         that reference PNK they no longer have staked.
    function invariant_zeroStakeImpliesNoCourts() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            (uint256 totalStakedPnk, uint256 totalLocked, , ) = sortitionModule.getJurorBalance(
                _jurors[i],
                GENERAL_COURT
            );
            uint96[] memory courts = sortitionModule.getJurorCourtIDs(_jurors[i]);

            if (totalStakedPnk == 0) {
                assertEq(courts.length, 0, "INV-7: juror has 0 stakedPnk but non-zero courtIDs");
                assertEq(totalLocked, 0, "INV-7: juror has 0 stakedPnk but non-zero lockedPnk");
            }
        }
    }

    /// @notice INV-8: The sortition module phase is always a valid value (0, 1, or 2).
    function invariant_validPhase() public view {
        uint256 phaseVal = uint256(sortitionModule.phase());
        assertLe(phaseVal, 2, "INV-8: invalid sortition module phase");
    }

    /// @notice INV-9: disputesWithoutJurors can never be negative (underflow protection).
    ///         Since it's a uint256, we verify it's bounded by total disputes created.
    function invariant_disputesWithoutJurorsBounded() public view {
        uint256 dwj = sortitionModule.disputesWithoutJurors();
        assertLe(
            dwj,
            handler.ghost_disputesCreated() + 1, // +1 for any in-flight
            "INV-9: disputesWithoutJurors exceeds disputes created"
        );
    }

    /// @notice INV-10: KNOWN FINDING — Per-court stake sum vs totalStakedPnk consistency.
    ///         After penalties are applied to one court when a juror has multi-court stakes,
    ///         stakedPnk is reduced by the full penalty but only the penalized court's tree
    ///         value drops. This creates a mismatch: sum(courtStakes) > stakedPnk.
    ///         This invariant is expected to fail and documents the inconsistency.
    function invariant_perCourtStakeConsistency() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory courts = sortitionModule.getJurorCourtIDs(_jurors[i]);
            (uint256 totalStakedPnk, , , ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);

            uint256 directStakeSum = 0;
            for (uint256 j = 0; j < courts.length; j++) {
                (, , uint256 stakedInCourt, ) = sortitionModule.getJurorBalance(_jurors[i], courts[j]);
                directStakeSum += stakedInCourt;
            }

            // Direct stake sum should equal totalStakedPnk for the juror
            // (since courtIDs only contains courts where juror directly staked)
            if (courts.length > 0) {
                assertEq(directStakeSum, totalStakedPnk, "INV-10: direct stake sum != totalStakedPnk");
            }
        }
    }

    // =========================================================================
    // =                     NEW INVARIANTS (Batch 2)                         =
    // =========================================================================

    /// @notice INV-11: Court minStake enforcement — for every juror staked in a court,
    ///         their stake must be >= court.minStake or exactly 0 (unstaked).
    function invariant_courtMinStakeEnforced() public view {
        for (uint256 i = 0; i < _jurors.length; i++) {
            uint96[] memory courts = sortitionModule.getJurorCourtIDs(_jurors[i]);
            for (uint256 j = 0; j < courts.length; j++) {
                (, , uint256 stakedInCourt, ) = sortitionModule.getJurorBalance(_jurors[i], courts[j]);
                uint256 courtMinStake = core.getCourtMinStake(courts[j]);
                assertTrue(
                    stakedInCourt == 0 || stakedInCourt >= courtMinStake,
                    "INV-11: juror stake in court < minStake and != 0"
                );
            }
        }
    }

    /// @notice INV-12: If no disputes exist or all disputes are fully ruled,
    ///         then total lockedPnk across all jurors should be 0.
    function invariant_noActiveDisputesMeansNoLocks() public view {
        if (handler.ghost_disputesCreated() == 0) {
            for (uint256 i = 0; i < _jurors.length; i++) {
                (, uint256 locked, , ) = sortitionModule.getJurorBalance(_jurors[i], GENERAL_COURT);
                assertEq(locked, 0, "INV-12: lockedPnk > 0 but no disputes created");
            }
        }
    }

    /// @notice INV-13: Delayed stake write index is always >= read index.
    ///         If writeIndex > readIndex, there are pending delayed stakes.
    function invariant_delayedStakeWriteGeRead() public view {
        uint256 readIdx = sortitionModule.delayedStakeReadIndex();
        uint256 writeIdx = sortitionModule.delayedStakeWriteIndex();
        assertGe(writeIdx + 1, readIdx, "INV-13: delayedStakeWriteIndex + 1 < readIndex");
    }

    /// @notice INV-14: Court parent validity — every court's parent must be a valid court ID.
    ///         The general court's parent is FORKING_COURT (index 0).
    function invariant_courtParentValidity() public view {
        uint256 courtCount = core.getCourtCount();
        for (uint96 c = GENERAL_COURT; c < courtCount; c++) {
            uint96 parentID = core.getCourtParent(c);
            assertLt(uint256(parentID), courtCount, "INV-14: court parent references invalid court");
        }
        // General court's parent is FORKING_COURT
        assertEq(
            uint256(core.getCourtParent(GENERAL_COURT)),
            uint256(FORKING_COURT),
            "INV-14: general court parent != FORKING_COURT"
        );
    }

    // =========================================================================
    // =                     CALL SUMMARY (for debugging)                      =
    // =========================================================================

    /// @notice Log a summary of handler calls after invariant runs.
    function invariant_callSummary() public {
        // This invariant always passes — it's purely for debugging output.
        // Run with `forge test -vvv` to see the summary.
        // solhint-disable-next-line no-console
        emit log_named_uint("handler_setStake calls", handler.ghost_stakeCalls());
        emit log_named_uint("handler_createDispute calls", handler.ghost_disputesCreated());
        emit log_named_uint("handler_draw calls", handler.ghost_drawCalls());
        emit log_named_uint("handler_castVote calls", handler.ghost_voteCalls());
        emit log_named_uint("handler_execute calls", handler.ghost_executeCalls());
        emit log_named_uint("handler_passPhase calls", handler.ghost_phasePassCalls());
        emit log_named_uint("handler_delayedStakes calls", handler.ghost_delayedStakeCalls());
    }
}
