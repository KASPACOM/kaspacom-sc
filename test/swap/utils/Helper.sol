// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {IUniswapV2ERC20} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2ERC20.sol";
import {CommonBase} from "forge-std/Base.sol";

contract Helper is CommonBase {
    function getUniswapV2PairAddress(
        IUniswapV2Factory factory,
        address token0,
        address token1
    ) internal view returns (address create2Address) {
        bytes32 salt = keccak256(abi.encodePacked(token0, token1));
        bytes memory bytecode = abi.encodePacked(
            vm.getCode("UniswapV2Pair.sol:UniswapV2Pair")
        );
        bytes32 hash = keccak256(
            abi.encodePacked(
                bytes1(0xff),
                address(factory),
                salt,
                keccak256(bytecode)
            )
        );

        return address(uint160(uint256(hash)));
    }

    function getVRSForERC20Permit(
        IUniswapV2ERC20 token,
        uint256 ownerPK,
        address owner,
        address spender,
        uint256 approvalAmount,
        uint256 deadline
    ) internal view returns (uint8 v, bytes32 r, bytes32 s) {
        bytes32 digest = keccak256(
            abi.encodePacked(
                "\x19\x01",
                token.DOMAIN_SEPARATOR(),
                keccak256(
                    abi.encode(
                        token.PERMIT_TYPEHASH(),
                        owner,
                        spender,
                        approvalAmount,
                        token.nonces(owner),
                        deadline
                    )
                )
            )
        );
        (v, r, s) = vm.sign(ownerPK, digest);
    }
}
