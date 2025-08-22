// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {ERC1967Utils} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Utils.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {StorageSlot} from "@openzeppelin/contracts/utils/StorageSlot.sol";

address constant DETERMINISTIC_FACTORY = 0xB924BC7Ba8Fb6bFA5e9F6b7327Bcafaf0C9469dd;

/*
 @notice To preserve multichain consistency we are using Gnosis Safe Singleton Factory
 @dev https://github.com/safe-global/safe-singleton-factory
 @dev bytecode are 0x604580600e600039806000f350fe7fffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffe03601600081602082378035828234f58015156039578182fd5b8082525050506014600cf3
*/



/*
@title: Create3 library
@desctiption: A library that leverage Gnosis Safe Singleton Factory to deploy contracts to deterministic addresses.
 */
library Create3 {
    address constant SAFE_SINGLETON_FACTORY =
        0xC47aB440BBBDb748E659A0D5EC5FA42b4EF3D6E7;

    error DeployFailed();

    function deploy(
        bytes memory creationCode,
        bytes memory args,
        bytes32 salt
    ) internal returns (address payable) {
        bytes memory callData = abi.encodePacked(salt, creationCode, args);

        (, bytes memory result) = SAFE_SINGLETON_FACTORY.call(callData);

        address resultAddress = address(bytes20(result));

        if (resultAddress == address(0)) {
            revert DeployFailed();
        }

        return payable(resultAddress);
    }
}

// solc-ignore-next-line missing-receive
contract ERC1967ProxyRaw is ERC1967Proxy {
    bytes32 internal constant IMPLEMENTATION_SLOT =
        0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    error AlreadySet();

    constructor() ERC1967Proxy(Create3.SAFE_SINGLETON_FACTORY, "") {}

    function setImplementation(address newImplementation) external {
        if (
            ERC1967Utils.getImplementation() != Create3.SAFE_SINGLETON_FACTORY
        ) {
            revert AlreadySet();
        }

        if (newImplementation.code.length == 0) {
            revert ERC1967Utils.ERC1967InvalidImplementation(newImplementation);
        }

        StorageSlot
            .getAddressSlot(IMPLEMENTATION_SLOT)
            .value = newImplementation;
    }
}

contract DeterministicProxyFactory is Ownable {
    error ImplDeploy();
    error ImplInit();

    constructor(address owner) Ownable(owner) {}

    function createWithProxy(
        bytes32 proxySalt,
        bytes memory implCode,
        bytes calldata implInit
    ) external onlyOwner returns (address payable proxy) {
        proxy = Create3.deploy(
            type(ERC1967ProxyRaw).creationCode,
            "",
            proxySalt
        );

        address impl;
        assembly {
            impl := create(0, add(implCode, 0x20), mload(implCode))
        }

        if (impl.code.length == 0) {
            revert ImplDeploy();
        }

        ERC1967ProxyRaw(payable(proxy)).setImplementation(impl);

        if (implInit.length > 0) {
            (bool success, ) = proxy.call(implInit);
            if (!success) revert ImplInit();
        }
    }
}
