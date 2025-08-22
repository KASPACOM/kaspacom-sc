// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IERC20} from "@uniswap/v2-periphery/contracts/interfaces/IERC20.sol";
import {IWETH} from "@uniswap/v2-periphery/contracts/interfaces/IWETH.sol";

interface IWETH20 is IWETH, IERC20 {
    function transfer(
        address to,
        uint256 value
    ) external override(IWETH, IERC20) returns (bool);
}
