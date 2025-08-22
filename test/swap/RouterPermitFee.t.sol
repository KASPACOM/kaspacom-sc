// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {IUniswapV2Pair} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Pair.sol";
import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IWETH} from "@uniswap/v2-periphery/contracts/interfaces/IWETH.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Utils} from "../../scripts/swap/Utils.sol";
import {Helper} from "./utils/Helper.sol";
import {ERC20Mintable} from "./utils/ERC20Mintable.sol";
import {ERC20Deflatable} from "./utils/ERC20Deflatable.sol";
import {RouterPermitFee} from "../../src/swap/RouterPermitFee.sol";

struct PermitData {
    address token;
    address owner;
    address spender;
    uint128 value;
    uint64 deadline;
    uint8 v;
    bytes32 r;
    bytes32 s;
}

contract RouterPermitFeeTest is TestFoundry, Utils, Helper {
    //-////////////////////////////////////////////////////////////////////////
    //-                                 STATE                                -//
    //-////////////////////////////////////////////////////////////////////////

    ERC20Mintable tokenA;
    ERC20Mintable tokenB;
    ERC20Deflatable tokenFee;

    address owner;
    address user1;
    address user2;

    uint256 ownerPrivateKey = 0xA11CE;
    uint256 user1PrivateKey = 0xB0B;
    uint256 user2PrivateKey = 0xCAFE;

    IUniswapV2Factory factory;
    IWETH weth;
    IUniswapV2Router02 routerImpl;
    RouterPermitFee proxy;
    IUniswapV2Router02 router;

    uint16 constant FEE_BPS = 100;

    bytes32 constant PARTNER_KEY = keccak256("partner_key_test");
    address constant PARTNER_RECIPIENT = address(0xdead);
    uint16 constant PARTNER_FEE_BPS = 50; // 0.5%

    //-////////////////////////////////////////////////////////////////////////
    //-                                 SETUP                                -//
    //-////////////////////////////////////////////////////////////////////////

    function setUp() public {
        owner = vm.addr(ownerPrivateKey);
        user1 = vm.addr(user1PrivateKey);
        user2 = vm.addr(user2PrivateKey);

        vm.label(owner, "Owner");
        vm.label(user1, "User1");
        vm.label(user2, "User2");

        tokenA = new ERC20Mintable("TokenA", "TKA", 18, 0, owner);
        tokenB = new ERC20Mintable("TokenB", "TKB", 18, 0, owner);
        tokenFee = new ERC20Deflatable(3_000_000 ether, 100); // 1% fee on transfer

        vm.startPrank(owner);
        factory = IUniswapV2Factory(deployFactory(address(this)));
        weth = IWETH(deployWKAS());
        routerImpl = IUniswapV2Router02(
            deployRouter(address(factory), address(weth))
        );

        proxy = new RouterPermitFee(routerImpl);
        router = IUniswapV2Router02(address(proxy));
        bytes32[] memory keys = new bytes32[](1);
        keys[0] = PARTNER_KEY;
        address[] memory recipients = new address[](1);
        recipients[0] = PARTNER_RECIPIENT;
        uint16[] memory bps = new uint16[](1);
        bps[0] = PARTNER_FEE_BPS;
        proxy.setPartnerFee(keys, recipients, bps);
        vm.stopPrank();

        vm.label(address(tokenA), "TokenA");
        vm.label(address(tokenB), "TokenB");
        vm.label(address(tokenFee), "TokenFee");
        vm.label(address(factory), "UniswapFactory");
        vm.label(address(weth), "WETH");
        vm.label(address(routerImpl), "UniswapRouterImpl");
        vm.label(address(proxy), "RouterProxy");

        // Mint tokens for users
        deal(user1, 100 ether);
        deal(user2, 100 ether);

        tokenA.mint(user1, 1_000_000 ether);
        tokenB.mint(user1, 1_000_000 ether);
        tokenA.mint(user2, 1_000_000 ether);
        tokenB.mint(user2, 1_000_000 ether);

        // Transfer deflationary tokens from the test contract (initial minter) to users
        tokenFee.transfer(user1, 1_000_000 ether);
        tokenFee.transfer(user2, 1_000_000 ether);

        // Initial liquidity
        vm.startPrank(user1);
        tokenA.approve(address(router), type(uint256).max);
        tokenB.approve(address(router), type(uint256).max);
        tokenFee.approve(address(router), type(uint256).max);

        router.addLiquidity(
            address(tokenA),
            address(tokenB),
            100_000 ether,
            100_000 ether,
            0,
            0,
            user1,
            block.timestamp
        );
        router.addLiquidityETH{value: 10 ether}(
            address(tokenA),
            100_000 ether,
            0,
            0,
            user1,
            block.timestamp
        );
        router.addLiquidityETH{value: 10 ether}(
            address(tokenB),
            100_000 ether,
            0,
            0,
            user1,
            block.timestamp
        );
        router.addLiquidityETH{value: 10 ether}(
            address(tokenFee),
            100_000 ether,
            0,
            0,
            user1,
            block.timestamp
        );
        router.addLiquidity(
            address(tokenA),
            address(tokenFee),
            100_000 ether,
            100_000 ether,
            0,
            0,
            user1,
            block.timestamp
        );
        vm.stopPrank();
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                           HELPER FUNCTIONS                           -//
    //-////////////////////////////////////////////////////////////////////////

    function _makePermitData(
        ERC20Mintable _token,
        address _owner,
        uint256 _ownerPk,
        address _spender,
        uint256 _value
    ) internal view returns (PermitData memory) {
        uint256 nonce = _token.nonces(_owner);
        uint256 deadline = block.timestamp + 1 hours;

        bytes32 digest = _getPermitDigest(
            _token,
            _owner,
            _spender,
            _value,
            nonce,
            deadline
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(_ownerPk, digest);

        return
            PermitData({
                token: address(_token),
                owner: _owner,
                spender: _spender,
                value: uint128(_value),
                deadline: uint64(deadline),
                v: v,
                r: r,
                s: s
            });
    }

    function _getPermitDigest(
        ERC20Mintable _token,
        address _owner,
        address _spender,
        uint256 _value,
        uint256 _nonce,
        uint256 _deadline
    ) internal view returns (bytes32) {
        bytes32 DOMAIN_SEPARATOR = _token.DOMAIN_SEPARATOR();
        bytes32 PERMIT_TYPEHASH = keccak256(
            "Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"
        );
        bytes32 structHash = keccak256(
            abi.encode(
                PERMIT_TYPEHASH,
                _owner,
                _spender,
                _value,
                _nonce,
                _deadline
            )
        );
        return
            keccak256(
                abi.encodePacked("\x19\x01", DOMAIN_SEPARATOR, structHash)
            );
    }

    function _buildPermitCallData(
        bytes memory callData,
        PermitData[] memory permits
    ) internal pure returns (bytes memory) {
        bytes memory data = callData;
        for (uint256 i = 0; i < permits.length; i++) {
            data = bytes.concat(
                data,
                bytes20(permits[i].token),
                bytes20(permits[i].owner),
                bytes20(permits[i].spender),
                bytes16(permits[i].value),
                bytes8(permits[i].deadline),
                bytes1(permits[i].v),
                permits[i].r,
                permits[i].s
            );
        }
        return
            bytes.concat(
                data,
                bytes1(uint8(permits.length)),
                bytes16(keccak256("permit"))
            );
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                         ADD LIQUIDITY TESTS                          -//
    //-////////////////////////////////////////////////////////////////////////

    function test_addLiquidity_withApprove_noFee() public {
        uint amountA = 100 ether;
        uint amountB = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountA);
        tokenB.approve(address(router), amountB);

        uint balanceA_before = tokenA.balanceOf(user2);
        uint balanceB_before = tokenB.balanceOf(user2);
        uint balanceProxy_A_before = tokenA.balanceOf(address(proxy));
        uint balanceProxy_B_before = tokenB.balanceOf(address(proxy));

        router.addLiquidity(
            address(tokenA),
            address(tokenB),
            amountA,
            amountB,
            0,
            0,
            user2,
            block.timestamp
        );

        uint balanceA_after = tokenA.balanceOf(user2);
        uint balanceB_after = tokenB.balanceOf(user2);
        uint balanceProxy_A_after = tokenA.balanceOf(address(proxy));
        uint balanceProxy_B_after = tokenB.balanceOf(address(proxy));

        assertEq(balanceA_before - balanceA_after, amountA);
        assertEq(balanceB_before - balanceB_after, amountB);
        assertEq(balanceProxy_A_after - balanceProxy_A_before, 0);
        assertEq(balanceProxy_B_after - balanceProxy_B_before, 0);
        vm.stopPrank();
    }

    function test_addLiquidity_withPermit_noFee() public {
        uint amountA = 100 ether;
        uint amountB = 100 ether;

        bytes memory callData = abi.encodeWithSelector(
            router.addLiquidity.selector,
            address(tokenA),
            address(tokenB),
            amountA,
            amountB,
            0,
            0,
            user2,
            block.timestamp
        );

        PermitData[] memory permits = new PermitData[](2);
        permits[0] = _makePermitData(
            tokenA,
            user2,
            user2PrivateKey,
            address(proxy),
            amountA
        );
        permits[1] = _makePermitData(
            tokenB,
            user2,
            user2PrivateKey,
            address(proxy),
            amountB
        );

        bytes memory fullData = _buildPermitCallData(callData, permits);

        uint balanceA_before = tokenA.balanceOf(user2);
        uint balanceB_before = tokenB.balanceOf(user2);
        uint balanceProxy_A_before = tokenA.balanceOf(address(proxy));
        uint balanceProxy_B_before = tokenB.balanceOf(address(proxy));

        vm.prank(user2);
        (bool success, ) = address(proxy).call(fullData);
        assertTrue(success, "addLiquidity with permit failed");

        uint balanceA_after = tokenA.balanceOf(user2);
        uint balanceB_after = tokenB.balanceOf(user2);
        uint balanceProxy_A_after = tokenA.balanceOf(address(proxy));
        uint balanceProxy_B_after = tokenB.balanceOf(address(proxy));

        assertTrue(balanceA_before - balanceA_after >= amountA);
        assertTrue(balanceB_before - balanceB_after >= amountB);
        assertEq(balanceProxy_A_after - balanceProxy_A_before, 0);
        assertEq(balanceProxy_B_after - balanceProxy_B_before, 0);
    }

    function test_addLiquidityETH_noFee() public {
        uint amountToken = 100 ether;
        uint amountETH = 1 ether;

        vm.startPrank(user2);
        tokenA.approve(address(router), amountToken);

        address pairAddress = factory.getPair(address(tokenA), address(weth));
        IERC20 lpToken = IERC20(pairAddress);

        uint lp_before = lpToken.balanceOf(user2);

        router.addLiquidityETH{value: amountETH}(
            address(tokenA),
            amountToken,
            0,
            0,
            user2,
            block.timestamp
        );

        uint lp_after = lpToken.balanceOf(user2);

        assertTrue(lp_after > lp_before, "LP balance should increase");
        vm.stopPrank();
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                        REMOVE LIQUIDITY TESTS                        -//
    //-////////////////////////////////////////////////////////////////////////

    function test_removeLiquidity_noFee() public {
        // First, add liquidity to get LP tokens
        uint amountA = 200 ether;
        uint amountB = 200 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountA);
        tokenB.approve(address(router), amountB);
        router.addLiquidity(
            address(tokenA),
            address(tokenB),
            amountA,
            amountB,
            0,
            0,
            user2,
            block.timestamp
        );

        address pairAddress = factory.getPair(address(tokenA), address(tokenB));
        IERC20 lpToken = IERC20(pairAddress);
        uint lpBalance = lpToken.balanceOf(user2);
        assertTrue(lpBalance > 0);

        lpToken.approve(address(router), lpBalance);

        uint balanceProxy_A_before = tokenA.balanceOf(address(proxy));
        uint balanceProxy_B_before = tokenB.balanceOf(address(proxy));

        router.removeLiquidity(
            address(tokenA),
            address(tokenB),
            lpBalance,
            0,
            0,
            user2,
            block.timestamp
        );

        assertEq(lpToken.balanceOf(user2), 0);
        assertEq(tokenA.balanceOf(address(proxy)) - balanceProxy_A_before, 0);
        assertEq(tokenB.balanceOf(address(proxy)) - balanceProxy_B_before, 0);
        vm.stopPrank();
    }

    function test_removeLiquidityETH_noFee() public {
        uint amountToken = 200 ether;
        uint amountETH = 2 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountToken);
        router.addLiquidityETH{value: amountETH}(
            address(tokenA),
            amountToken,
            0,
            0,
            user2,
            block.timestamp
        );

        address pairAddress = factory.getPair(address(tokenA), address(weth));
        IERC20 lpToken = IERC20(pairAddress);
        uint lpBalance = lpToken.balanceOf(user2);
        assertTrue(lpBalance > 0);

        lpToken.approve(address(router), lpBalance);

        uint balanceProxy_Token_before = tokenA.balanceOf(address(proxy));
        uint balanceProxy_ETH_before = address(proxy).balance;

        router.removeLiquidityETH(
            address(tokenA),
            lpBalance,
            0,
            0,
            user2,
            block.timestamp
        );

        assertEq(lpToken.balanceOf(user2), 0);
        assertEq(
            tokenA.balanceOf(address(proxy)) - balanceProxy_Token_before,
            0
        );
        assertEq(address(proxy).balance - balanceProxy_ETH_before, 0);
        vm.stopPrank();
    }

    function test_removeLiquidityWithPermit_noFee() public {
        uint amountA = 200 ether;
        uint amountB = 200 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountA);
        tokenB.approve(address(router), amountB);
        router.addLiquidity(
            address(tokenA),
            address(tokenB),
            amountA,
            amountB,
            0,
            0,
            user2,
            block.timestamp
        );

        address pairAddress = factory.getPair(address(tokenA), address(tokenB));
        IUniswapV2Pair pair = IUniswapV2Pair(pairAddress);
        uint lpBalance = pair.balanceOf(user2);

        uint256 deadline = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _getPermitSignature(
            pair,
            user2,
            user2PrivateKey,
            address(router),
            lpBalance,
            deadline
        );

        router.removeLiquidityWithPermit(
            address(tokenA),
            address(tokenB),
            lpBalance,
            0,
            0,
            user2,
            deadline,
            false,
            v,
            r,
            s
        );

        assertEq(pair.balanceOf(user2), 0);
        vm.stopPrank();
    }

    function _getPermitSignature(
        IUniswapV2Pair pair,
        address _owner,
        uint256 pk,
        address spender,
        uint256 value,
        uint256 deadline
    ) internal view returns (uint8 v, bytes32 r, bytes32 s) {
        uint256 nonce = pair.nonces(_owner);
        bytes32 domainSeparator = pair.DOMAIN_SEPARATOR();
        bytes32 permitTypehash = keccak256(
            "Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"
        );
        bytes32 structHash = keccak256(
            abi.encode(permitTypehash, _owner, spender, value, nonce, deadline)
        );
        bytes32 digest = keccak256(
            abi.encodePacked("\x19\x01", domainSeparator, structHash)
        );
        (v, r, s) = vm.sign(pk, digest);
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                          PARTNER FEE HELPERS                        -//
    //-////////////////////////////////////////////////////////////////////////

    function _buildPartnerCallData(
        bytes memory callData
    ) internal pure returns (bytes memory) {
        return
            bytes.concat(
                callData,
                PARTNER_KEY,
                bytes16(keccak256("partner_mask"))
            );
    }

    function _buildPermitAndPartnerCallData(
        bytes memory callData,
        PermitData[] memory permits
    ) internal pure returns (bytes memory) {
        bytes memory dataWithPermits = callData;
        for (uint256 i = 0; i < permits.length; i++) {
            dataWithPermits = bytes.concat(
                dataWithPermits,
                bytes20(permits[i].token),
                bytes20(permits[i].owner),
                bytes20(permits[i].spender),
                bytes16(permits[i].value),
                bytes8(permits[i].deadline),
                bytes1(permits[i].v),
                permits[i].r,
                permits[i].s
            );
        }

        dataWithPermits = bytes.concat(
            dataWithPermits,
            bytes1(uint8(permits.length)),
            bytes16(keccak256("permit"))
        );

        return
            bytes.concat(
                dataWithPermits,
                PARTNER_KEY,
                bytes16(keccak256("partner_mask"))
            );
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                          PARTNER FEE TESTS                           -//
    //-////////////////////////////////////////////////////////////////////////

    function test_swapExactTokensForTokens_partnerFee() public {
        uint amountIn = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountIn);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        bytes memory callData = abi.encodeWithSelector(
            router.swapExactTokensForTokens.selector,
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        bytes memory fullData = _buildPartnerCallData(callData);

        uint vaultBefore = proxy.vault(PARTNER_RECIPIENT, address(tokenB));

        (bool success, ) = address(proxy).call(fullData);
        assertTrue(success, "swap partner fee failed");

        vm.stopPrank();

        uint vaultAfter = proxy.vault(PARTNER_RECIPIENT, address(tokenB));
        assertTrue(vaultAfter > vaultBefore, "vault should increase");

        uint amountToWithdraw = vaultAfter - vaultBefore;

        uint balanceRecipientBefore = tokenB.balanceOf(PARTNER_RECIPIENT);

        vm.prank(PARTNER_RECIPIENT);
        proxy.withdraw(address(tokenB));

        uint balanceRecipientAfter = tokenB.balanceOf(PARTNER_RECIPIENT);

        assertEq(proxy.vault(PARTNER_RECIPIENT, address(tokenB)), 0);
        assertEq(
            balanceRecipientAfter - balanceRecipientBefore,
            amountToWithdraw
        );
    }

    function test_swapExactTokensForETH_partnerFee() public {
        uint amountIn = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountIn);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(weth);

        bytes memory callData = abi.encodeWithSelector(
            router.swapExactTokensForETH.selector,
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        bytes memory fullData = _buildPartnerCallData(callData);

        uint vaultBefore = proxy.vault(PARTNER_RECIPIENT, address(0));

        (bool success, ) = address(proxy).call(fullData);
        assertTrue(success, "swap ETH partner fee failed");

        vm.stopPrank();

        uint vaultAfter = proxy.vault(PARTNER_RECIPIENT, address(0));
        assertTrue(vaultAfter > vaultBefore, "vault should increase");

        uint amountToWithdraw = vaultAfter - vaultBefore;

        uint balanceRecipientBefore = PARTNER_RECIPIENT.balance;

        vm.prank(PARTNER_RECIPIENT);
        proxy.withdraw(address(0));

        assertEq(proxy.vault(PARTNER_RECIPIENT, address(0)), 0);
        assertEq(
            PARTNER_RECIPIENT.balance - balanceRecipientBefore,
            amountToWithdraw
        );
    }

    //-////////////////////////////////////////////////////////////////////////
    //-      SWAP TEST: Permit + Partner Fee (ERC20 → ERC20)                -//
    //-////////////////////////////////////////////////////////////////////////

    function test_swapExactTokensForTokens_withPermit_andPartnerFee() public {
        uint amountIn = 100 ether;

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        bytes memory callData = abi.encodeWithSelector(
            router.swapExactTokensForTokens.selector,
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        PermitData[] memory permits = new PermitData[](1);
        permits[0] = _makePermitData(
            tokenA,
            user2,
            user2PrivateKey,
            address(proxy),
            amountIn
        );

        bytes memory fullData = _buildPermitAndPartnerCallData(
            callData,
            permits
        );

        uint vaultBefore = proxy.vault(PARTNER_RECIPIENT, address(tokenB));

        vm.prank(user2);
        (bool success, ) = address(proxy).call(fullData);
        assertTrue(success, "swap with permit + partner fee failed");

        uint vaultAfter = proxy.vault(PARTNER_RECIPIENT, address(tokenB));
        assertTrue(vaultAfter > vaultBefore, "partner vault should increase");
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                              SWAP TESTS                              -//
    //-////////////////////////////////////////////////////////////////////////

    function test_swapExactTokensForTokens_withApprove_takesFee() public {
        uint amountIn = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountIn);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        uint[] memory amounts = router.getAmountsOut(amountIn, path);
        uint amountOutMin = amounts[1];

        uint balanceUser_before = tokenB.balanceOf(user2);
        uint balanceProxy_before = tokenB.balanceOf(address(proxy));

        router.swapExactTokensForTokens(
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = tokenB.balanceOf(user2);
        uint balanceProxy_after = tokenB.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;
        uint totalAmountOut = amountReceivedByUser + feeAmount;

        assertTrue(amountReceivedByUser > 0, "User should receive tokens");
        assertTrue(feeAmount > 0, "Proxy should receive fee");
        assertApproxEqAbs(totalAmountOut, amountOutMin, amountOutMin / 1000); // Allow 0.1% slippage for calc
        assertApproxEqAbs(feeAmount, (totalAmountOut * FEE_BPS) / 10000, 1);
        vm.stopPrank();
    }

    function test_swapExactTokensForTokens_withPermit_takesFee() public {
        uint amountIn = 100 ether;

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        uint[] memory amounts = router.getAmountsOut(amountIn, path);
        uint amountOutMin = amounts[1];

        bytes memory callData = abi.encodeWithSelector(
            router.swapExactTokensForTokens.selector,
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        PermitData[] memory permits = new PermitData[](1);
        permits[0] = _makePermitData(
            tokenA,
            user2,
            user2PrivateKey,
            address(proxy),
            amountIn
        );
        bytes memory fullData = _buildPermitCallData(callData, permits);

        uint balanceUser_before = tokenB.balanceOf(user2);
        uint balanceProxy_before = tokenB.balanceOf(address(proxy));

        vm.prank(user2);
        (bool success, ) = address(proxy).call(fullData);
        assertTrue(success, "swap with permit failed");

        uint balanceUser_after = tokenB.balanceOf(user2);
        uint balanceProxy_after = tokenB.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;
        uint totalAmountOut = amountReceivedByUser + feeAmount;

        assertTrue(amountReceivedByUser > 0, "User should receive tokens");
        assertTrue(feeAmount > 0, "Proxy should receive fee");
        assertApproxEqAbs(totalAmountOut, amountOutMin, amountOutMin / 1000);
        assertApproxEqAbs(feeAmount, (totalAmountOut * FEE_BPS) / 10000, 1);
    }

    function test_swapExactTokensForTokens_withPermit_NotTakesFee() public {
        uint amountIn = 100 ether;

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        uint[] memory amounts = router.getAmountsOut(amountIn, path);
        uint amountOutMin = amounts[1];

        bytes memory callData = abi.encodeWithSelector(
            router.swapExactTokensForTokens.selector,
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        PermitData[] memory permits = new PermitData[](1);
        permits[0] = _makePermitData(
            tokenA,
            user2,
            user2PrivateKey,
            address(proxy),
            amountIn
        );
        bytes memory fullData = _buildPermitCallData(callData, permits);

        uint balanceUser_before = tokenB.balanceOf(user2);
        uint balanceProxy_before = tokenB.balanceOf(address(proxy));

        vm.prank(owner);
        proxy.setFee(false);

        vm.prank(user2);
        (bool success, ) = address(proxy).call(fullData);
        assertTrue(success, "swap with permit failed");

        uint balanceUser_after = tokenB.balanceOf(user2);
        uint balanceProxy_after = tokenB.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;
        uint totalAmountOut = amountReceivedByUser + feeAmount;

        assertTrue(amountReceivedByUser > 0, "User should receive tokens");
        assertTrue(feeAmount == 0, "Proxy should receive fee");
        assertApproxEqAbs(totalAmountOut, amountOutMin, amountOutMin / 1000);
    }

    function test_swapExactETHForTokens_takesFee() public {
        vm.prank(owner);
        proxy.setFee(true);

        uint amountIn = 1 ether;

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(tokenA);

        uint[] memory amounts = router.getAmountsOut(amountIn, path);
        uint amountOutMin = amounts[1];

        uint balanceUser_before = tokenA.balanceOf(user2);
        uint balanceProxy_before = tokenA.balanceOf(address(proxy));

        vm.prank(user2);
        router.swapExactETHForTokens{value: amountIn}(
            0,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = tokenA.balanceOf(user2);
        uint balanceProxy_after = tokenA.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;
        uint totalAmountOut = amountReceivedByUser + feeAmount;

        assertTrue(amountReceivedByUser > 0, "User should receive tokens");
        assertTrue(feeAmount > 0, "Proxy should receive fee");
        assertApproxEqAbs(totalAmountOut, amountOutMin, amountOutMin / 1000);
        assertApproxEqAbs(feeAmount, (totalAmountOut * FEE_BPS) / 10000, 1);
    }

    function test_swapTokensForExactTokens_takesFee() public {
        uint amountOut = 100 ether;

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        uint[] memory amounts = router.getAmountsIn(amountOut, path);
        uint amountInMax = amounts[0];

        vm.startPrank(user2);
        tokenA.approve(address(router), amountInMax);

        uint balanceUser_before = tokenB.balanceOf(user2);
        uint balanceProxy_before = tokenB.balanceOf(address(proxy));

        router.swapTokensForExactTokens(
            amountOut,
            amountInMax,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = tokenB.balanceOf(user2);
        uint balanceProxy_after = tokenB.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;

        uint expectedFee = (amountOut * FEE_BPS) / 10000;
        uint expectedToUser = amountOut - expectedFee;

        assertApproxEqAbs(amountReceivedByUser, expectedToUser, 1);
        assertApproxEqAbs(feeAmount, expectedFee, 1);
        vm.stopPrank();
    }

    function test_swapExactTokensForETH_takesFee() public {
        uint amountIn = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountIn);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(weth);

        uint[] memory amounts = router.getAmountsOut(amountIn, path);
        uint amountOutMin = amounts[1];

        uint balanceUser_before = user2.balance;
        uint balanceProxy_before = address(proxy).balance;

        router.swapExactTokensForETH(
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = user2.balance;
        uint balanceProxy_after = address(proxy).balance;

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;
        uint totalAmountOut = amountReceivedByUser + feeAmount;

        assertTrue(amountReceivedByUser > 0, "User should receive ETH");
        assertTrue(feeAmount > 0, "Proxy should receive fee");
        assertApproxEqAbs(totalAmountOut, amountOutMin, amountOutMin / 1000);
        assertApproxEqAbs(feeAmount, (totalAmountOut * FEE_BPS) / 10000, 1e12); // Fee can be small for ETH
        vm.stopPrank();
    }

    function test_swapTokensForExactETH_takesFee() public {
        uint amountOut = 1 ether;

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(weth);

        uint[] memory amounts = router.getAmountsIn(amountOut, path);
        uint amountInMax = amounts[0];

        vm.startPrank(user2);
        tokenA.approve(address(router), amountInMax);

        uint balanceUser_before = user2.balance;
        uint balanceProxy_before = address(proxy).balance;

        router.swapTokensForExactETH(
            amountOut,
            amountInMax,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = user2.balance;
        uint balanceProxy_after = address(proxy).balance;

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;

        uint expectedFee = (amountOut * FEE_BPS) / 10000;
        uint expectedToUser = amountOut - expectedFee;

        assertApproxEqAbs(amountReceivedByUser, expectedToUser, 1e12);
        assertApproxEqAbs(feeAmount, expectedFee, 1e12);
        vm.stopPrank();
    }

    function test_swapETHForExactTokens_takesFee() public {
        vm.prank(owner);
        proxy.setFee(true);

        uint amountOut = 100 ether;

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(tokenA);

        uint[] memory amounts = router.getAmountsIn(amountOut, path);
        uint amountInMax = amounts[0];

        uint balanceUser_before = tokenA.balanceOf(user2);
        uint balanceProxy_before = tokenA.balanceOf(address(proxy));

        vm.prank(user2);
        router.swapETHForExactTokens{value: amountInMax}(
            amountOut,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = tokenA.balanceOf(user2);
        uint balanceProxy_after = tokenA.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;

        uint expectedFee = (amountOut * FEE_BPS) / 10000;
        uint expectedToUser = amountOut - expectedFee;

        assertApproxEqAbs(amountReceivedByUser, expectedToUser, 1);
        assertApproxEqAbs(feeAmount, expectedFee, 1);
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                      FEE ON TRANSFER TOKEN TESTS                     -//
    //-////////////////////////////////////////////////////////////////////////

    function test_swapExactTokensForTokensSupportingFeeOnTransferTokens_takesFee()
        public
    {
        uint amountIn = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountIn);
        tokenFee.approve(address(router), amountIn);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenFee);

        // uint[] memory amounts = router.getAmountsOut(amountIn, path);

        uint balanceUser_before = tokenFee.balanceOf(user2);
        uint balanceProxy_before = tokenFee.balanceOf(address(proxy));

        router.swapExactTokensForTokensSupportingFeeOnTransferTokens(
            amountIn,
            0,
            path,
            address(proxy),
            block.timestamp
        );

        uint balanceUser_after = tokenFee.balanceOf(user2);
        uint balanceProxy_after = tokenFee.balanceOf(address(proxy));

        uint amountReceivedByUser = balanceUser_after - balanceUser_before;
        uint feeAmount = balanceProxy_after - balanceProxy_before;
        uint totalAmountOut = amountReceivedByUser + feeAmount;

        assertTrue(amountReceivedByUser > 0, "User should receive tokens");
        assertTrue(feeAmount > 0, "Proxy should receive fee");
        // Note: Exact amount is hard to calculate with fee-on-transfer tokens, so we check for positive balances
        assertApproxEqAbs(
            feeAmount,
            (totalAmountOut * FEE_BPS) / 10000,
            totalAmountOut / 100
        ); // 1% tolerance
        vm.stopPrank();
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                         OWNER/SECURITY TESTS                         -//
    //-////////////////////////////////////////////////////////////////////////

    function test_revert_swapToOtherRecipient() public {
        uint amountIn = 100 ether;
        vm.startPrank(user2);
        tokenA.approve(address(router), amountIn);

        address[] memory path = new address[](2);
        path[0] = address(tokenA);
        path[1] = address(tokenB);

        vm.expectRevert(bytes4(0x00000403));
        router.swapExactTokensForTokens(
            amountIn,
            0,
            path,
            user2,
            block.timestamp
        );
        vm.stopPrank();
    }

    function test_withdraw_erc20_byOwner() public {
        // First, send some fee to proxy
        test_swapExactTokensForTokens_withApprove_takesFee();

        uint balanceProxy = tokenB.balanceOf(address(proxy));
        assertTrue(balanceProxy > 0, "Proxy should have fee balance");

        uint balanceOwner_before = tokenB.balanceOf(owner);
        vm.prank(owner);
        proxy.withdraw(address(tokenB));
        uint balanceOwner_after = tokenB.balanceOf(owner);

        assertEq(tokenB.balanceOf(address(proxy)), 0);
        assertEq(balanceOwner_after - balanceOwner_before, balanceProxy);
    }

    function test_withdraw_eth_byOwner() public {
        // First, send some fee to proxy
        test_swapExactTokensForETH_takesFee();

        uint balanceProxy = address(proxy).balance;
        assertTrue(balanceProxy > 0, "Proxy should have ETH fee balance");

        uint balanceOwner_before = owner.balance;
        vm.prank(owner);
        proxy.withdraw(address(0));
        uint balanceOwner_after = owner.balance;

        assertEq(address(proxy).balance, 0);
        assertEq(balanceOwner_after - balanceOwner_before, balanceProxy);
    }

    function test_revert_withdraw_zeroBalance() public {
        vm.prank(user1);
        vm.expectRevert();
        proxy.withdraw(address(tokenA));

        vm.prank(user1);
        vm.expectRevert();
        proxy.withdraw(address(0));
    }

    //-////////////////////////////////////////////////////////////////////////
    //-                           PERMIT FAIL TESTS                          -//
    //-////////////////////////////////////////////////////////////////////////

    function test_revert_permitWithInvalidSignature() public {
        uint amountA = 100 ether;
        bytes memory callData = abi.encodeWithSelector(
            router.addLiquidity.selector,
            address(tokenA),
            address(tokenB),
            amountA,
            amountA,
            0,
            0,
            user2,
            block.timestamp
        );

        PermitData[] memory permits = new PermitData[](1);
        permits[0] = _makePermitData(
            tokenA,
            user2,
            user2PrivateKey,
            address(proxy),
            amountA
        );

        // Invalidate signature
        permits[0].v = 29;

        bytes memory fullData = _buildPermitCallData(callData, permits);

        vm.prank(user2);
        vm.expectRevert("ECDSA Invalid Signature"); // ECDSA: invalid signature
        (bool success, ) = address(proxy).call(fullData);
        require(!success);
    }

    function test_revert_permitWithExpiredDeadline() public {
        uint amountA = 100 ether;
        bytes memory callData = abi.encodeWithSelector(
            router.addLiquidity.selector,
            address(tokenA),
            address(tokenB),
            amountA,
            amountA,
            0,
            0,
            user2,
            block.timestamp
        );

        PermitData[] memory permits = new PermitData[](1);
        permits[0] = _makePermitData(
            tokenA,
            user2,
            user2PrivateKey,
            address(proxy),
            amountA
        );

        // Expire deadline
        permits[0].deadline = uint64(block.timestamp - 1);

        bytes memory fullData = _buildPermitCallData(callData, permits);

        vm.prank(user2);
        vm.expectRevert("ERC20Permit: expired deadline");
        (bool success, ) = address(proxy).call(fullData);
        require(!success);
    }
}
