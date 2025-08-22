// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";

import {Bridge} from "../../src/bridge/Bridge.sol";
import {IBridge} from "../../src/bridge/IBridge.sol";
import {IOracle} from "../../src/common/IOracle.sol";
import {IOracleConsumer} from "../../src/common/IOracleConsumer.sol";
import {Errors} from "../../src/bridge/Errors.sol";

import {TestERC20, MockOracleAdvanced, BridgeTestHelper} from "./utils/BridgeTestUtils.sol";

contract PausableToken is TestERC20, Pausable {
    constructor(
        string memory name,
        string memory symbol,
        uint8 decimals_,
        uint256 initialSupply
    ) TestERC20(name, symbol, decimals_, initialSupply) {}

    function transfer(
        address to,
        uint256 amount
    ) public override whenNotPaused returns (bool) {
        return super.transfer(to, amount);
    }

    function transferFrom(
        address from,
        address to,
        uint256 amount
    ) public override whenNotPaused returns (bool) {
        return super.transferFrom(from, to, amount);
    }

    function pause() external {
        _pause();
    }

    function unpause() external {
        _unpause();
    }
}

contract FeeToken is TestERC20 {
    uint256 public transferFee = 100;

    constructor(
        string memory name,
        string memory symbol,
        uint8 decimals_,
        uint256 initialSupply
    ) TestERC20(name, symbol, decimals_, initialSupply) {}

    function transfer(
        address to,
        uint256 amount
    ) public override returns (bool) {
        uint256 fee = (amount * transferFee) / 10000;
        _burn(msg.sender, fee);
        return super.transfer(to, amount - fee);
    }

    function transferFrom(
        address from,
        address to,
        uint256 amount
    ) public override returns (bool) {
        uint256 fee = (amount * transferFee) / 10000;
        _burn(from, fee);
        return super.transferFrom(from, to, amount - fee);
    }

    function setTransferFee(uint256 _fee) external {
        transferFee = _fee;
    }
}

contract SlowOracle is IOracle {
    struct DelayedRequest {
        address requester;
        bytes body;
        IOracleConsumer.ReqType reqType;
        uint256 timestamp;
        bool processed;
    }

    mapping(bytes32 => DelayedRequest) public delayedRequests;
    uint256 public delay = 1 hours;
    uint256 private nonce;

    function request(
        bytes calldata body,
        IOracleConsumer.ReqType reqType
    ) external returns (bytes32) {
        bytes32 reqId = keccak256(
            abi.encodePacked(block.timestamp, msg.sender, nonce++)
        );

        delayedRequests[reqId] = DelayedRequest({
            requester: msg.sender,
            body: body,
            reqType: reqType,
            timestamp: block.timestamp,
            processed: false
        });

        emit Request(reqId, reqType, msg.sender);
        return reqId;
    }

    function response(
        bytes32 reqId,
        address receiver,
        bool local,
        bytes calldata data
    ) external {
        DelayedRequest storage req = delayedRequests[reqId];
        require(!req.processed, "Already processed");
        require(block.timestamp >= req.timestamp + delay, "Too early");

        req.processed = true;
        IOracleConsumer(receiver).response(reqId, data);
        emit Response(reqId, receiver, local);
    }

    function setDelay(uint256 _delay) external {
        delay = _delay;
    }
}

