// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {console} from "forge-std/Script.sol";
import {Utils} from "./Utils.sol";
import {IUniswapV2Factory} from "@uniswap/v2-core/contracts/interfaces/IUniswapV2Factory.sol";
import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IWETH} from "@uniswap/v2-periphery/contracts/interfaces/IWETH.sol";

contract DeployUniswapV2 is Utils {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployerAddress = vm.addr(deployerPrivateKey);

        vm.startBroadcast(deployerPrivateKey);

        IWETH weth = deployWKAS();
        IUniswapV2Factory factory = deployFactory(deployerAddress);
        IUniswapV2Router02 router = deployRouter(
            address(factory),
            address(weth)
        );

        vm.stopBroadcast();

        console.log("WETH deployed to:", address(weth));
        console.log("Factory deployed to:", address(factory));
        console.log("Router deployed to:", address(router));
    }
}
