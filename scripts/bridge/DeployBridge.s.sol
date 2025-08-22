// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {Script, console} from "forge-std/Script.sol";
import {Bridge, IOracle} from "../../src/bridge/Bridge.sol";
import {DETERMINISTIC_FACTORY, DeterministicProxyFactory} from "../utils/DeterministicFactory.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

contract DeployBridge is Script {
    using Strings for address;

    function run() public {
        uint pk = vm.envUint("PRIVATE_KEY");

        address owner = vm.addr(pk);
        IOracle oracle = IOracle(vm.envAddress("ORACLE"));

        console.log("Deployer:", vm.addr(pk));

        vm.startBroadcast(pk);

        address factory = vm.envOr("FACTORY", DETERMINISTIC_FACTORY);

        address bridge = DeterministicProxyFactory(factory).createWithProxy(
            keccak256("Bridge"),
            type(Bridge).creationCode,
            abi.encodeWithSelector(Bridge.initialize.selector, oracle, owner)
        );

        vm.stopBroadcast();

        console.log("Bridge deployed at:", address(bridge));
    }
}
