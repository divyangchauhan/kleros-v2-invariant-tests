// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan

pragma solidity ^0.8.28;

import {KlerosCore} from "@kleros-v2/src/arbitration/KlerosCore.sol";

/// @title KlerosCoreMock
/// KlerosCore with view functions to use in Foundry tests.
contract KlerosCoreMock is KlerosCore {
    function getCourtChildren(uint256 _courtId) external view returns (uint256[] memory children) {
        children = courts[_courtId].children;
    }

    function extraDataToCourtIDMinJurorsDisputeKit(
        bytes memory _extraData
    ) external view returns (uint96 courtID, uint256 minJurors, uint256 disputeKitID) {
        (courtID, minJurors, disputeKitID) = _extraDataToCourtIDMinJurorsDisputeKit(_extraData);
    }

    function getCourtCount() external view returns (uint256) {
        return courts.length;
    }

    function getDisputeCount() external view returns (uint256) {
        return disputes.length;
    }

    function getCourtMinStake(uint96 _courtID) external view returns (uint256) {
        return courts[_courtID].minStake;
    }

    function getCourtAlpha(uint96 _courtID) external view returns (uint256) {
        return courts[_courtID].alpha;
    }

    function getCourtParent(uint96 _courtID) external view returns (uint96) {
        return courts[_courtID].parent;
    }
}
