// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IERC20} from "@uniswap/v2-periphery/contracts/interfaces/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {ERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/ERC20Permit.sol";

contract ERC20Mintable is ERC20, ERC20Permit {
    uint8 private immutable _decimals;

    constructor(
        string memory name,
        string memory symbol,
        uint8 decimalsValue,
        uint256 initialSupply,
        address recipient
    ) ERC20(name, symbol) ERC20Permit(name) {
        _decimals = decimalsValue;
        _mint(recipient, initialSupply);
    }

    function mint(address to, uint256 amount) public {
        _mint(to, amount);
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }
}
