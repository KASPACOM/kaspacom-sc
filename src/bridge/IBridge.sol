// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IOracleConsumer} from "../common/IOracleConsumer.sol";

interface IBridge is IOracleConsumer {
    event Sent(
        address indexed token, address indexed sender, address indexed recipient, uint256 amount, uint64 destChainId
    );

    event Receive(
        IERC20 indexed original, IERC20 indexed local, address indexed recipient, uint256 amount, uint64 destChainId
    );

    event TokenAllowed(uint256 indexed foreignChainId, IERC20 indexed foreign, IERC20 indexed local);

    struct Transfer {
        IERC20 origin;
        address recipient;
        uint256 amount;
        address source;
        uint64 sourceChainId;
        uint64 destChainId;
    }

    function transferTo(address token, uint256 amount, address recipient, uint64 destChainId) external;

    function allowToken(uint64 foreignChainId, IERC20 foreign, IERC20 local) external;
}
