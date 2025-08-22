// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";

import {Bridge} from "../../src/bridge/Bridge.sol";
import {IBridge} from "../../src/bridge/IBridge.sol";
import {IOracle} from "../../src/common/IOracle.sol";
import {IOracleConsumer} from "../../src/common/IOracleConsumer.sol";
import {Errors} from "../../src/bridge/Errors.sol";

contract MockERC20 is ERC20 {
    constructor(
        string memory name,
        string memory symbol,
        uint256 supply
    ) ERC20(name, symbol) {
        _mint(msg.sender, supply);
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

contract MockOracle is IOracle {
    mapping(bytes32 => DataRequest) public requests;
    uint256 private nonce;
    uint256 public requestCount;

    function request(
        bytes calldata body,
        IOracleConsumer.ReqType reqType
    ) external returns (bytes32) {
        bytes32 reqId = keccak256(
            abi.encodePacked(block.timestamp, msg.sender, nonce++)
        );
        requests[reqId] = DataRequest({
            requester: msg.sender,
            body: body,
            reqType: reqType
        });

        requestCount++;
        emit Request(reqId, reqType, msg.sender);
        return reqId;
    }

    function response(
        bytes32 reqId,
        address receiver,
        bool local,
        bytes calldata data
    ) external {
        IOracleConsumer(receiver).response(reqId, data);
        emit Response(reqId, receiver, local);
    }

    function getRequestCount() external view returns (uint256) {
        return requestCount;
    }
}

contract BridgeTest is TestFoundry {
    Bridge bridge;
    Bridge bridgeImpl;
    MockOracle oracle;
    MockERC20 tokenA;
    MockERC20 tokenB;
    MockERC20 localTokenA;
    MockERC20 localTokenB;

    address owner;
    address user1;
    address user2;
    address recipient;

    uint256 ownerPrivateKey = 0xA11CE;
    uint256 user1PrivateKey = 0xB0B;
    uint256 user2PrivateKey = 0xCAFE;

    uint64 constant SOURCE_CHAIN_ID = 1;
    uint64 constant DEST_CHAIN_ID = 2;
    uint256 constant INITIAL_SUPPLY = 1_000_000 ether;

    function setUp() public {
        owner = vm.addr(ownerPrivateKey);
        user1 = vm.addr(user1PrivateKey);
        user2 = vm.addr(user2PrivateKey);
        recipient = makeAddr("recipient");

        vm.label(owner, "Owner");
        vm.label(user1, "User1");
        vm.label(user2, "User2");
        vm.label(recipient, "Recipient");

        oracle = new MockOracle();
        tokenA = new MockERC20("TokenA", "TKA", INITIAL_SUPPLY);
        tokenB = new MockERC20("TokenB", "TKB", INITIAL_SUPPLY);
        localTokenA = new MockERC20("LocalTokenA", "LTKA", INITIAL_SUPPLY);
        localTokenB = new MockERC20("LocalTokenB", "LTKB", INITIAL_SUPPLY);

        bridgeImpl = new Bridge();
        bytes memory initData = abi.encodeWithSelector(
            Bridge.initialize.selector,
            oracle,
            owner
        );

        ERC1967Proxy proxy = new ERC1967Proxy(address(bridgeImpl), initData);
        bridge = Bridge(payable(address(proxy)));

        tokenA.transfer(user1, 10_000 ether);
        tokenB.transfer(user2, 10_000 ether);
        localTokenA.transfer(address(bridge), 50_000 ether);
        localTokenB.transfer(address(bridge), 50_000 ether);

        vm.label(address(oracle), "Oracle");
        vm.label(address(bridge), "Bridge");
        vm.label(address(tokenA), "TokenA");
        vm.label(address(tokenB), "TokenB");
        vm.label(address(localTokenA), "LocalTokenA");
        vm.label(address(localTokenB), "LocalTokenB");
    }

    function test_initialize() public view {
        assertEq(address(bridge.oracle()), address(oracle));
        assertEq(bridge.owner(), owner);
    }

    function test_revert_initializeTwice() public {
        vm.expectRevert();
        bridge.initialize(oracle, owner);
    }

    function test_setOracle_onlyOwner() public {
        MockOracle newOracle = new MockOracle();

        vm.prank(owner);
        bridge.setOracle(newOracle);

        assertEq(address(bridge.oracle()), address(newOracle));
    }

    function test_revert_setOracle_notOwner() public {
        MockOracle newOracle = new MockOracle();

        vm.prank(user1);
        vm.expectRevert();
        bridge.setOracle(newOracle);
    }

    function test_allowToken_onlyOwner() public {
        vm.prank(owner);
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );

        assertEq(
            address(
                bridge.allowedSourceList(
                    SOURCE_CHAIN_ID,
                    IERC20(address(tokenA))
                )
            ),
            address(localTokenA)
        );
    }

    function test_revert_allowToken_notOwner() public {
        vm.prank(user1);
        vm.expectRevert();
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );
    }

    function test_allowToken_emitsEvent() public {
        vm.prank(owner);
        vm.expectEmit(true, true, true, true);
        emit IBridge.TokenAllowed(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );

        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );
    }

    function test_transferTo_success() public {
        uint256 amount = 1000 ether;

        vm.startPrank(user1);
        tokenA.approve(address(bridge), amount);

        uint256 balanceBefore = tokenA.balanceOf(user1);
        uint256 bridgeBalanceBefore = tokenA.balanceOf(address(bridge));

        vm.expectEmit(true, true, true, true);
        emit IBridge.Sent(
            address(tokenA),
            user1,
            recipient,
            amount,
            DEST_CHAIN_ID
        );

        bridge.transferTo(address(tokenA), amount, recipient, DEST_CHAIN_ID);

        assertEq(tokenA.balanceOf(user1), balanceBefore - amount);
        assertEq(
            tokenA.balanceOf(address(bridge)),
            bridgeBalanceBefore + amount
        );
        vm.stopPrank();
    }

    function test_transferTo_callsOracle() public {
        uint256 amount = 1000 ether;

        vm.startPrank(user1);
        tokenA.approve(address(bridge), amount);

        uint256 requestCountBefore = oracle.getRequestCount();
        bridge.transferTo(address(tokenA), amount, recipient, DEST_CHAIN_ID);
        uint256 requestCountAfter = oracle.getRequestCount();

        assertEq(requestCountAfter, requestCountBefore + 1);
        vm.stopPrank();
    }

    function test_response_success() public {
        vm.prank(owner);
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );

        uint256 amount = 1000 ether;

        IBridge.Transfer memory transfer = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: recipient,
            amount: amount,
            source: address(bridge),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: uint64(block.chainid)
        });

        bytes memory transferData = abi.encode(transfer);

        uint256 recipientBalanceBefore = localTokenA.balanceOf(recipient);
        uint256 bridgeBalanceBefore = localTokenA.balanceOf(address(bridge));

        vm.expectEmit(true, true, true, true);
        emit IBridge.Receive(
            IERC20(address(tokenA)),
            IERC20(address(localTokenA)),
            recipient,
            amount,
            uint64(block.chainid)
        );

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(
            localTokenA.balanceOf(recipient),
            recipientBalanceBefore + amount
        );
        assertEq(
            localTokenA.balanceOf(address(bridge)),
            bridgeBalanceBefore - amount
        );
    }

    function test_revert_response_notOracle() public {
        IBridge.Transfer memory transfer = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: recipient,
            amount: 1000 ether,
            source: address(bridge),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: uint64(block.chainid)
        });

        bytes memory transferData = abi.encode(transfer);

        vm.prank(user1);
        vm.expectRevert(bytes(Errors.NOT_ORACLE));
        bridge.response(bytes32(0), transferData);
    }

    function test_revert_response_wrongSource() public {
        IBridge.Transfer memory transfer = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: recipient,
            amount: 1000 ether,
            source: address(user1),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: uint64(block.chainid)
        });

        bytes memory transferData = abi.encode(transfer);

        vm.prank(address(oracle));
        vm.expectRevert(bytes(Errors.NOT_BRIDGE));
        bridge.response(bytes32(0), transferData);
    }

    function test_revert_response_wrongChainId() public {
        IBridge.Transfer memory transfer = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: recipient,
            amount: 1000 ether,
            source: address(bridge),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: 999
        });

        bytes memory transferData = abi.encode(transfer);

        vm.prank(address(oracle));
        vm.expectRevert(bytes(Errors.CHAIN_MISMATCH));
        bridge.response(bytes32(0), transferData);
    }

    function test_fullCrossChainFlow() public {
        uint256 amount = 1000 ether;

        vm.prank(owner);
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );

        vm.startPrank(user1);
        tokenA.approve(address(bridge), amount);

        uint256 user1BalanceBefore = tokenA.balanceOf(user1);
        uint256 recipientBalanceBefore = localTokenA.balanceOf(recipient);

        bridge.transferTo(address(tokenA), amount, recipient, DEST_CHAIN_ID);

        assertEq(tokenA.balanceOf(user1), user1BalanceBefore - amount);
        vm.stopPrank();

        IBridge.Transfer memory transfer = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: recipient,
            amount: amount,
            source: address(bridge),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: uint64(block.chainid)
        });

        bytes memory transferData = abi.encode(transfer);

        vm.prank(address(oracle));
        bridge.response(bytes32(0), transferData);

        assertEq(
            localTokenA.balanceOf(recipient),
            recipientBalanceBefore + amount
        );
    }

    function test_multipleCrossChainTransfers() public {
        vm.prank(owner);
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );

        uint256 amount1 = 500 ether;
        uint256 amount2 = 750 ether;

        vm.startPrank(user1);
        tokenA.approve(address(bridge), amount1 + amount2);

        bridge.transferTo(address(tokenA), amount1, recipient, DEST_CHAIN_ID);
        bridge.transferTo(address(tokenA), amount2, user2, DEST_CHAIN_ID);
        vm.stopPrank();

        IBridge.Transfer memory transfer1 = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: recipient,
            amount: amount1,
            source: address(bridge),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: uint64(block.chainid)
        });

        IBridge.Transfer memory transfer2 = IBridge.Transfer({
            origin: IERC20(address(tokenA)),
            recipient: user2,
            amount: amount2,
            source: address(bridge),
            sourceChainId: SOURCE_CHAIN_ID,
            destChainId: uint64(block.chainid)
        });

        vm.startPrank(address(oracle));
        bridge.response(bytes32(0), abi.encode(transfer1));
        bridge.response(bytes32(0), abi.encode(transfer2));
        vm.stopPrank();

        assertEq(localTokenA.balanceOf(recipient), amount1);
        assertEq(localTokenA.balanceOf(user2), amount2);
    }

    function test_upgradeability() public {
        Bridge newImpl = new Bridge();

        vm.prank(owner);
        bridge.upgradeToAndCall(address(newImpl), "");

        assertEq(address(bridge.oracle()), address(oracle));
        assertEq(bridge.owner(), owner);
    }

    function test_revert_upgrade_notOwner() public {
        Bridge newImpl = new Bridge();

        vm.prank(user1);
        vm.expectRevert();
        bridge.upgradeToAndCall(address(newImpl), "");
    }

    function test_zeroAmountTransfer() public {
        vm.startPrank(user1);
        tokenA.approve(address(bridge), 0);

        vm.expectEmit(true, true, true, true);
        emit IBridge.Sent(address(tokenA), user1, recipient, 0, DEST_CHAIN_ID);

        bridge.transferTo(address(tokenA), 0, recipient, DEST_CHAIN_ID);
        vm.stopPrank();
    }

    function test_largeAmountTransfer() public {
        uint256 largeAmount = 100_000 ether;
        tokenA.mint(user1, largeAmount);

        vm.startPrank(user1);
        tokenA.approve(address(bridge), largeAmount);

        bridge.transferTo(
            address(tokenA),
            largeAmount,
            recipient,
            DEST_CHAIN_ID
        );

        assertEq(tokenA.balanceOf(address(bridge)), largeAmount);
        vm.stopPrank();
    }

    function test_multipleTokenMapping() public {
        vm.startPrank(owner);
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenA))
        );
        bridge.allowToken(
            SOURCE_CHAIN_ID,
            IERC20(address(tokenB)),
            IERC20(address(localTokenB))
        );
        bridge.allowToken(
            DEST_CHAIN_ID,
            IERC20(address(tokenA)),
            IERC20(address(localTokenB))
        );
        vm.stopPrank();

        assertEq(
            address(
                bridge.allowedSourceList(
                    SOURCE_CHAIN_ID,
                    IERC20(address(tokenA))
                )
            ),
            address(localTokenA)
        );
        assertEq(
            address(
                bridge.allowedSourceList(
                    SOURCE_CHAIN_ID,
                    IERC20(address(tokenB))
                )
            ),
            address(localTokenB)
        );
        assertEq(
            address(
                bridge.allowedSourceList(DEST_CHAIN_ID, IERC20(address(tokenA)))
            ),
            address(localTokenB)
        );
    }
}
