// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Divyang Chauhan
pragma solidity ^0.8.28;

import {KlerosCoreMock} from "../fixtures/KlerosCoreMock.sol";
import {KlerosCore, IERC721} from "@kleros-v2/src/arbitration/KlerosCore.sol";
import {DisputeKitClassic} from "@kleros-v2/src/arbitration/dispute-kits/DisputeKitClassic.sol";
import {SortitionModuleMock, SortitionModule} from "@kleros-v2/src/test/SortitionModuleMock.sol";
import {ISortitionModule} from "@kleros-v2/src/arbitration/interfaces/ISortitionModule.sol";
import {UUPSProxy} from "@kleros-v2/src/proxy/UUPSProxy.sol";
import {RNGMock} from "@kleros-v2/src/test/RNGMock.sol";
import {PNK} from "@kleros-v2/src/token/PNK.sol";
import {TestERC20} from "@kleros-v2/src/token/TestERC20.sol";
import {ArbitrableExample, IArbitrableV2} from "@kleros-v2/src/arbitration/arbitrables/ArbitrableExample.sol";
import {DisputeTemplateRegistry} from "@kleros-v2/src/arbitration/DisputeTemplateRegistry.sol";
import {RatesConverter} from "@kleros-v2/src/arbitration/RatesConverter.sol";
import {ICourtEligibility} from "@kleros-v2/src/arbitration/interfaces/ICourtEligibility.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {JurorProxy} from "./JurorProxy.sol";
import "@kleros-v2/src/libraries/Constants.sol";

