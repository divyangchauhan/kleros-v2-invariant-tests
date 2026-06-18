// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {DisputeKitClassic} from "@kleros-v2/src/arbitration/dispute-kits/DisputeKitClassic.sol";
import {PNK} from "@kleros-v2/src/token/PNK.sol";

/// @title JurorProxy
/// @notice Proxy contract that acts as a juror for Echidna tests.
///         Each instance holds PNK, approves core, and can stake/vote on behalf of the Echidna harness.
contract JurorProxy {
    KlerosCore public immutable core;
    DisputeKitClassic public immutable disputeKit;
    PNK public immutable pinakion;
    address public immutable harness;

    modifier onlyHarness() {
        require(msg.sender == harness, "only harness");
        _;
    }

    constructor(KlerosCore _core, DisputeKitClassic _disputeKit, PNK _pinakion) {
        core = _core;
        disputeKit = _disputeKit;
        pinakion = _pinakion;
        harness = msg.sender;
        // Approve core for max PNK
        _pinakion.approve(address(_core), type(uint256).max);
    }

    /// @notice Set stake in a court.
    function setStake(uint96 _courtID, uint256 _amount) external onlyHarness {
        core.setStake(_courtID, _amount);
    }

    /// @notice Cast a vote in a dispute.
    function castVote(
        uint256 _disputeID,
        uint256[] calldata _voteIDs,
        uint256 _choice,
        uint256 _salt,
        string calldata _justification
    ) external onlyHarness {
        disputeKit.castVote(_disputeID, _voteIDs, _choice, _salt, _justification);
    }
}
