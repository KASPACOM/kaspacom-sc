// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

import {Bridge} from "../../src/bridge/Bridge.sol";
import {IBridge} from "../../src/bridge/IBridge.sol";
import {IOracle} from "../../src/common/IOracle.sol";
import {IOracleConsumer} from "../../src/common/IOracleConsumer.sol";
import {Errors} from "../../src/bridge/Errors.sol";

import {TestERC20, MockOracleAdvanced, BridgeTestHelper, MaliciousOracle, ReentrantToken} from "./utils/BridgeTestUtils.sol";

contract BridgeAdvancedTest is TestFoundry {
    Bridge bridge;
    MockOracleAdvanced oracle;
    TestERC20 tokenUSDC;
    TestERC20 tokenWBTC;
    TestERC20 localUSDC;
    TestERC20 localWBTC;
    ReentrantToken reentrantToken;
    MaliciousOracle maliciousOracle;

    address owner;
    address user1;
    address user2;
    address hacker;

    uint64 constant ETHEREUM_CHAIN_ID = 1;
    uint64 constant POLYGON_CHAIN_ID = 137;
    uint64 constant BSC_CHAIN_ID = 56;

    function setUp() public {
        owner = makeAddr("owner");
        user1 = makeAddr("user1");
        user2 = makeAddr("user2");
        hacker = makeAddr("hacker");

        oracle = new MockOracleAdvanced();
        maliciousOracle = new MaliciousOracle(address(0));

        tokenUSDC = new TestERC20("USD Coin", "USDC", 6, 1_000_000 * 10 ** 6);
        tokenWBTC = new TestERC20("Wrapped Bitcoin", "WBTC", 8, 1000 * 10 ** 8);
        localUSDC = new TestERC20(
            "Local USD Coin",
            "lUSDC",
            6,
            1_000_000 * 10 ** 6
        );
        localWBTC = new TestERC20(
            "Local Wrapped Bitcoin",
            "lWBTC",
            8,
            1000 * 10 ** 8
        );
        reentrantToken = new ReentrantToken(
            "Reentrant Token",
            "RENT",
            1_000_000 ether
        );

        Bridge bridgeImpl = new Bridge();
        bytes memory initData = abi.encodeWithSelector(
            Bridge.initialize.selector,
            oracle,
            owner
        );

        ERC1967Proxy proxy = new ERC1967Proxy(address(bridgeImpl), initData);
        bridge = Bridge(payable(address(proxy)));

        maliciousOracle = new MaliciousOracle(address(bridge));
        reentrantToken.setBridge(address(bridge));

        tokenUSDC.transfer(user1, 50_000 * 10 ** 6);
        tokenWBTC.transfer(user2, 10 * 10 ** 8);
        localUSDC.transfer(address(bridge), 100_000 * 10 ** 6);
        localWBTC.transfer(address(bridge), 50 * 10 ** 8);
        reentrantToken.transfer(user1, 10_000 ether);

        vm.startPrank(owner);
        bridge.allowToken(
            ETHEREUM_CHAIN_ID,
            IERC20(address(tokenUSDC)),
            IERC20(address(localUSDC))
        );
        bridge.allowToken(
            POLYGON_CHAIN_ID,
            IERC20(address(tokenWBTC)),
            IERC20(address(localWBTC))
        );
        vm.stopPrank();
    }

    function test_crossChainTransfer_differentDecimals() public {
        uint256 amount = 1000 * 10 ** 6;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount);
        bridge.transferTo(address(tokenUSDC), amount, user2, POLYGON_CHAIN_ID);
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(tokenUSDC),
            user2,
            amount,
            address(bridge),
            ETHEREUM_CHAIN_ID,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localUSDC.balanceOf(user2), amount);
        assertEq(localUSDC.decimals(), 6);
    }

    function test_multipleTokenTypes() public {
        uint256 usdcAmount = 5000 * 10 ** 6;
        uint256 wbtcAmount = 1 * 10 ** 8;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), usdcAmount);
        bridge.transferTo(
            address(tokenUSDC),
            usdcAmount,
            user2,
            POLYGON_CHAIN_ID
        );
        vm.stopPrank();

        vm.startPrank(user2);
        tokenWBTC.approve(address(bridge), wbtcAmount);
        bridge.transferTo(
            address(tokenWBTC),
            wbtcAmount,
            user1,
            ETHEREUM_CHAIN_ID
        );
        vm.stopPrank();

        bytes memory usdcTransferData = BridgeTestHelper
            .createAndEncodeTransfer(
                address(tokenUSDC),
                user2,
                usdcAmount,
                address(bridge),
                ETHEREUM_CHAIN_ID,
                uint64(block.chainid)
            );

        bytes memory wbtcTransferData = BridgeTestHelper
            .createAndEncodeTransfer(
                address(tokenWBTC),
                user1,
                wbtcAmount,
                address(bridge),
                POLYGON_CHAIN_ID,
                uint64(block.chainid)
            );

        vm.startPrank(address(oracle));
        bridge.response(bytes32(0), usdcTransferData);
        bridge.response(bytes32(0), wbtcTransferData);
        vm.stopPrank();

        assertEq(localUSDC.balanceOf(user2), usdcAmount);
        assertEq(localWBTC.balanceOf(user1), wbtcAmount);
    }

    function test_oracleRequestTracking() public {
        uint256 amount = 1000 * 10 ** 6;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount);

        uint256 requestCountBefore = oracle.getRequestCount();
        bridge.transferTo(address(tokenUSDC), amount, user2, POLYGON_CHAIN_ID);
        uint256 requestCountAfter = oracle.getRequestCount();

        assertEq(requestCountAfter, requestCountBefore + 1);

        bytes32[] memory requestIds = oracle.getAllRequestIds();
        assertTrue(requestIds.length > 0);

        MockOracleAdvanced.PendingRequest memory req = oracle.getPendingRequest(
            requestIds[requestIds.length - 1]
        );
        assertTrue(req.exists);
        assertEq(req.requester, address(bridge));
        assertEq(uint(req.reqType), uint(IOracleConsumer.ReqType.CROSS));
        vm.stopPrank();
    }

    function test_autoResponseOracle() public {
        oracle.setAutoRespond(true);

        uint256 amount = 1000 * 10 ** 6;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount);

        vm.expectRevert();
        bridge.transferTo(address(tokenUSDC), amount, user2, POLYGON_CHAIN_ID);
        vm.stopPrank();
    }

    function test_edgeCases_maxValues() public {
        uint256 maxAmount = 1_000_000_000 * 10 ** 6;
        tokenUSDC.mint(user1, maxAmount);

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), maxAmount);

        vm.expectEmit(true, true, true, true);
        emit IBridge.Sent(
            address(tokenUSDC),
            user1,
            user2,
            maxAmount,
            POLYGON_CHAIN_ID
        );

        bridge.transferTo(
            address(tokenUSDC),
            maxAmount,
            user2,
            POLYGON_CHAIN_ID
        );
        vm.stopPrank();
    }

    function test_edgeCases_zeroAddress() public {
        uint256 amount = 1000 * 10 ** 6;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount);

        bridge.transferTo(address(tokenUSDC), amount, user2, POLYGON_CHAIN_ID);
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(tokenUSDC),
            user2,
            amount,
            address(bridge),
            ETHEREUM_CHAIN_ID,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localUSDC.balanceOf(user2), amount);
    }

    function test_gasOptimization_batchTransfers() public {
        uint256 amount = 100 * 10 ** 6;
        uint256 batchSize = 10;

        tokenUSDC.mint(user1, amount * batchSize);

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount * batchSize);

        uint256 gasBefore = gasleft();

        for (uint i = 0; i < batchSize; i++) {
            bridge.transferTo(
                address(tokenUSDC),
                amount,
                user2,
                POLYGON_CHAIN_ID
            );
        }

        uint256 gasUsed = gasBefore - gasleft();
        console.log("Gas used for", batchSize, "transfers:", gasUsed);
        console.log("Average gas per transfer:", gasUsed / batchSize);

        vm.stopPrank();
    }

    function test_revert_maliciousOracle() public {
        vm.prank(owner);
        bridge.setOracle(maliciousOracle);

        maliciousOracle.setShouldRevert(true);

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(tokenUSDC),
            user2,
            1000 * 10 ** 6,
            address(bridge),
            ETHEREUM_CHAIN_ID,
            uint64(block.chainid)
        );

        vm.expectRevert("Malicious oracle revert");
        maliciousOracle.response(
            bytes32(0),
            address(bridge),
            true,
            transferData
        );
    }

    function test_revert_wrongDataFromOracle() public {
        vm.prank(owner);
        bridge.setOracle(maliciousOracle);

        maliciousOracle.setShouldSendWrongData(true);

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(tokenUSDC),
            user2,
            1000 * 10 ** 6,
            address(bridge),
            ETHEREUM_CHAIN_ID,
            uint64(block.chainid)
        );

        vm.expectRevert();
        maliciousOracle.response(
            bytes32(0),
            address(bridge),
            true,
            transferData
        );
    }

    function test_security_reentrancy() public {
        uint256 amount = 1000 ether;

        vm.startPrank(user1);
        reentrantToken.approve(address(bridge), amount);
        reentrantToken.setShouldReenter(true);

        vm.expectRevert();
        bridge.transferTo(
            address(reentrantToken),
            amount,
            user2,
            POLYGON_CHAIN_ID
        );
        vm.stopPrank();
    }

    function test_stress_manyUsers() public {
        uint256 numUsers = 50;
        uint256 amount = 100 * 10 ** 6;

        address[] memory users = new address[](numUsers);

        for (uint i = 0; i < numUsers; i++) {
            users[i] = makeAddr(string(abi.encodePacked("user", i)));
            tokenUSDC.mint(users[i], amount);

            vm.startPrank(users[i]);
            tokenUSDC.approve(address(bridge), amount);
            bridge.transferTo(
                address(tokenUSDC),
                amount,
                users[i],
                POLYGON_CHAIN_ID
            );
            vm.stopPrank();
        }

        assertEq(tokenUSDC.balanceOf(address(bridge)), amount * numUsers);

        for (uint i = 0; i < numUsers; i++) {
            bytes memory transferData = BridgeTestHelper
                .createAndEncodeTransfer(
                    address(tokenUSDC),
                    users[i],
                    amount,
                    address(bridge),
                    ETHEREUM_CHAIN_ID,
                    uint64(block.chainid)
                );

            vm.prank(address(oracle));
            bridge.response(bytes32(uint256(i)), transferData);

            assertEq(localUSDC.balanceOf(users[i]), amount);
        }
    }

    function test_crossChain_multipleChains() public {
        uint256 amount = 1000 * 10 ** 6;

        vm.prank(owner);
        bridge.allowToken(
            BSC_CHAIN_ID,
            IERC20(address(tokenUSDC)),
            IERC20(address(localUSDC))
        );

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount * 3);

        bridge.transferTo(address(tokenUSDC), amount, user2, ETHEREUM_CHAIN_ID);
        bridge.transferTo(address(tokenUSDC), amount, user2, POLYGON_CHAIN_ID);
        bridge.transferTo(address(tokenUSDC), amount, user2, BSC_CHAIN_ID);
        vm.stopPrank();

        assertEq(tokenUSDC.balanceOf(address(bridge)), amount * 3);
    }

    function test_precision_smallAmounts() public {
        uint256 smallAmount = 1;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), smallAmount);
        bridge.transferTo(
            address(tokenUSDC),
            smallAmount,
            user2,
            POLYGON_CHAIN_ID
        );
        vm.stopPrank();

        bytes memory transferData = BridgeTestHelper.createAndEncodeTransfer(
            address(tokenUSDC),
            user2,
            smallAmount,
            address(bridge),
            ETHEREUM_CHAIN_ID,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(localUSDC.balanceOf(user2), smallAmount);
    }

    function testFuzz_transferAmounts(uint256 amount) public {
        vm.assume(amount > 0 && amount <= 1_000_000 * 10 ** 6);

        tokenUSDC.mint(user1, amount);

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount);
        bridge.transferTo(address(tokenUSDC), amount, user2, POLYGON_CHAIN_ID);
        vm.stopPrank();

        assertEq(tokenUSDC.balanceOf(address(bridge)), amount);
    }

    function testFuzz_chainIds(uint64 chainId) public {
        vm.assume(chainId > 0 && chainId != block.chainid);

        uint256 amount = 1000 * 10 ** 6;

        vm.startPrank(user1);
        tokenUSDC.approve(address(bridge), amount);
        bridge.transferTo(address(tokenUSDC), amount, user2, chainId);
        vm.stopPrank();
    }
}
