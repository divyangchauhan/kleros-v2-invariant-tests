// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {KlerosCoreMock} from "../../fixtures/KlerosCoreMock.sol";
import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {SortitionModuleMock, SortitionModule} from "@kleros-v2/src/test/SortitionModuleMock.sol";
import {ISortitionModule} from "@kleros-v2/src/arbitration/interfaces/ISortitionModule.sol";
import {DisputeKitClassic} from "@kleros-v2/src/arbitration/dispute-kits/DisputeKitClassic.sol";
import {ArbitrableExample} from "@kleros-v2/src/arbitration/arbitrables/ArbitrableExample.sol";
import {PNK} from "@kleros-v2/src/token/PNK.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title DisputeLifecycleHandler
/// @notice Foundry invariant handler focused on driving disputes through their full lifecycle
///         to test reward/penalty distribution, locked/unlocked PNK consistency, and
///         execution invariants.
contract DisputeLifecycleHandler is Test {
    // ************************************* //
    // *          State                    * //
    // ************************************* //

    KlerosCoreMock public core;
    SortitionModuleMock public sortitionModule;
    DisputeKitClassic public disputeKit;
    ArbitrableExample public arbitrable;
    PNK public pinakion;

    address public owner;
    address[] public jurors;

    // Ghost variables
    uint256 public ghost_disputesCreated;
    uint256 public ghost_disputesFullyExecuted;
    uint256 public ghost_rulingExecutions;
    uint256 public ghost_totalPenaltiesApplied;
    uint256 public ghost_totalRewardsDistributed;
    uint256 public ghost_appealCount;

    uint256 public constant FEE_FOR_JUROR = 0.03 ether;

    // Track which disputes have completed execution per round
    mapping(uint256 disputeID => mapping(uint256 roundID => bool)) public roundFullyExecuted;

    // ************************************* //
    // *          Constructor              * //
    // ************************************* //

    constructor(
        KlerosCoreMock _core,
        SortitionModuleMock _sortitionModule,
        DisputeKitClassic _disputeKit,
        ArbitrableExample _arbitrable,
        PNK _pinakion,
        address _owner,
        address[] memory _jurors
    ) {
        core = _core;
        sortitionModule = _sortitionModule;
        disputeKit = _disputeKit;
        arbitrable = _arbitrable;
        pinakion = _pinakion;
        owner = _owner;

        for (uint256 i = 0; i < _jurors.length; i++) {
            jurors.push(_jurors[i]);
        }
    }

    // ************************************* //
    // *         Handler Functions          * //
    // ************************************* //

    /// @notice Stake all jurors in the general court to ensure drawing is possible.
    function handler_ensureStakers(uint256 stakeAmount) external {
        stakeAmount = bound(stakeAmount, 1001, 50_000);
        for (uint256 i = 0; i < jurors.length; i++) {
            uint256 balance = pinakion.balanceOf(jurors[i]);
            if (balance < stakeAmount) continue;

            (uint256 currentStaked, , , ) = sortitionModule.getJurorBalance(jurors[i], GENERAL_COURT);
            if (currentStaked >= stakeAmount) continue;

            vm.prank(jurors[i]);
            try core.setStake(GENERAL_COURT, stakeAmount) {} catch {}
        }
    }

    /// @notice Create a new dispute.
    function handler_createDispute() external {
        uint256 cost = FEE_FOR_JUROR * DEFAULT_NB_OF_JURORS;
        vm.deal(address(this), cost);
        try arbitrable.createDispute{value: cost}("lifecycle-fuzz") {
            ghost_disputesCreated++;
        } catch {}
    }

    /// @notice Drive the sortition module through its phase cycle.
    function handler_advancePhases() external {
        vm.warp(block.timestamp + 60);
        try sortitionModule.passPhase() {} catch {}
        vm.warp(block.timestamp + 60);
        try sortitionModule.passPhase() {} catch {}
    }

    /// @notice Draw jurors for a random dispute.
    function handler_draw(uint256 disputeSeed) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        try core.draw(disputeID, 10) {} catch {}
    }

    /// @notice Advance time and pass the dispute period.
    function handler_advancePeriod(uint256 disputeSeed) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        vm.warp(block.timestamp + 300);
        try core.passPeriod(disputeID) {} catch {}
    }

    /// @notice Cast votes for all drawn jurors in a dispute.
    function handler_voteAll(uint256 disputeSeed, uint256 choice) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.vote) return;

        choice = bound(choice, 1, 2);

        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;
        KlerosCore.Round memory round = core.getRoundInfo(disputeID, roundID);

        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            address juror = round.drawnJurors[i];

            // Build vote IDs for this juror
            uint256[] memory voteIDs = new uint256[](1);
            voteIDs[0] = i;

            vm.prank(juror);
            try disputeKit.castVote(disputeID, voteIDs, choice, 0, "") {} catch {}
        }
    }

    /// @notice Cast split votes — some jurors vote 1, some vote 2.
    function handler_voteSplit(uint256 disputeSeed) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.vote) return;

        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;
        KlerosCore.Round memory round = core.getRoundInfo(disputeID, roundID);

        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            address juror = round.drawnJurors[i];
            uint256 choice = (i % 2 == 0) ? 1 : 2;

            uint256[] memory voteIDs = new uint256[](1);
            voteIDs[0] = i;

            vm.prank(juror);
            try disputeKit.castVote(disputeID, voteIDs, choice, 0, "") {} catch {}
        }
    }

    /// @notice Execute penalties/rewards for a dispute round.
    function handler_execute(uint256 disputeSeed, uint256 iterations) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;
        iterations = bound(iterations, 1, 30);

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.execution) return;

        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;

        try core.execute(disputeID, roundID, iterations) {
            ghost_disputesFullyExecuted++;
        } catch {}
    }

    /// @notice Execute the ruling for a dispute.
    function handler_executeRuling(uint256 disputeSeed) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        try core.executeRuling(disputeID) {
            ghost_rulingExecutions++;
        } catch {}
    }

    /// @notice Fund an appeal for a dispute.
    function handler_fundAppeal(uint256 disputeSeed, uint256 choice) external {
        if (ghost_disputesCreated == 0) return;
        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.appeal) return;

        choice = bound(choice, 0, 2);

        uint256 appealCost;
        try core.appealCost(disputeID) returns (uint256 cost) {
            appealCost = cost;
        } catch {
            return;
        }

        // Fund generously to cover both winner and loser multipliers
        uint256 fundAmount = appealCost * 3;
        vm.deal(address(this), fundAmount);

        try disputeKit.fundAppeal{value: fundAmount}(disputeID, choice) {
            ghost_appealCount++;
        } catch {}
    }

    /// @notice Warp time forward.
    function handler_warpTime(uint256 seconds_) external {
        seconds_ = bound(seconds_, 1, 600);
        vm.warp(block.timestamp + seconds_);
    }

    /// @notice Execute delayed stakes when in staking phase.
    function handler_executeDelayedStakes() external {
        try sortitionModule.executeDelayedStakes(10) {} catch {}
    }

    // ************************************* //
    // *         View Helpers              * //
    // ************************************* //

    function getJurorCount() external view returns (uint256) {
        return jurors.length;
    }

    function getJuror(uint256 _index) external view returns (address) {
        return jurors[_index];
    }

    receive() external payable {}
}
