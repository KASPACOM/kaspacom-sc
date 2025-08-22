// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

interface IOracleConsumer {
    enum ReqType {
        NONE,
        PRICE,
        CROSS
    }

    function response(bytes32 reqId, bytes calldata value) external;
}
