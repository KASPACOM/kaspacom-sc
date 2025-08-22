// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Test as TestFoundry, console} from "forge-std/Test.sol";
import {IERC20} from "@uniswap/v2-periphery/contracts/interfaces/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

contract ERC20Deflatable is ERC20 {
    uint256 internal immutable BURN_BPS;

    constructor(
        uint256 _totalSupply,
        uint256 _burnBps
    ) ERC20("Deflating Test Token", "DTT") {
        BURN_BPS = _burnBps;
        _mint(msg.sender, _totalSupply);
    }

    function transfer(
        address to,
        uint256 value
    ) public override returns (bool) {
        uint256 burnAmount = (value * BURN_BPS) / 10000;
        uint256 transferAmount = value - burnAmount;

        super.transfer(to, transferAmount);
        _burn(_msgSender(), burnAmount);

        return true;
    }

    function transferFrom(
        address from,
        address to,
        uint256 value
    ) public override returns (bool) {
        uint256 burnAmount = (value * BURN_BPS) / 10000;
        uint256 transferAmount = value - burnAmount;

        super.transferFrom(from, to, transferAmount);
        _burn(from, burnAmount);

        return true;
    }
}
