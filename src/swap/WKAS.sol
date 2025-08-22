// SPDX-License-Identifier: MIT
pragma solidity =0.6.6;

import {WETH9} from "@uniswap/v2-periphery/contracts/test/WETH9.sol";
import {IWETH} from "@uniswap/v2-periphery/contracts/interfaces/IWETH.sol";

interface IERC20 {
    event Transfer(address indexed from, address indexed to, uint256 value);

    event Approval(
        address indexed owner,
        address indexed spender,
        uint256 value
    );

    function totalSupply() external view returns (uint256);

    function balanceOf(address account) external view returns (uint256);

    function transfer(address to, uint256 value) external returns (bool);

    function allowance(
        address owner,
        address spender
    ) external view returns (uint256);

    function approve(address spender, uint256 value) external returns (bool);

    function transferFrom(
        address from,
        address to,
        uint256 value
    ) external returns (bool);
}

interface IWKAS {
    function deposit() external payable;

    function transfer(address to, uint value) external returns (bool);

    function withdraw(uint) external;
}

interface IWKAS20 is IWKAS, IERC20 {
    function transfer(
        address to,
        uint value
    ) external override(IERC20, IWKAS) returns (bool);
}

contract WKAS is WETH9 {
    constructor() public {
        name = "Wrapped KAS";
        symbol = "WKAS";
        decimals = 18;
    }
}