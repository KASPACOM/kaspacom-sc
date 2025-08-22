// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IOracleConsumer} from "../../common/IOracleConsumer.sol";
import {IOracle} from "../../common/IOracle.sol";

contract MockOracle is IOracle {
    address immutable node;
    mapping(bytes32 => DataRequest) public requests;

    constructor(address _node) {
        node = _node;
    }

    modifier onlyNode() {
        if (msg.sender != node) revert OnlyNode();
        _;
    }

    function request(bytes calldata body, IOracleConsumer.ReqType reqType) external returns (bytes32) {
        require(reqType != IOracleConsumer.ReqType.NONE, NoneType());

        bytes32 reqId = keccak256(abi.encode(msg.sender, body, block.timestamp));

        requests[reqId] = DataRequest(msg.sender, body, reqType);

        emit Request(reqId, reqType, msg.sender);

        return reqId;
    }

    function response(bytes32 reqId, address receiver, bool local, bytes calldata data) external onlyNode {
        emit Response(reqId, receiver, local);

        if (local) {
            DataRequest storage req = requests[reqId];
            receiver = req.requester;
            delete requests[reqId];
        }

        IOracleConsumer(receiver).response(reqId, data);
    }
}
