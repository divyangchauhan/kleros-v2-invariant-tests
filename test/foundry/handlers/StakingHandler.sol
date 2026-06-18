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

/// @title StakingHandler
/// @notice Foundry invariant handler that randomly calls staking, dispute creation, drawing,
///         voting, execution, and phase transitions to fuzz the staking system.
contract StakingHandler is Test {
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
    uint96[] public courtIDs;

    // Ghost variables for tracking invariants
    uint256 public ghost_stakeCalls;
    uint256 public ghost_drawCalls;
    uint256 public ghost_executeCalls;
    uint256 public ghost_disputesCreated;
    uint256 public ghost_delayedStakeCalls;
    uint256 public ghost_phasePassCalls;
    uint256 public ghost_voteCalls;

    uint256 public constant FEE_FOR_JUROR = 0.03 ether;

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
        address[] memory _jurors,
        uint96[] memory _courtIDs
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
        for (uint256 i = 0; i < _courtIDs.length; i++) {
            courtIDs.push(_courtIDs[i]);
        }
    }

    // ************************************* //
    // *         Handler Functions          * //
    // ************************************* //

    /// @notice Randomly stake a juror in a court with a bounded amount.
    function handler_setStake(uint256 jurorSeed, uint256 courtSeed, uint256 amount) external {
        address juror = jurors[jurorSeed % jurors.length];
        uint96 courtID = courtIDs[courtSeed % courtIDs.length];
        uint256 balance = pinakion.balanceOf(juror);
        amount = bound(amount, 0, balance);

        vm.prank(juror);
        try core.setStake(courtID, amount) {
            ghost_stakeCalls++;
        } catch {
            // Expected failures (e.g., minStake, maxPaths) are fine
        }
    }

    /// @notice Create a dispute to trigger phase transitions and drawing needs.
    function handler_createDispute() external {
        uint256 arbitrationCost = FEE_FOR_JUROR * DEFAULT_NB_OF_JURORS;
        vm.deal(address(this), arbitrationCost);
        try arbitrable.createDispute{value: arbitrationCost}("fuzz-action") {
            ghost_disputesCreated++;
        } catch {
            // May fail if no stakers or insufficient fee
        }
    }

    /// @notice Advance the sortition module phase (staking → generating → drawing → staking).
    function handler_passPhase() external {
        try sortitionModule.passPhase() {
            ghost_phasePassCalls++;
        } catch {
            // Expected if conditions not met (e.g., no disputes, time not elapsed)
        }
    }

    /// @notice Warp time forward to allow phase and period transitions.
    function handler_warpTime(uint256 seconds_) external {
        seconds_ = bound(seconds_, 1, 300);
        vm.warp(block.timestamp + seconds_);
    }

    /// @notice Draw jurors for a dispute.
    function handler_draw(uint256 disputeSeed, uint256 iterations) external {
        if (ghost_disputesCreated == 0) return;

        uint256 disputeID = disputeSeed % ghost_disputesCreated;
        iterations = bound(iterations, 1, 10);

        try core.draw(disputeID, iterations) {
            ghost_drawCalls++;
        } catch {
            // May fail if not in evidence period or drawing phase
        }
    }

    /// @notice Pass the dispute period forward.
    function handler_passPeriod(uint256 disputeSeed) external {
        if (ghost_disputesCreated == 0) return;

        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        try core.passPeriod(disputeID) {} catch {
            // May fail if period conditions not met
        }
    }

    /// @notice Cast a vote for a drawn juror in a dispute.
    function handler_castVote(uint256 disputeSeed, uint256 jurorSeed, uint256 choice) external {
        if (ghost_disputesCreated == 0) return;

        uint256 disputeID = disputeSeed % ghost_disputesCreated;

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.vote) return;

        address juror = jurors[jurorSeed % jurors.length];
        choice = bound(choice, 0, 2);

        // Find vote IDs belonging to this juror
        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;
        KlerosCore.Round memory round = core.getRoundInfo(disputeID, roundID);
        uint256[] memory voteIDs = new uint256[](round.drawnJurors.length);
        uint256 count = 0;

        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            if (round.drawnJurors[i] == juror) {
                voteIDs[count] = i;
                count++;
            }
        }

        if (count == 0) return;

        uint256[] memory finalVoteIDs = new uint256[](count);
        for (uint256 i = 0; i < count; i++) {
            finalVoteIDs[i] = voteIDs[i];
        }

        vm.prank(juror);
        try disputeKit.castVote(disputeID, finalVoteIDs, choice, 0, "") {
            ghost_voteCalls++;
        } catch {}
    }

    /// @notice Execute penalties and rewards for a dispute round.
    function handler_execute(uint256 disputeSeed, uint256 iterations) external {
        if (ghost_disputesCreated == 0) return;

        uint256 disputeID = disputeSeed % ghost_disputesCreated;
        iterations = bound(iterations, 1, 20);

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.execution) return;

        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;

        try core.execute(disputeID, roundID, iterations) {
            ghost_executeCalls++;
        } catch {
            // May fail if already fully executed
        }
    }

    /// @notice Execute delayed stakes.
    function handler_executeDelayedStakes(uint256 iterations) external {
        iterations = bound(iterations, 1, 10);

        try sortitionModule.executeDelayedStakes(iterations) {
            ghost_delayedStakeCalls++;
        } catch {
            // May fail if not in staking phase or no delayed stakes
        }
    }

    /// @notice Withdraw leftover PNK for a juror.
    function handler_withdrawLeftoverPNK(uint256 jurorSeed) external {
        address juror = jurors[jurorSeed % jurors.length];

        try sortitionModule.withdrawLeftoverPNK(juror) {} catch {
            // May fail if not eligible
        }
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

    function getCourtIDCount() external view returns (uint256) {
        return courtIDs.length;
    }

    function getCourtID(uint256 _index) external view returns (uint96) {
        return courtIDs[_index];
    }
}
