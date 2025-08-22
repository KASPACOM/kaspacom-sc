// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IUniswapV2Pair} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Pair.sol";
import {IERC20} from "@uniswap/v2-periphery/contracts/interfaces/IERC20.sol";
import {IWETH20} from "../../src/swap/interface/IWETH20.sol";
import {Utils} from "../../scripts/swap/Utils.sol";
import {ERC20Mintable} from "./utils/ERC20Mintable.sol";

contract UniswapV2Test is TestFoundry, Utils {
    IUniswapV2Factory factory;
    IUniswapV2Router02 router;
    ERC20Mintable testToken;
    IWETH20 weth;

    address alice = vm.addr(1);
    address bob = vm.addr(2);

    uint256 constant INITIAL_ETH_BALANCE = 10_000 ether;
    uint256 constant INITIAL_TOKEN_BALANCE = 1_000_000 ether;
    uint256 constant INITIAL_WETH_DEPOSIT = 5_000 ether;
    uint256 constant ETH_PRICE = 1500;
    uint256 constant LIQUIDITY_TOKEN_AMOUNT = 7_770 ether;
    uint256 constant LIQUIDITY_WETH_AMOUNT = LIQUIDITY_TOKEN_AMOUNT / ETH_PRICE;
    uint256 constant SWAP_AMOUNT = 1000 ether;
    uint256 constant SWAP_ETH_AMOUNT = 1 ether;

    function setUp() public {
        vm.deal(alice, INITIAL_ETH_BALANCE);
        vm.deal(bob, INITIAL_ETH_BALANCE);

        factory = deployFactory(alice);
        weth = IWETH20(address(deployWKAS()));
        router = deployRouter(address(factory), address(weth));
        testToken = new ERC20Mintable("TestToken", "TT", 8, 0, alice);

        testToken.mint(alice, INITIAL_TOKEN_BALANCE);
        testToken.mint(bob, INITIAL_TOKEN_BALANCE);

        vm.startPrank(alice);
        weth.deposit{value: INITIAL_WETH_DEPOSIT}();
        weth.approve(address(router), type(uint256).max);
        testToken.approve(address(router), type(uint256).max);
        vm.stopPrank();
    }

    function test_addLiquidity() public {
        vm.startPrank(alice);

        (uint256 amountToken, uint256 amountWETH, uint256 liquidity) = router
            .addLiquidity(
                address(testToken),
                address(weth),
                LIQUIDITY_TOKEN_AMOUNT,
                LIQUIDITY_WETH_AMOUNT,
                0,
                0,
                alice,
                block.timestamp + 1 minutes
            );

        assertEq(
            amountToken,
            LIQUIDITY_TOKEN_AMOUNT,
            "Returned token amount mismatch"
        );
        assertEq(
            amountWETH,
            LIQUIDITY_WETH_AMOUNT,
            "Returned WETH amount mismatch"
        );
        assertGt(liquidity, 0, "Liquidity should be > 0");

        address pairAddress = factory.getPair(
            address(testToken),
            address(weth)
        );

        require(pairAddress != address(0), "Pair not created");

        IUniswapV2Pair tokenWethPair = IUniswapV2Pair(pairAddress);

        assertEq(
            testToken.balanceOf(pairAddress),
            amountToken,
            "Pair token balance mismatch"
        );
        assertEq(
            weth.balanceOf(pairAddress),
            amountWETH,
            "Pair WETH balance mismatch"
        );

        assertEq(
            tokenWethPair.balanceOf(alice),
            liquidity,
            "Alice LP balance mismatch"
        );

        vm.stopPrank();
    }

    function test_swapExactTokensForWETH() public {
        test_addLiquidity();

        vm.startPrank(alice);

        uint256 wethBalanceBefore = weth.balanceOf(alice);

        address[] memory path = new address[](2);
        path[0] = address(testToken);
        path[1] = address(weth);

        uint256[] memory expectedAmounts = router.getAmountsOut(
            SWAP_AMOUNT,
            path
        );
        uint256 expectedWETHOut = expectedAmounts[1];

        uint256[] memory amounts = router.swapExactTokensForTokens(
            SWAP_AMOUNT,
            0,
            path,
            alice,
            block.timestamp + 1 minutes
        );

        assertEq(amounts[0], SWAP_AMOUNT, "Input amount mismatch");
        assertEq(amounts[1], expectedWETHOut, "Output WETH amount mismatch");

        uint256 wethBalanceAfter = weth.balanceOf(alice);
        assertEq(
            wethBalanceAfter,
            wethBalanceBefore + expectedWETHOut,
            "WETH balance incorrect"
        );

        vm.stopPrank();
    }

    function test_swapExactWETHForTokens() public {
        test_addLiquidity();

        vm.startPrank(alice);

        uint256 tokenBalanceBefore = testToken.balanceOf(alice);

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(testToken);

        uint256[] memory expectedAmounts = router.getAmountsOut(
            SWAP_AMOUNT,
            path
        );
        uint256 expectedTokenOut = expectedAmounts[1];

        uint256[] memory amounts = router.swapExactTokensForTokens(
            SWAP_AMOUNT,
            0,
            path,
            alice,
            block.timestamp + 1 minutes
        );

        assertEq(amounts[0], SWAP_AMOUNT, "Input amount mismatch");
        assertEq(amounts[1], expectedTokenOut, "Output token amount mismatch");

        uint256 tokenBalanceAfter = testToken.balanceOf(alice);
        assertEq(
            tokenBalanceAfter,
            tokenBalanceBefore + expectedTokenOut,
            "Token balance incorrect"
        );

        vm.stopPrank();
    }

    function test_getAmountsOut() public {
        test_addLiquidity();

        address[] memory path = new address[](2);
        path[0] = address(testToken);
        path[1] = address(weth);

        uint256[] memory amounts = router.getAmountsOut(SWAP_AMOUNT, path);

        assertEq(amounts[0], SWAP_AMOUNT);
        assertGt(amounts[1], 0);

        address[] memory reversePath = new address[](2);
        reversePath[0] = address(weth);
        reversePath[1] = address(testToken);

        uint256[] memory reversedAmounts = router.getAmountsOut(
            amounts[1],
            reversePath
        );

        assertEq(reversedAmounts[0], amounts[1]);
        assertLt(reversedAmounts[1], SWAP_AMOUNT);
    }

    function test_removeLiquidity() public {
        test_addLiquidity();

        vm.startPrank(alice);

        address pairAddress = factory.getPair(
            address(testToken),
            address(weth)
        );
        require(pairAddress != address(0), "Pair should exist");

        IUniswapV2Pair pair = IUniswapV2Pair(pairAddress);
        uint256 liquidityAmount = pair.balanceOf(alice);
        require(liquidityAmount > 0, "Alice should have LP tokens");

        uint256 tokenBalanceBefore = testToken.balanceOf(alice);
        uint256 wethBalanceBefore = weth.balanceOf(alice);

        pair.approve(address(router), liquidityAmount);

        (uint256 amountToken, uint256 amountWETH) = router.removeLiquidity(
            address(testToken),
            address(weth),
            liquidityAmount,
            0,
            0,
            alice,
            block.timestamp + 1 minutes
        );

        assertGt(amountToken, 0, "Returned token amount should be > 0");
        assertGt(amountWETH, 0, "Returned WETH amount should be > 0");

        uint256 tokenBalanceAfter = testToken.balanceOf(alice);
        uint256 wethBalanceAfter = weth.balanceOf(alice);

        assertEq(
            tokenBalanceAfter,
            tokenBalanceBefore + amountToken,
            "Token balance incorrect after removal"
        );
        assertEq(
            wethBalanceAfter,
            wethBalanceBefore + amountWETH,
            "WETH balance incorrect after removal"
        );

        assertEq(pair.balanceOf(alice), 0, "Alice should have 0 LP tokens");

        vm.stopPrank();
    }

    function test_swapExactETHForTokens() public {
        test_addLiquidity();

        vm.startPrank(alice);

        uint256 tokenBalanceBefore = testToken.balanceOf(alice);
        uint256 ethBalanceBefore = alice.balance;

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(testToken);

        uint256[] memory expectedAmounts = router.getAmountsOut(
            SWAP_ETH_AMOUNT,
            path
        );
        uint256 expectedTokenOut = expectedAmounts[1];

        router.swapExactETHForTokens{value: SWAP_ETH_AMOUNT}(
            0,
            path,
            alice,
            block.timestamp + 1 minutes
        );

        uint256 tokenBalanceAfter = testToken.balanceOf(alice);
        uint256 ethBalanceAfter = alice.balance;

        assertEq(
            tokenBalanceAfter,
            tokenBalanceBefore + expectedTokenOut,
            "Token balance incorrect after ETH swap"
        );

        assertApproxEqAbs(
            ethBalanceAfter,
            ethBalanceBefore - SWAP_ETH_AMOUNT,
            1 ether,
            "ETH balance incorrect after swap"
        );

        vm.stopPrank();
    }

    function test_swapExactTokensForETH() public {
        test_addLiquidity();

        vm.startPrank(alice);

        uint256 tokenBalanceBefore = testToken.balanceOf(alice);
        uint256 ethBalanceBefore = alice.balance;

        address[] memory path = new address[](2);
        path[0] = address(testToken);
        path[1] = address(weth);

        uint256[] memory expectedAmounts = router.getAmountsOut(
            SWAP_AMOUNT,
            path
        );
        uint256 expectedWETHOut = expectedAmounts[1];
        uint256 expectedETHOut = expectedWETHOut;

        router.swapExactTokensForETH(
            SWAP_AMOUNT,
            0,
            path,
            alice,
            block.timestamp + 1 minutes
        );

        uint256 tokenBalanceAfter = testToken.balanceOf(alice);
        uint256 ethBalanceAfter = alice.balance;

        assertEq(
            tokenBalanceAfter,
            tokenBalanceBefore - SWAP_AMOUNT,
            "Token balance incorrect after swap"
        );

        assertApproxEqAbs(
            ethBalanceAfter,
            ethBalanceBefore + expectedETHOut,
            1 ether,
            "ETH balance incorrect after swap"
        );

        vm.stopPrank();
    }

    function test_aliceAddsLiquidityBobSwapsTokensForWETH() public {
        test_addLiquidity();

        vm.startPrank(bob);

        uint256 bobWethBalanceBefore = weth.balanceOf(bob);
        uint256 bobTokenBalanceBefore = testToken.balanceOf(bob);

        testToken.approve(address(router), SWAP_AMOUNT);

        address[] memory path = new address[](2);
        path[0] = address(testToken);
        path[1] = address(weth);

        uint256[] memory expectedAmounts = router.getAmountsOut(
            SWAP_AMOUNT,
            path
        );
        uint256 expectedWETHOut = expectedAmounts[1];

        router.swapExactTokensForTokens(
            SWAP_AMOUNT,
            0,
            path,
            bob,
            block.timestamp + 1 minutes
        );

        uint256 bobWethBalanceAfter = weth.balanceOf(bob);
        uint256 bobTokenBalanceAfter = testToken.balanceOf(bob);

        assertEq(
            bobTokenBalanceAfter,
            bobTokenBalanceBefore - SWAP_AMOUNT,
            "Bob token balance incorrect"
        );
        assertEq(
            bobWethBalanceAfter,
            bobWethBalanceBefore + expectedWETHOut,
            "Bob WETH balance incorrect"
        );

        vm.stopPrank();
    }

    function test_aliceAddsLiquidityAliceAndBobSwap() public {
        test_addLiquidity();

        vm.startPrank(alice);
        uint256 aliceTokenBalanceBefore = testToken.balanceOf(alice);
        uint256 aliceWethBalanceBefore = weth.balanceOf(alice);

        address[] memory pathAlice = new address[](2);
        pathAlice[0] = address(testToken);
        pathAlice[1] = address(weth);

        uint256[] memory expectedAmountsAlice = router.getAmountsOut(
            SWAP_AMOUNT,
            pathAlice
        );
        uint256 expectedWETHOutAlice = expectedAmountsAlice[1];

        router.swapExactTokensForTokens(
            SWAP_AMOUNT,
            0,
            pathAlice,
            alice,
            block.timestamp + 1 minutes
        );

        uint256 aliceTokenBalanceAfter = testToken.balanceOf(alice);
        uint256 aliceWethBalanceAfter = weth.balanceOf(alice);
        assertEq(
            aliceTokenBalanceAfter,
            aliceTokenBalanceBefore - SWAP_AMOUNT,
            "Alice token balance incorrect (1st swap)"
        );
        assertEq(
            aliceWethBalanceAfter,
            aliceWethBalanceBefore + expectedWETHOutAlice,
            "Alice WETH balance incorrect (1st swap)"
        );
        vm.stopPrank();

        vm.startPrank(bob);
        uint256 bobTokenBalanceBefore = testToken.balanceOf(bob);
        uint256 bobWethBalanceBefore = weth.balanceOf(bob);

        testToken.approve(address(router), SWAP_AMOUNT);

        address[] memory pathBob = new address[](2);
        pathBob[0] = address(testToken);
        pathBob[1] = address(weth);

        uint256[] memory expectedAmountsBob = router.getAmountsOut(
            SWAP_AMOUNT,
            pathBob
        );
        uint256 expectedWETHOutBob = expectedAmountsBob[1];

        router.swapExactTokensForTokens(
            SWAP_AMOUNT,
            0,
            pathBob,
            bob,
            block.timestamp + 1 minutes
        );

        uint256 bobTokenBalanceAfter = testToken.balanceOf(bob);
        uint256 bobWethBalanceAfter = weth.balanceOf(bob);
        assertEq(
            bobTokenBalanceAfter,
            bobTokenBalanceBefore - SWAP_AMOUNT,
            "Bob token balance incorrect (2nd swap)"
        );
        assertEq(
            bobWethBalanceAfter,
            bobWethBalanceBefore + expectedWETHOutBob,
            "Bob WETH balance incorrect (2nd swap)"
        );
        vm.stopPrank();
    }
}
