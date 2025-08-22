// SPDX-License-Identifier: GPL-3.0
pragma solidity ^0.8.13;

import {Script, console} from "forge-std/Script.sol";
import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IWETH} from "@uniswap/v2-periphery/contracts/interfaces/IWETH.sol";
import {IERC20} from "@uniswap/v2-periphery/contracts/interfaces/IERC20.sol";

contract Utils is Script {
    bytes32 constant ORIGINAL_INIT_HASH =
        0x96e8ac4277198ff8b6f785478aa9a39f403cb768dd02cbee326c3e7da348845f;

    function deployFactory(
        address _feeToSetter
    ) internal returns (IUniswapV2Factory factory) {
        bytes memory bytecode = abi.encodePacked(
            vm.getCode("UniswapV2Factory.sol:UniswapV2Factory"),
            abi.encode(_feeToSetter)
        );

        assembly {
            factory := create(0, add(bytecode, 32), mload(bytecode))
        }
    }

    function deployRouter(
        address _factory,
        address _weth
    ) internal returns (IUniswapV2Router02 router) {
        bytes memory pairCode = vm.getCode("UniswapV2Pair.sol:UniswapV2Pair");

        bytes memory patchedRouter = replaceHash(
            vm.getCode("UniswapV2Router02.sol:UniswapV2Router02"),
            ORIGINAL_INIT_HASH,
            keccak256(pairCode)
        );

        bytes memory routerCode = abi.encodePacked(
            patchedRouter,
            abi.encode(_factory, _weth)
        );

        assembly {
            router := create(0, add(routerCode, 32), mload(routerCode))
        }
    }

    function deployWKAS() internal returns (IWETH weth) {
        bytes memory bytecode = abi.encodePacked(vm.getCode("WKAS.sol:WKAS"));
        assembly {
            weth := create(0, add(bytecode, 32), mload(bytecode))
        }
    }

    function replaceHash(
        bytes memory code,
        bytes32 originalHash,
        bytes32 newHash
    ) public pure returns (bytes memory) {
        uint256 patternLength = 32;

        if (code.length < patternLength) {
            return code;
        }

        bytes memory pattern = abi.encodePacked(originalHash);

        uint256 occurrences = 0;
        for (uint256 i = 0; i <= code.length - patternLength; i++) {
            bool found = true;
            for (uint256 j = 0; j < patternLength; j++) {
                if (code[i + j] != pattern[j]) {
                    found = false;
                    break;
                }
            }
            if (found) {
                occurrences++;
                i += patternLength - 1;
            }
        }

        if (occurrences == 0) {
            return code;
        }

        bytes memory result = new bytes(code.length);

        uint256 srcIndex = 0;
        uint256 dstIndex = 0;
        bytes memory replacement = abi.encodePacked(newHash);

        while (srcIndex < code.length) {
            bool found = true;
            if (srcIndex <= code.length - patternLength) {
                for (uint256 j = 0; j < patternLength; j++) {
                    if (code[srcIndex + j] != pattern[j]) {
                        found = false;
                        break;
                    }
                }
            } else {
                found = false;
            }

            if (found) {
                for (uint256 j = 0; j < patternLength; j++) {
                    result[dstIndex + j] = replacement[j];
                }
                srcIndex += patternLength;
                dstIndex += patternLength;
            } else {
                result[dstIndex] = code[srcIndex];
                srcIndex++;
                dstIndex++;
            }
        }

        return result;
    }
}
