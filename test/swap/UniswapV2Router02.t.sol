// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {IUniswapV2Pair} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Pair.sol";
import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IWETH} from "@uniswap/v2-periphery/contracts/interfaces/IWETH.sol";
import {IERC20} from "@uniswap/v2-periphery/contracts/interfaces/IERC20.sol";
import {Utils} from "../../scripts/swap/Utils.sol";
import {Helper} from "./utils/Helper.sol";
import {ERC20Mintable} from "./utils/ERC20Mintable.sol";
import {ERC20Deflatable} from "./utils/ERC20Deflatable.sol";

contract RouterTests is TestFoundry, Utils, Helper {
    ERC20Mintable token0;
    ERC20Mintable token1;

    ERC20Deflatable dtt;

    IWETH weth;

    IUniswapV2Factory factory;
    IUniswapV2Router02 router;
    IUniswapV2Pair pair;

    uint256 constant MINIMUM_LIQUIDITY = 10 ** 3;
    uint256 constant TOKEN_AMOUNT = 10 ether;
    uint256 constant ETH_AMOUNT = 5 ether;

    function setUp() public {
        factory = deployFactory(address(this));
        weth = deployWKAS();
        router = deployRouter(address(factory), address(weth));

        token0 = new ERC20Mintable("Token0", "T0", 8, 0, address(this));
        token1 = new ERC20Mintable("Token1", "T1", 8, 0, address(this));
        dtt = new ERC20Deflatable(10_000 ether, 100);

        uint256 initialMintAmount = 1_000_000 ether;
        token0.mint(address(this), initialMintAmount);
        token1.mint(address(this), initialMintAmount);

        factory.createPair(address(token0), address(token1));
        pair = IUniswapV2Pair(
            factory.getPair(address(token0), address(token1))
        );

        token0.approve(address(router), type(uint256).max);
        token1.approve(address(router), type(uint256).max);
    }

    function test_quote() public {
        assertEq(router.quote(1, 100, 200), 2, "Quote calculation incorrect");
        assertEq(router.quote(2, 200, 100), 1, "Quote calculation incorrect");

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_AMOUNT");
        router.quote(0, 100, 200);

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_LIQUIDITY");
        router.quote(1, 0, 200);

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_LIQUIDITY");
        router.quote(1, 100, 0);
    }

    function test_getAmountOut() public {
        assertEq(
            router.getAmountOut(2, 100, 100),
            1,
            "getAmountOut calculation incorrect"
        );

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_INPUT_AMOUNT");
        router.getAmountOut(0, 100, 100);

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_LIQUIDITY");
        router.getAmountOut(2, 0, 100);

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_LIQUIDITY");
        router.getAmountOut(2, 100, 0);
    }

    function test_getAmountIn() public {
        assertEq(
            router.getAmountIn(1, 100, 100),
            2,
            "getAmountIn calculation incorrect"
        );

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_OUTPUT_AMOUNT");
        router.getAmountIn(0, 100, 100);

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_LIQUIDITY");
        router.getAmountIn(1, 0, 100);

        vm.expectRevert("UniswapV2Library: INSUFFICIENT_LIQUIDITY");
        router.getAmountIn(1, 100, 0);
    }

    function test_getAmountsOut() public {
        addLiquidity(1000 * 10 ** 18, 1000 * 10 ** 18);

        address[] memory path = new address[](2);
        path[0] = address(token0);
        path[1] = address(token1);

        uint256[] memory amounts = router.getAmountsOut(TOKEN_AMOUNT, path);

        assertEq(amounts.length, 2, "Path length incorrect");
        assertEq(amounts[0], TOKEN_AMOUNT, "Input amount incorrect");
        assertTrue(amounts[1] > 0, "Output amount should be greater than 0");
    }

    function test_getAmountsIn() public {
        addLiquidity(1000 * 10 ** 18, 1000 * 10 ** 18);

        address[] memory path = new address[](2);
        path[0] = address(token0);
        path[1] = address(token1);

        uint256[] memory amounts = router.getAmountsIn(TOKEN_AMOUNT, path);

        assertEq(amounts.length, 2, "Path length incorrect");
        assertEq(amounts[1], TOKEN_AMOUNT, "Output amount incorrect");
        assertTrue(amounts[0] > 0, "Input amount should be greater than 0");
    }

    function test_addLiquidity() public {
        uint256 token0Amount = TOKEN_AMOUNT * 100;
        uint256 token1Amount = TOKEN_AMOUNT * 100;

        uint256 expectedLiquidity = sqrt(token0Amount * token1Amount) -
            MINIMUM_LIQUIDITY;

        (
            uint256 actualToken0,
            uint256 actualToken1,
            uint256 actualLiquidity
        ) = router.addLiquidity(
                address(token0),
                address(token1),
                token0Amount,
                token1Amount,
                0,
                0,
                address(this),
                block.timestamp + 1
            );

        assertEq(actualToken0, token0Amount, "Token0 amount incorrect");
        assertEq(actualToken1, token1Amount, "Token1 amount incorrect");
        assertEq(
            actualLiquidity,
            expectedLiquidity,
            "Liquidity amount incorrect"
        );
    }

    function test_addLiquidityETH() public {
        uint256 tokenAmount = TOKEN_AMOUNT * 100;
        uint256 ethAmount = ETH_AMOUNT * 10;

        token0.approve(address(router), tokenAmount);

        (
            uint256 actualToken,
            uint256 actualETH,
            uint256 actualLiquidity
        ) = router.addLiquidityETH{value: ethAmount}(
                address(token0),
                tokenAmount,
                0,
                0,
                address(this),
                block.timestamp + 1
            );

        assertEq(actualToken, tokenAmount, "Token amount incorrect");
        assertEq(actualETH, ethAmount, "ETH amount incorrect");
        assertTrue(actualLiquidity > 0, "Liquidity should be greater than 0");
    }

    function test_removeLiquidity() public {
        uint256 token0Amount = TOKEN_AMOUNT * 100;
        uint256 token1Amount = TOKEN_AMOUNT * 400;

        (, , uint256 liquidity) = addLiquidity(token0Amount, token1Amount);

        token0.approve(address(router), type(uint256).max);
        token1.approve(address(router), type(uint256).max);
        pair.approve(address(router), type(uint256).max);

        (uint256 amount0, uint256 amount1) = router.removeLiquidity(
            address(token0),
            address(token1),
            liquidity,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        assertTrue(amount0 > 0, "Token0 amount should be greater than 0");
        assertTrue(amount1 > 0, "Token1 amount should be greater than 0");
    }

    function test_removeLiquidityETH() public {
        uint256 tokenAmount = TOKEN_AMOUNT * 100;
        uint256 ethAmount = ETH_AMOUNT * 4;

        (, , uint256 liquidity) = router.addLiquidityETH{value: ethAmount}(
            address(token0),
            tokenAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        address pairAddress = factory.getPair(address(token0), address(weth));
        IUniswapV2Pair tokenWethPair = IUniswapV2Pair(pairAddress);

        tokenWethPair.approve(address(router), type(uint256).max);

        (uint256 amountToken, uint256 amountETH) = router.removeLiquidityETH(
            address(token0),
            liquidity,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        assertTrue(amountToken > 0, "Token amount should be greater than 0");
        assertTrue(amountETH > 0, "ETH amount should be greater than 0");
    }

    function test_swapExactTokensForTokens() public {
        uint256 token0Amount = TOKEN_AMOUNT * 5;
        uint256 token1Amount = TOKEN_AMOUNT * 10;

        addLiquidity(token0Amount, token1Amount);

        uint256 swapAmount = TOKEN_AMOUNT;
        token0.approve(address(router), swapAmount);

        address[] memory path = new address[](2);
        path[0] = address(token0);
        path[1] = address(token1);

        uint256 expectedOutputAmount = router.getAmountOut(
            swapAmount,
            token0Amount,
            token1Amount
        );

        uint256[] memory amounts = router.swapExactTokensForTokens(
            swapAmount,
            0,
            path,
            address(this),
            block.timestamp + 1
        );

        assertEq(amounts[0], swapAmount, "Input amount incorrect");
        assertEq(amounts[1], expectedOutputAmount, "Output amount incorrect");
    }

    function test_swapTokensForExactTokens() public {
        uint256 token0Amount = TOKEN_AMOUNT * 5;
        uint256 token1Amount = TOKEN_AMOUNT * 10;

        addLiquidity(token0Amount, token1Amount);

        uint256 outputAmount = TOKEN_AMOUNT / 10;
        uint256 expectedInputAmount = router.getAmountIn(
            outputAmount,
            token0Amount,
            token1Amount
        );

        token0.approve(address(router), expectedInputAmount * 2);

        address[] memory path = new address[](2);
        path[0] = address(token0);
        path[1] = address(token1);

        uint256[] memory amounts = router.swapTokensForExactTokens(
            outputAmount,
            type(uint256).max,
            path,
            address(this),
            block.timestamp + 1
        );

        assertEq(amounts[0], expectedInputAmount, "Input amount incorrect");
        assertEq(amounts[1], outputAmount, "Output amount incorrect");
    }

    function test_swapExactETHForTokens() public {
        uint256 tokenAmount = TOKEN_AMOUNT * 10;
        uint256 ethAmount = ETH_AMOUNT;

        addLiquidityETH(tokenAmount, ethAmount);

        uint256 swapAmount = ETH_AMOUNT / 5;

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(token0);

        uint256[] memory amounts = router.swapExactETHForTokens{
            value: swapAmount
        }(0, path, address(this), block.timestamp + 1);

        assertEq(amounts[0], swapAmount, "ETH input amount incorrect");
        assertTrue(amounts[1] > 0, "Token output should be greater than 0");
    }

    function test_swapTokensForExactETH() public {
        uint256 tokenAmount = TOKEN_AMOUNT * 5;
        uint256 ethAmount = ETH_AMOUNT * 2;

        factory.createPair(address(weth), address(token0));

        token0.approve(address(router), type(uint256).max);
        weth.deposit{value: ethAmount}();
        IERC20(address(weth)).approve(address(router), type(uint256).max);

        router.addLiquidity(
            address(token0),
            address(weth),
            tokenAmount,
            ethAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        uint256 ethOutAmount = ETH_AMOUNT / 10;

        address[] memory path = new address[](2);
        path[0] = address(token0);
        path[1] = address(weth);

        uint256[] memory amounts = router.swapTokensForExactETH(
            ethOutAmount,
            type(uint256).max,
            path,
            address(this),
            block.timestamp + 1
        );

        assertTrue(amounts[0] > 0, "Token input should be greater than 0");
        assertEq(amounts[1], ethOutAmount, "ETH output amount incorrect");
    }

    function test_swapExactTokensForETH() public {
        uint256 tokenAmount = TOKEN_AMOUNT * 5;
        uint256 ethAmount = ETH_AMOUNT * 2;

        factory.createPair(address(weth), address(token0));

        token0.approve(address(router), type(uint256).max);
        weth.deposit{value: ethAmount}();
        IERC20(address(weth)).approve(address(router), type(uint256).max);

        router.addLiquidity(
            address(token0),
            address(weth),
            tokenAmount,
            ethAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        uint256 swapAmount = TOKEN_AMOUNT;

        address[] memory path = new address[](2);
        path[0] = address(token0);
        path[1] = address(weth);

        uint256[] memory amounts = router.swapExactTokensForETH(
            swapAmount,
            0,
            path,
            address(this),
            block.timestamp + 1
        );

        assertEq(amounts[0], swapAmount, "Token input amount incorrect");
        assertTrue(amounts[1] > 0, "ETH output should be greater than 0");
    }

    function test_swapETHForExactTokens() public {
        uint256 tokenAmount = TOKEN_AMOUNT * 10;
        uint256 ethAmount = ETH_AMOUNT;

        addLiquidityETH(tokenAmount, ethAmount);

        uint256 outputAmount = TOKEN_AMOUNT;

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(token0);

        uint256[] memory amounts = router.swapETHForExactTokens{
            value: ETH_AMOUNT * 2
        }(outputAmount, path, address(this), block.timestamp + 1);

        assertTrue(amounts[0] > 0, "ETH input should be greater than 0");
        assertEq(amounts[1], outputAmount, "Token output amount incorrect");
    }

    function test_removeLiquidityETHSupportingFeeOnTransferTokens() public {
        factory.createPair(address(dtt), address(weth));
        IUniswapV2Pair feeOnTransferPair = IUniswapV2Pair(
            factory.getPair(address(dtt), address(weth))
        );

        uint256 dttAmount = TOKEN_AMOUNT;
        uint256 ethAmount = ETH_AMOUNT * 4;

        dtt.approve(address(router), dttAmount * 2);

        (, , uint256 liquidity) = router.addLiquidityETH{value: ethAmount}(
            address(dtt),
            dttAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        feeOnTransferPair.approve(address(router), liquidity);

        uint256 dttInPair = dtt.balanceOf(address(feeOnTransferPair));
        uint256 wethInPair = IERC20(address(weth)).balanceOf(
            address(feeOnTransferPair)
        );

        uint256 naiveDttExpected = (dttInPair * liquidity) /
            feeOnTransferPair.totalSupply();
        uint256 wethExpected = (wethInPair * liquidity) /
            feeOnTransferPair.totalSupply();

        uint256 ethBalanceBefore = address(this).balance;

        router.removeLiquidityETHSupportingFeeOnTransferTokens(
            address(dtt),
            liquidity,
            naiveDttExpected,
            wethExpected,
            address(this),
            block.timestamp + 1
        );

        uint256 ethReceived = address(this).balance - ethBalanceBefore;
        assertTrue(ethReceived > 0, "ETH amount should be greater than 0");
    }

    function test_swapExactTokensForTokensSupportingFeeOnTransferTokens()
        public
    {
        factory.createPair(address(dtt), address(weth));

        uint256 dttBaseAmount = TOKEN_AMOUNT * 5;
        uint256 dttAmount = dttBaseAmount + (dttBaseAmount / 99);
        uint256 ethAmount = ETH_AMOUNT * 2;

        dtt.approve(address(router), dttAmount * 2);

        router.addLiquidityETH{value: ethAmount}(
            address(dtt),
            dttAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        uint256 swapAmount = TOKEN_AMOUNT;
        dtt.approve(address(router), swapAmount * 2);

        address[] memory path = new address[](2);
        path[0] = address(dtt);
        path[1] = address(weth);

        uint256 ethBalanceBefore = IERC20(address(weth)).balanceOf(
            address(this)
        );

        router.swapExactTokensForTokensSupportingFeeOnTransferTokens(
            swapAmount,
            0,
            path,
            address(this),
            block.timestamp + 1
        );

        uint256 ethReceived = IERC20(address(weth)).balanceOf(address(this)) -
            ethBalanceBefore;
        assertTrue(ethReceived > 0, "WETH amount should be greater than 0");
    }

    function test_swapExactETHForTokensSupportingFeeOnTransferTokens() public {
        factory.createPair(address(dtt), address(weth));

        uint256 dttBaseAmount = TOKEN_AMOUNT * 10;
        uint256 dttAmount = dttBaseAmount + (dttBaseAmount / 99);
        uint256 ethAmount = ETH_AMOUNT;

        dtt.approve(address(router), dttAmount * 2);

        router.addLiquidityETH{value: ethAmount}(
            address(dtt),
            dttAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        uint256 swapAmount = ETH_AMOUNT / 5;

        address[] memory path = new address[](2);
        path[0] = address(weth);
        path[1] = address(dtt);

        uint256 dttBalanceBefore = dtt.balanceOf(address(this));

        router.swapExactETHForTokensSupportingFeeOnTransferTokens{
            value: swapAmount
        }(0, path, address(this), block.timestamp + 1);

        uint256 dttReceived = dtt.balanceOf(address(this)) - dttBalanceBefore;
        assertTrue(dttReceived > 0, "DTT amount should be greater than 0");
    }

    function test_swapExactTokensForETHSupportingFeeOnTransferTokens() public {
        factory.createPair(address(dtt), address(weth));

        uint256 dttBaseAmount = TOKEN_AMOUNT * 5;
        uint256 dttAmount = dttBaseAmount + (dttBaseAmount / 99);
        uint256 ethAmount = ETH_AMOUNT * 2;

        dtt.approve(address(router), dttAmount * 2);

        router.addLiquidityETH{value: ethAmount}(
            address(dtt),
            dttAmount,
            0,
            0,
            address(this),
            block.timestamp + 1
        );

        uint256 swapAmount = TOKEN_AMOUNT;
        dtt.approve(address(router), swapAmount * 2);

        address[] memory path = new address[](2);
        path[0] = address(dtt);
        path[1] = address(weth);

        uint256 ethBalanceBefore = address(this).balance;

        router.swapExactTokensForETHSupportingFeeOnTransferTokens(
            swapAmount,
            0,
            path,
            address(this),
            block.timestamp + 1
        );

        uint256 ethReceived = address(this).balance - ethBalanceBefore;
        assertTrue(ethReceived > 0, "ETH amount should be greater than 0");
    }

    function addLiquidity(
        uint256 token0Amount,
        uint256 token1Amount
    ) internal returns (uint256 amount0, uint256 amount1, uint256 liquidity) {
        token0.approve(address(router), token0Amount);
        token1.approve(address(router), token1Amount);

        return
            router.addLiquidity(
                address(token0),
                address(token1),
                token0Amount,
                token1Amount,
                0,
                0,
                address(this),
                block.timestamp + 1
            );
    }

    function addLiquidityETH(
        uint256 tokenAmount,
        uint256 ethAmount
    )
        internal
        returns (uint256 amountToken, uint256 amountETH, uint256 liquidity)
    {
        token0.approve(address(router), tokenAmount);

        return
            router.addLiquidityETH{value: ethAmount}(
                address(token0),
                tokenAmount,
                0,
                0,
                address(this),
                block.timestamp + 1
            );
    }

    function sqrt(uint256 y) internal pure returns (uint256 z) {
        if (y > 3) {
            z = y;
            uint256 x = y / 2 + 1;
            while (x < z) {
                z = x;
                x = (y / x + x) / 2;
            }
        } else if (y != 0) {
            z = 1;
        }
    }

    receive() external payable {}
}
