// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IRouterPermitFee} from "./IRouterPermitFee.sol";

interface ICombineRouter is IUniswapV2Router02, IRouterPermitFee {}