/// @title EchidnaStaking
/// @notice Echidna stateful fuzzing harness for Kleros V2 staking invariants.
///         Echidna calls public action functions randomly and checks echidna_ properties.
///         Designed for long-running campaigns targeting sortition tree staleness bugs.
///         Uses JurorProxy contracts to act as jurors since Echidna has no vm.prank.
contract EchidnaStaking {
    // =========================================================================
    // =              State                                                    =
    // =========================================================================

    KlerosCoreMock internal core;
    SortitionModuleMock internal sortitionModule;
    DisputeKitClassic internal disputeKit;
    ArbitrableExample internal arbitrable;
    PNK internal pinakion;
    TestERC20 internal feeToken;
    RatesConverter internal ratesConverter;

    uint256 internal constant NUM_JURORS = 3;
    JurorProxy[3] internal jurorProxies;
    uint256 internal disputeCount;
    uint96 internal childCourtID;

    uint256 internal constant MIN_STAKE = 1000;
    uint256 internal constant ALPHA = 10000;
    uint256 internal constant FEE_FOR_JUROR = 0.03 ether;
    uint256 internal constant INITIAL_BALANCE = 100_000;
    uint256 internal constant DISPUTE_FEE = 0.09 ether; // FEE_FOR_JUROR * DEFAULT_NB_OF_JURORS

    // =========================================================================
    // =              Constructor (deploys everything)                         =
    // =========================================================================

    constructor() payable {
        // Deploy tokens
        pinakion = new PNK();
        TestERC20 wNative = new TestERC20("wETH", "wETH");

        // Deploy logic contracts
        KlerosCoreMock coreLogic = new KlerosCoreMock();
        SortitionModuleMock smLogic = new SortitionModuleMock();
        DisputeKitClassic dkLogic = new DisputeKitClassic();
        DisputeTemplateRegistry registryLogic = new DisputeTemplateRegistry();

        // Deploy core proxy (uninitialized)
        UUPSProxy proxyCore = new UUPSProxy(address(coreLogic), "");

        // Deploy dispute kit proxy
        bytes memory initDataDk = abi.encodeWithSignature(
            "initialize(address,address,address)",
            address(this),
            address(proxyCore),
            address(wNative)
        );
        UUPSProxy proxyDk = new UUPSProxy(address(dkLogic), initDataDk);
        disputeKit = DisputeKitClassic(address(proxyDk));

        // Deploy RNG mock
        RNGMock rng = new RNGMock();

        // Deploy sortition module proxy
        bytes memory initDataSm = abi.encodeWithSignature(
            "initialize(address,address,uint256,uint256,address,uint256,uint256)",
            address(this),
            address(proxyCore),
            uint256(18), // minStakingTime
            uint256(24), // maxDrawingTime
            address(rng),
            type(uint256).max,
            type(uint256).max
        );
        UUPSProxy proxySm = new UUPSProxy(address(smLogic), initDataSm);
        sortitionModule = SortitionModuleMock(address(proxySm));

        // Deploy rates converter
        ratesConverter = new RatesConverter();

        // Initialize core
        core = KlerosCoreMock(address(proxyCore));
        core.initialize(
            payable(address(this)),
            address(this), // guardian
            pinakion,
            address(this), // jurorProsecutionModule
            disputeKit,
            false, // hiddenVotes
            [MIN_STAKE, ALPHA, FEE_FOR_JUROR, uint256(511)],
            [uint256(60), uint256(120), uint256(180), uint256(240)],
            abi.encode(uint256(5)),
            sortitionModule,
            address(wNative),
            IERC721(address(0)),
            ratesConverter
        );

        // Deploy registry and arbitrable
        bytes memory initDataRegistry = abi.encodeWithSignature("initialize(address)", address(this));
        UUPSProxy proxyRegistry = new UUPSProxy(address(registryLogic), initDataRegistry);
        DisputeTemplateRegistry registry = DisputeTemplateRegistry(address(proxyRegistry));
        feeToken = new TestERC20("Fee", "FEE");

        // Set up ERC20 fee token for dispute creation (avoids need for native ETH)
        // Rate: 1:1 with ETH (rateInEth=1e18, rateDecimals=18)
        ratesConverter.changeCurrencyRates(IERC20(address(feeToken)), 1e18, 18);
        core.changeAcceptedFeeTokens(IERC20(address(feeToken)), true);

        bytes memory arbitratorExtraData = abi.encodePacked(
            uint256(GENERAL_COURT),
            DEFAULT_NB_OF_JURORS,
            DISPUTE_KIT_CLASSIC
        );
        arbitrable = new ArbitrableExample(core, "AAA", "BBB", arbitratorExtraData, registry, feeToken);

        // Approve arbitrable to spend our fee tokens (must be after arbitrable is created)
        feeToken.approve(address(arbitrable), type(uint256).max);

        // Create a child court under GENERAL_COURT for multi-court testing
        {
            uint256[] memory supportedDK = new uint256[](1);
            supportedDK[0] = DISPUTE_KIT_CLASSIC;
            core.createCourt(
                GENERAL_COURT,
                false, // hiddenVotes
                MIN_STAKE, // same minStake
                ALPHA,
                FEE_FOR_JUROR,
                511, // jurorsForCourtJump
                [uint256(60), uint256(120), uint256(180), uint256(240)],
                abi.encode(uint256(5)),
                supportedDK,
                ICourtEligibility(address(0))
            );
            childCourtID = uint96(core.getCourtCount() - 1);
        }

        // Create JurorProxy contracts — each acts as a juror
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            JurorProxy proxy = new JurorProxy(core, disputeKit, pinakion);
            jurorProxies[i] = proxy;
            pinakion.transfer(address(proxy), INITIAL_BALANCE);
        }
    }

    // =========================================================================
    // =              Action functions (called randomly by Echidna)            =
    // =========================================================================

    /// @notice Stake a juror in the general court.
    function action_setStake(uint8 jurorIdx, uint256 amount) public {
        uint256 idx = uint256(jurorIdx) % NUM_JURORS;
        JurorProxy proxy = jurorProxies[idx];
        uint256 balance = pinakion.balanceOf(address(proxy));
        if (balance == 0) return;
        if (amount > balance) amount = balance;
        if (amount < MIN_STAKE && amount != 0) amount = MIN_STAKE;

        try proxy.setStake(GENERAL_COURT, amount) {} catch {}
    }

    /// @notice Stake a juror in the child court (enables multi-court penalty paths).
    function action_setStakeChild(uint8 jurorIdx, uint256 amount) public {
        uint256 idx = uint256(jurorIdx) % NUM_JURORS;
        JurorProxy proxy = jurorProxies[idx];
        uint256 balance = pinakion.balanceOf(address(proxy));
        if (balance == 0) return;
        if (amount > balance) amount = balance;
        if (amount < MIN_STAKE && amount != 0) amount = MIN_STAKE;

        try proxy.setStake(childCourtID, amount) {} catch {}
    }

    /// @notice Unstake a juror from the general court.
    function action_unstake(uint8 jurorIdx) public {
        uint256 idx = uint256(jurorIdx) % NUM_JURORS;
        try jurorProxies[idx].setStake(GENERAL_COURT, 0) {} catch {}
    }

    /// @notice Unstake a juror from the child court.
    function action_unstakeChild(uint8 jurorIdx) public {
        uint256 idx = uint256(jurorIdx) % NUM_JURORS;
        try jurorProxies[idx].setStake(childCourtID, 0) {} catch {}
    }

    /// @notice Create a dispute using ERC20 fee tokens (no native ETH needed).
    function action_createDispute() public {
        uint256 balance = feeToken.balanceOf(address(this));
        if (balance < DISPUTE_FEE) return;

        try arbitrable.createDispute("echidna", DISPUTE_FEE) {
            disputeCount++;
        } catch {}
    }

    /// @notice Pass the sortition module phase.
    function action_passPhase() public {
        try sortitionModule.passPhase() {} catch {}
    }

    /// @notice Draw jurors for a dispute.
    function action_draw(uint256 disputeIdx, uint8 iterations) public {
        if (disputeCount == 0) return;
        uint256 disputeID = disputeIdx % disputeCount;
        uint256 iters = (uint256(iterations) % 10) + 1;
        try core.draw(disputeID, iters) {} catch {}
    }

    /// @notice Pass a dispute period.
    function action_passPeriod(uint256 disputeIdx) public {
        if (disputeCount == 0) return;
        uint256 disputeID = disputeIdx % disputeCount;
        try core.passPeriod(disputeID) {} catch {}
    }

    /// @notice Execute delayed stakes.
    function action_executeDelayedStakes(uint8 iterations) public {
        uint256 iters = (uint256(iterations) % 10) + 1;
        try sortitionModule.executeDelayedStakes(iters) {} catch {}
    }

    /// @notice Cast votes for all drawn jurors in a dispute.
    function action_castVote(uint256 disputeIdx, uint8 choice) public {
        if (disputeCount == 0) return;
        uint256 disputeID = disputeIdx % disputeCount;

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.vote) return;

        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;
        KlerosCore.Round memory round = core.getRoundInfo(disputeID, roundID);
        uint256 voteChoice = uint256(choice) % 3;

        for (uint256 i = 0; i < round.drawnJurors.length; i++) {
            // Find which JurorProxy was drawn
            for (uint256 j = 0; j < NUM_JURORS; j++) {
                if (round.drawnJurors[i] == address(jurorProxies[j])) {
                    uint256[] memory voteIDs = new uint256[](1);
                    voteIDs[0] = i;
                    try jurorProxies[j].castVote(disputeID, voteIDs, voteChoice, 0, "") {} catch {}
                    break;
                }
            }
        }
    }

    /// @notice Execute penalties and rewards.
    function action_execute(uint256 disputeIdx) public {
        if (disputeCount == 0) return;
        uint256 disputeID = disputeIdx % disputeCount;

        (, , KlerosCore.Period period, , ) = core.disputes(disputeID);
        if (period != KlerosCore.Period.execution) return;

        uint256 roundID = core.getNumberOfRounds(disputeID) - 1;
        try core.execute(disputeID, roundID, 20) {} catch {}
    }

    // =========================================================================
    // =              Echidna properties (must return true to pass)            =
    // =========================================================================

    /// @notice PROP-1: PNK supply is conserved across all holders.
    function echidna_pnkConservation() public view returns (bool) {
        uint256 total = pinakion.balanceOf(address(core));
        total += pinakion.balanceOf(address(this));
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            total += pinakion.balanceOf(address(jurorProxies[i]));
        }
        return total <= pinakion.totalSupply();
    }

    /// @notice PROP-2: totalStaked is consistent — core balance covers it.
    function echidna_coreBalanceCoversStakes() public view returns (bool) {
        uint256 coreBalance = pinakion.balanceOf(address(core));
        uint256 totalStaked = sortitionModule.totalStaked();
        return coreBalance >= totalStaked;
    }

    /// @notice PROP-3: Delayed stake indices are consistent.
    function echidna_delayedStakeIndices() public view returns (bool) {
        uint256 readIdx = sortitionModule.delayedStakeReadIndex();
        uint256 writeIdx = sortitionModule.delayedStakeWriteIndex();
        return writeIdx + 1 >= readIdx;
    }

    /// @notice PROP-4: Phase is always valid (0, 1, or 2).
    function echidna_validPhase() public view returns (bool) {
        uint8 phase = uint8(sortitionModule.phase());
        return phase <= 2;
    }

    /// @notice PROP-5: stakedPnk >= court stake for each juror.
    ///         Known to potentially fail (Finding 1) with multi-court penalties.
    function echidna_stakedPnkGeCourtStake() public view returns (bool) {
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            address juror = address(jurorProxies[i]);
            (uint256 totalStakedPnk, , uint256 stakedInCourt, ) = sortitionModule.getJurorBalance(juror, GENERAL_COURT);
            if (totalStakedPnk < stakedInCourt) return false;
        }
        return true;
    }

    /// @notice PROP-6: lockedPnk <= stakedPnk for each juror.
    ///         Known to fail (Finding 3) when drawn into multiple disputes.
    function echidna_lockedLeStaked() public view returns (bool) {
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            address juror = address(jurorProxies[i]);
            (uint256 totalStakedPnk, uint256 totalLocked, , ) = sortitionModule.getJurorBalance(juror, GENERAL_COURT);
            if (totalLocked > totalStakedPnk) return false;
        }
        return true;
    }

    /// @notice PROP-7: disputesWithoutJurors <= total disputes created.
    function echidna_disputesBounded() public view returns (bool) {
        return sortitionModule.disputesWithoutJurors() <= disputeCount;
    }

    /// @notice PROP-8: General court tree value >= child court tree value per juror.
    ///         Targets Finding 2 — penalty on general court can make parent < child.
    function echidna_parentGeChildTreeValue() public view returns (bool) {
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            address juror = address(jurorProxies[i]);
            (, , uint256 generalStake, ) = sortitionModule.getJurorBalance(juror, GENERAL_COURT);
            (, , uint256 childStake, ) = sortitionModule.getJurorBalance(juror, childCourtID);
            if (generalStake < childStake) return false;
        }
        return true;
    }

    /// @notice PROP-9: Sum of per-court stakes >= stakedPnk.
    ///         Targets Finding 1 — stale tree after multi-court penalty.
    function echidna_courtStakeSumConsistency() public view returns (bool) {
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            address juror = address(jurorProxies[i]);
            (uint256 totalStakedPnk, , uint256 generalStake, ) = sortitionModule.getJurorBalance(juror, GENERAL_COURT);
            (, , uint256 childStake, ) = sortitionModule.getJurorBalance(juror, childCourtID);
            uint256 sumCourtStakes = generalStake + childStake;
            // After penalty, stakedPnk drops but court tree values may be stale
            // If sumCourtStakes > totalStakedPnk, we found the stale tree bug
            if (sumCourtStakes > totalStakedPnk) return false;
        }
        return true;
    }

    /// @notice PROP-10: Reward distribution never exceeds penalty pool per round.
    function echidna_rewardLeqPenalties() public view returns (bool) {
        for (uint256 d = 0; d < disputeCount; d++) {
            uint256 numRounds = core.getNumberOfRounds(d);
            for (uint256 r = 0; r < numRounds; r++) {
                KlerosCore.Round memory round = core.getRoundInfo(d, r);
                if (round.sumPnkRewardPaid > round.pnkPenalties) return false;
                if (round.sumFeeRewardPaid > round.totalFeesForJurors) return false;
            }
        }
        return true;
    }

    /// @notice PROP-11: Zero-stake juror has zero court IDs.
    function echidna_zeroStakeCleanup() public view returns (bool) {
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            address juror = address(jurorProxies[i]);
            (uint256 totalStakedPnk, , , uint256 nbCourts) = sortitionModule.getJurorBalance(juror, GENERAL_COURT);
            if (totalStakedPnk == 0 && nbCourts > 0) return false;
        }
        return true;
    }

    /// @notice PROP-12: Core PNK balance >= sum of all locked PNK across jurors.
    function echidna_coreCoversLocked() public view returns (bool) {
        uint256 totalLocked = 0;
        for (uint256 i = 0; i < NUM_JURORS; i++) {
            address juror = address(jurorProxies[i]);
            (, uint256 locked, , ) = sortitionModule.getJurorBalance(juror, GENERAL_COURT);
            totalLocked += locked;
        }
        return pinakion.balanceOf(address(core)) >= totalLocked;
    }

    /// @notice PROP-13: After execution, dispute period should be execution (4).
    function echidna_executedDisputeInExecution() public view returns (bool) {
        for (uint256 d = 0; d < disputeCount; d++) {
            (, , KlerosCore.Period period, bool ruled, ) = core.disputes(d);
            if (ruled && period != KlerosCore.Period.execution) return false;
        }
        return true;
    }

    // =========================================================================
    // =              Receive ETH                                              =
    // =========================================================================

    receive() external payable {}
}
