// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {OwnableUpgradeable} from "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";

import {IBridge} from "./IBridge.sol";
import {IOracle} from "../common/IOracle.sol";

import {Errors} from "./Errors.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

contract Bridge is OwnableUpgradeable, UUPSUpgradeable, IBridge {
    using SafeERC20 for IERC20;

    IOracle public oracle;

    mapping(uint64 => mapping(IERC20 => IERC20)) public allowedSourceList;

    function initialize(IOracle _oracle, address _owner) public initializer {
        oracle = _oracle;
        __Ownable_init(_owner);
        __UUPSUpgradeable_init();
    }

    modifier onlyOracle() {
        require(msg.sender == address(oracle), Errors.NOT_ORACLE);
        _;
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}

    function transferTo(address token, uint256 amount, address recipient, uint64 destChainId) external {
        IERC20(token).safeTransferFrom(msg.sender, address(this), amount);
        emit Sent(token, msg.sender, recipient, amount, destChainId);

        IOracle(oracle).request(
            abi.encode(
                Transfer(IERC20(token), recipient, amount, address(this), uint64(block.chainid), uint64(destChainId))
            ),
            ReqType.CROSS
        );
    }

    function response(bytes32, bytes calldata body) external onlyOracle {
        Transfer memory tData = abi.decode(body, (Transfer));

        require(tData.source == address(this), Errors.NOT_BRIDGE);

        require(tData.destChainId == block.chainid, Errors.CHAIN_MISMATCH);

        IERC20 local = allowedSourceList[tData.sourceChainId][IERC20(tData.origin)];

        local.safeTransfer(tData.recipient, tData.amount);

        emit Receive(tData.origin, local, tData.recipient, tData.amount, tData.destChainId);
    }

    function allowToken(uint64 foreignChainId, IERC20 foreign, IERC20 local) external onlyOwner {
        allowedSourceList[foreignChainId][foreign] = local;
        emit TokenAllowed(foreignChainId, foreign, local);
    }

    function setOracle(IOracle _oracle) external onlyOwner {
        oracle = _oracle;
    }
}
