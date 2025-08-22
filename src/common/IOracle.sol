// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IOracleConsumer} from "../common/IOracleConsumer.sol";

interface IOracle {
    event Request(bytes32 reqId, IOracleConsumer.ReqType reqType, address requester);

    event Response(bytes32 reqId, address receiver, bool local);

    error OnlyNode();
    error NoneType();

    struct DataRequest {
        address requester;
        bytes body;
        IOracleConsumer.ReqType reqType;
    }

    function request(bytes calldata body, IOracleConsumer.ReqType reqType) external returns (bytes32);

    function response(bytes32 reqId, address receiver, bool local, bytes calldata data) external;
}
