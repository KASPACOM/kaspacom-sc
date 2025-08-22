// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {Utils} from "../../scripts/swap/Utils.sol";
import {Helper} from "./utils/Helper.sol";

contract FactoryTests is TestFoundry, Utils, Helper {
    IUniswapV2Factory factory;

    function setUp() public {
        factory = deployFactory(address(this));
    }

    function test_isInitialized() public view {
        assertEq(factory.feeTo(), address(0));
        assertEq(factory.feeToSetter(), address(this));
        assertEq(factory.allPairsLength(), 0);
    }

    function test_createPair(address token0, address token1) public {
        vm.assume(
            token0 != token1 && token0 != address(0) && token1 != address(0)
        );

        (address tokenA, address tokenB) = token0 < token1
            ? (token0, token1)
            : (token1, token0);

        address create2address = getUniswapV2PairAddress(
            factory,
            tokenA,
            tokenB
        );

        vm.expectEmit(true, true, true, true);
        emit IUniswapV2Factory.PairCreated(tokenA, tokenB, create2address, 1);
        factory.createPair(token0, token1);
        assertEq(factory.getPair(token0, token1), create2address);
        assertEq(factory.getPair(token1, token0), create2address);
        assertEq(factory.allPairs(0), create2address);
    }

    function test_createPair_IdenticalAddresses(address token) public {
        vm.assume(token != address(0));
        vm.expectRevert("UniswapV2: IDENTICAL_ADDRESSES");
        factory.createPair(token, token);
    }

    function test_createPair_ZeroAddress(address token) public {
        vm.assume(token != address(0));
        vm.expectRevert("UniswapV2: ZERO_ADDRESS");
        factory.createPair(token, address(0));
    }

    function test_createPair_PairExists(address token0, address token1) public {
        vm.assume(
            token0 != token1 && token0 != address(0) && token1 != address(0)
        );
        factory.createPair(token0, token1);
        vm.expectRevert("UniswapV2: PAIR_EXISTS");
        factory.createPair(token0, token1);
    }

    function test_setFeeTo(address other) public {
        vm.assume(other != address(this));
        factory.setFeeTo(other);
        assertEq(factory.feeTo(), other);
        assertEq(factory.feeToSetter(), address(this));
    }

    function test_setFeeTo_Unauthorized(address other) public {
        vm.assume(other != address(this));
        vm.prank(other);
        vm.expectRevert("UniswapV2: FORBIDDEN");
        factory.setFeeTo(other);
    }

    function test_setFeeToSetter(address other) public {
        vm.assume(other != address(this));
        factory.setFeeToSetter(other);
        assertEq(factory.feeTo(), address(0));
        assertEq(factory.feeToSetter(), other);
    }

    function test_setFeeToSetter_Unauthorized(address other) public {
        vm.assume(other != address(this));
        vm.prank(other);
        vm.expectRevert("UniswapV2: FORBIDDEN");
        factory.setFeeToSetter(other);
    }

    function test_setFeeToSetter_ToOther(address other) public {
        vm.assume(other != address(this));
        factory.setFeeTo(other);
        factory.setFeeToSetter(other);
        assertEq(factory.feeToSetter(), other);
        assertEq(factory.feeTo(), other);
        vm.expectRevert("UniswapV2: FORBIDDEN");
        factory.setFeeToSetter(other);
    }
}
