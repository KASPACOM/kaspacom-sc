// // SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;
import {Create3, DeterministicProxyFactory} from "./DeterministicFactory.sol";
import {Script, console} from "forge-std/Script.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

contract DeterministicFactoryDeploy is Script {
    using Strings for address;

    function run() public {
        uint pk = vm.envUint("PRIVATE_KEY");
        address owner = vm.addr(pk);

        vm.startBroadcast(pk);

        address factory = Create3.deploy(
            type(DeterministicProxyFactory).creationCode,
            abi.encode(owner),
            keccak256("DeterministicProxyFactory")
        );

        vm.stopBroadcast();

        console.log("Factory address:", factory);
    }
}
