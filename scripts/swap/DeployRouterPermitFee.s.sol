// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.13;

import {Script} from "forge-std/Script.sol";
import {RouterPermitFee, IUniswapV2Router02} from "../../src/swap/RouterPermitFee.sol";
import {console} from "forge-std/console.sol";

contract DeployRouterPermitFee is Script {
    // @dev Pass instance of UniswapV2Router02
    IUniswapV2Router02 uniswapRouter =
        IUniswapV2Router02(0x0000000000000000000000000000000000000000);

    function run() public {
        vm.startBroadcast();
        RouterPermitFee proxy = new RouterPermitFee(uniswapRouter);
        vm.stopBroadcast();

        console.log("Proxy deployed at", address(proxy));
    }
}
