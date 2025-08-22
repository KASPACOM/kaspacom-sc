// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {MarketConfig, DeployFlags, MarketReport, Roles} from "@aave-v3-origin/src/deployments/inputs/MarketInput.sol";

import {DeployMarketBatch} from "../../src/override/lending/DeployMarketBatch.sol";
import {MarketInput} from "../../src/override/lending/MarketInput.sol";

import {KaspaMarketInput} from "./kaspa-com/KaspaMarketInput.sol";

contract DeployKaspaComLending is DeployMarketBatch, KaspaMarketInput {
    function run() public override(DeployMarketBatch, KaspaMarketInput) {
        KaspaMarketInput.run();
        DeployMarketBatch.run();
    }

    function _getMarketInput(
        address deployer
    )
        internal
        override(MarketInput, KaspaMarketInput)
        returns (
            Roles memory roles,
            MarketConfig memory config,
            DeployFlags memory flags,
            MarketReport memory deployedContracts
        )
    {
        return KaspaMarketInput._getMarketInput(deployer);
    }
}