contract BridgeIntegrationTest is TestFoundry {
    Bridge bridge;
    MockOracleAdvanced oracle;
    SlowOracle slowOracle;

    TestERC20 stablecoin;
    PausableToken pausableToken;
    FeeToken feeToken;
    TestERC20 localStable;
    TestERC20 localPausable;
    TestERC20 localFee;

    address owner;
    address alice;
    address bob;
    address charlie;
    address treasury;

    uint64 constant MAINNET = 1;
    uint64 constant ARBITRUM = 42161;
    uint64 constant OPTIMISM = 10;

    event TransferCompleted(
        address indexed user,
        uint256 amount,
        uint64 chainId
    );

    function setUp() public {
        owner = makeAddr("owner");
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        charlie = makeAddr("charlie");
        treasury = makeAddr("treasury");

        oracle = new MockOracleAdvanced();
        slowOracle = new SlowOracle();

        stablecoin = new TestERC20(
            "Stable Coin",
            "STABLE",
            18,
            10_000_000 ether
        );
        pausableToken = new PausableToken(
            "Pausable Token",
            "PAUSE",
            18,
            1_000_000 ether
        );
        feeToken = new FeeToken("Fee Token", "FEE", 18, 5_000_000 ether);

        localStable = new TestERC20(
            "Local Stable",
            "lSTABLE",
            18,
            10_000_000 ether
        );
        localPausable = new TestERC20(
            "Local Pausable",
            "lPAUSE",
            18,
            1_000_000 ether
        );
        localFee = new TestERC20("Local Fee", "lFEE", 18, 5_000_000 ether);

        Bridge bridgeImpl = new Bridge();
        bytes memory initData = abi.encodeWithSelector(
            Bridge.initialize.selector,
            oracle,
            owner
        );

        ERC1967Proxy proxy = new ERC1967Proxy(address(bridgeImpl), initData);
        bridge = Bridge(payable(address(proxy)));

        stablecoin.transfer(alice, 100_000 ether);
        pausableToken.transfer(bob, 50_000 ether);
        feeToken.transfer(charlie, 200_000 ether);

        localStable.transfer(address(bridge), 500_000 ether);
        localPausable.transfer(address(bridge), 200_000 ether);
        localFee.transfer(address(bridge), 1_000_000 ether);

        vm.startPrank(owner);
        bridge.allowToken(
            MAINNET,
            IERC20(address(stablecoin)),
            IERC20(address(localStable))
        );
        bridge.allowToken(
            ARBITRUM,
            IERC20(address(pausableToken)),
            IERC20(address(localPausable))
        );
        bridge.allowToken(
            OPTIMISM,
            IERC20(address(feeToken)),
            IERC20(address(localFee))
        );
        vm.stopPrank();
    }

    function test_realWorldScenario_stablecoinTransfer() public {
        uint256 transferAmount = 10_000 ether;

        vm.startPrank(alice);
        stablecoin.approve(address(bridge), transferAmount);

        vm.expectEmit(true, true, true, true);
        emit IBridge.Sent(
            address(stablecoin),
            alice,
            bob,
            transferAmount,
            ARBITRUM
        );

        bridge.transferTo(address(stablecoin), transferAmount, bob, ARBITRUM);
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(stablecoin),
            bob,
            transferAmount,
            address(bridge),
            MAINNET,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localStable.balanceOf(bob), transferAmount);
        assertEq(stablecoin.balanceOf(alice), 90_000 ether);
    }

    function test_pausableToken_transferWhilePaused() public {
        uint256 transferAmount = 5_000 ether;

        pausableToken.pause();

        vm.startPrank(bob);
        vm.expectRevert();
        pausableToken.transfer(address(bridge), transferAmount);
        vm.stopPrank();
    }

    function test_pausableToken_transferAfterUnpause() public {
        uint256 transferAmount = 5_000 ether;

        pausableToken.pause();
        pausableToken.unpause();

        vm.startPrank(bob);
        pausableToken.approve(address(bridge), transferAmount);
        bridge.transferTo(
            address(pausableToken),
            transferAmount,
            alice,
            MAINNET
        );
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(pausableToken),
            alice,
            transferAmount,
            address(bridge),
            ARBITRUM,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localPausable.balanceOf(alice), transferAmount);
    }

    function test_feeToken_transferWithFee() public {
        uint256 transferAmount = 10_000 ether;

        vm.startPrank(charlie);
        feeToken.approve(address(bridge), transferAmount);

        uint256 balanceBefore = feeToken.balanceOf(charlie);
        uint256 bridgeBalanceBefore = feeToken.balanceOf(address(bridge));

        bridge.transferTo(address(feeToken), transferAmount, alice, MAINNET);

        uint256 actualTransferred = feeToken.balanceOf(address(bridge)) -
            bridgeBalanceBefore;
        assertEq(feeToken.balanceOf(charlie), balanceBefore - transferAmount);
        assertTrue(actualTransferred < transferAmount);
        vm.stopPrank();
    }

    function test_slowOracle_delayedResponse() public {
        vm.prank(owner);
        bridge.setOracle(slowOracle);

        uint256 transferAmount = 1_000 ether;

        vm.startPrank(alice);
        stablecoin.approve(address(bridge), transferAmount);
        bridge.transferTo(address(stablecoin), transferAmount, bob, ARBITRUM);
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(stablecoin),
            bob,
            transferAmount,
            address(bridge),
            MAINNET,
            uint64(block.chainid)
        );

        vm.expectRevert("Too early");
        slowOracle.response(bytes32(0), address(bridge), true, transferData);

        vm.warp(block.timestamp + 1 hours);

        slowOracle.response(bytes32(0), address(bridge), true, transferData);
        assertEq(localStable.balanceOf(bob), transferAmount);
    }

    function test_multiUserConcurrentTransfers() public {
        uint256 aliceAmount = 5_000 ether;
        uint256 bobAmount = 3_000 ether;
        uint256 charlieAmount = 8_000 ether;

        vm.startPrank(alice);
        stablecoin.approve(address(bridge), aliceAmount);
        bridge.transferTo(address(stablecoin), aliceAmount, treasury, OPTIMISM);
        vm.stopPrank();

        vm.startPrank(bob);
        pausableToken.approve(address(bridge), bobAmount);
        bridge.transferTo(address(pausableToken), bobAmount, treasury, MAINNET);
        vm.stopPrank();

        vm.startPrank(charlie);
        feeToken.approve(address(bridge), charlieAmount);
        bridge.transferTo(address(feeToken), charlieAmount, treasury, ARBITRUM);
        vm.stopPrank();

        bytes memory aliceTransfer = BridgeTestHelper.createAndEncodeTransfer(
            address(stablecoin),
            treasury,
            aliceAmount,
            address(bridge),
            MAINNET,
            uint64(block.chainid)
        );
        bytes memory bobTransfer = BridgeTestHelper.createAndEncodeTransfer(
            address(pausableToken),
            treasury,
            bobAmount,
            address(bridge),
            ARBITRUM,
            uint64(block.chainid)
        );
        bytes memory charlieTransfer = BridgeTestHelper.createAndEncodeTransfer(
            address(feeToken),
            treasury,
            charlieAmount,
            address(bridge),
            OPTIMISM,
            uint64(block.chainid)
        );

        vm.startPrank(address(oracle));
        bridge.response(bytes32(uint256(1)), aliceTransfer);
        bridge.response(bytes32(uint256(2)), bobTransfer);
        bridge.response(bytes32(uint256(3)), charlieTransfer);
        vm.stopPrank();

        assertEq(localStable.balanceOf(treasury), aliceAmount);
        assertEq(localPausable.balanceOf(treasury), bobAmount);
        assertEq(localFee.balanceOf(treasury), charlieAmount);
    }

    function test_emergencyScenario_oracleFailover() public {
        uint256 transferAmount = 2_000 ether;

        vm.startPrank(alice);
        stablecoin.approve(address(bridge), transferAmount);
        bridge.transferTo(address(stablecoin), transferAmount, bob, ARBITRUM);
        vm.stopPrank();

        MockOracleAdvanced newOracle = new MockOracleAdvanced();

        vm.prank(owner);
        bridge.setOracle(newOracle);

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(stablecoin),
            bob,
            transferAmount,
            address(bridge),
            MAINNET,
            uint64(block.chainid)
        );

        vm.prank(address(newOracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localStable.balanceOf(bob), transferAmount);
    }

    function test_highVolumeDay_simulation() public {
        uint256 numTransactions = 100;
        uint256 baseAmount = 100 ether;

        address[] memory users = new address[](numTransactions);
        for (uint i = 0; i < numTransactions; i++) {
            users[i] = makeAddr(string(abi.encodePacked("user", i)));
            stablecoin.mint(users[i], baseAmount * 2);
        }

        uint256 totalVolume = 0;

        for (uint i = 0; i < numTransactions; i++) {
            uint256 amount = baseAmount + (i * 1 ether);
            totalVolume += amount;

            vm.startPrank(users[i]);
            stablecoin.approve(address(bridge), amount);
            bridge.transferTo(address(stablecoin), amount, users[i], ARBITRUM);
            vm.stopPrank();

            bytes memory transferData = BridgeTestHelper
                .createAndEncodeTransfer(
                    address(stablecoin),
                    users[i],
                    amount,
                    address(bridge),
                    MAINNET,
                    uint64(block.chainid)
                );

            vm.prank(address(oracle));
            bridge.response(bytes32(uint256(i)), transferData);

            assertEq(localStable.balanceOf(users[i]), amount);
        }

        console.log("Total volume processed:", totalVolume);
        console.log("Number of transactions:", numTransactions);
    }

    function test_crossChain_roundTrip() public {
        uint256 amount = 1_000 ether;

        vm.startPrank(alice);
        stablecoin.approve(address(bridge), amount);
        bridge.transferTo(address(stablecoin), amount, alice, ARBITRUM);
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(stablecoin),
            alice,
            amount,
            address(bridge),
            MAINNET,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localStable.balanceOf(alice), amount);

        vm.startPrank(alice);
        localStable.approve(address(bridge), amount);
        bridge.transferTo(address(localStable), amount, alice, MAINNET);
        vm.stopPrank();
    }

    function test_tokenMigration_scenario() public {
        TestERC20 oldToken = new TestERC20(
            "Old Token",
            "OLD",
            18,
            1_000_000 ether
        );
        TestERC20 newToken = new TestERC20(
            "New Token",
            "NEW",
            18,
            1_000_000 ether
        );

        oldToken.transfer(alice, 10_000 ether);
        newToken.transfer(address(bridge), 50_000 ether);

        vm.prank(owner);
        bridge.allowToken(
            MAINNET,
            IERC20(address(oldToken)),
            IERC20(address(newToken))
        );

        uint256 migrationAmount = 5_000 ether;

        vm.startPrank(alice);
        oldToken.approve(address(bridge), migrationAmount);
        bridge.transferTo(address(oldToken), migrationAmount, alice, ARBITRUM);
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(oldToken),
            alice,
            migrationAmount,
            address(bridge),
            MAINNET,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(newToken.balanceOf(alice), migrationAmount);
        assertEq(oldToken.balanceOf(alice), 5_000 ether);
    }
}
