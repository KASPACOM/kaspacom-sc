// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IBridge} from "../../../src/bridge/IBridge.sol";
import {IOracle} from "../../../src/common/IOracle.sol";
import {IOracleConsumer} from "../../../src/common/IOracleConsumer.sol";

contract TestERC20 is ERC20 {
    uint8 private _decimals;
    
    constructor(
        string memory name,
        string memory symbol,
        uint8 decimals_,
        uint256 initialSupply
    ) ERC20(name, symbol) {
        _decimals = decimals_;
        _mint(msg.sender, initialSupply);
    }

    function decimals() public view override returns (uint8) {
        return _decimals;
    }

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function burn(address from, uint256 amount) external {
        _burn(from, amount);
    }
}

contract MockOracleAdvanced is IOracle {
    struct PendingRequest {
        address requester;
        bytes body;
        IOracleConsumer.ReqType reqType;
        bool exists;
    }
    
    mapping(bytes32 => PendingRequest) public pendingRequests;
    bytes32[] public requestIds;
    uint256 private nonce;
    bool public autoRespond;
    
    event MockRequest(bytes32 indexed reqId, address requester, bytes body);
    
    function request(bytes calldata body, IOracleConsumer.ReqType reqType) external returns (bytes32) {
        bytes32 reqId = keccak256(abi.encodePacked(block.timestamp, msg.sender, nonce++, body));
        
        pendingRequests[reqId] = PendingRequest({
            requester: msg.sender,
            body: body,
            reqType: reqType,
            exists: true
        });
        
        requestIds.push(reqId);
        
        emit Request(reqId, reqType, msg.sender);
        emit MockRequest(reqId, msg.sender, body);
        
        if (autoRespond) {
            IOracleConsumer(msg.sender).response(reqId, body);
            emit Response(reqId, msg.sender, true);
        }
        
        return reqId;
    }

    function response(bytes32 reqId, address receiver, bool local, bytes calldata data) external {
        require(pendingRequests[reqId].exists, "Request not found");
        IOracleConsumer(receiver).response(reqId, data);
        emit Response(reqId, receiver, local);
        delete pendingRequests[reqId];
    }
    
    function setAutoRespond(bool _autoRespond) external {
        autoRespond = _autoRespond;
    }
    
    function getPendingRequest(bytes32 reqId) external view returns (PendingRequest memory) {
        return pendingRequests[reqId];
    }
    
    function getAllRequestIds() external view returns (bytes32[] memory) {
        return requestIds;
    }
    
    function getRequestCount() external view returns (uint256) {
        return requestIds.length;
    }
}

library BridgeTestHelper {
    function createTransfer(
        address origin,
        address recipient,
        uint256 amount,
        address source,
        uint64 sourceChainId,
        uint64 destChainId
    ) internal pure returns (IBridge.Transfer memory) {
        return IBridge.Transfer({
            origin: IERC20(origin),
            recipient: recipient,
            amount: amount,
            source: source,
            sourceChainId: sourceChainId,
            destChainId: destChainId
        });
    }
    
    function encodeTransfer(IBridge.Transfer memory transfer) internal pure returns (bytes memory) {
        return abi.encode(transfer);
    }
    
    function createAndEncodeTransfer(
        address origin,
        address recipient,
        uint256 amount,
        address source,
        uint64 sourceChainId,
        uint64 destChainId
    ) internal pure returns (bytes memory) {
        IBridge.Transfer memory transfer = createTransfer(
            origin,
            recipient,
            amount,
            source,
            sourceChainId,
            destChainId
        );
        return encodeTransfer(transfer);
    }
}

contract MaliciousOracle is IOracle {
    address public targetBridge;
    bool public shouldRevert;
    bool public shouldSendWrongData;
    
    constructor(address _targetBridge) {
        targetBridge = _targetBridge;
    }
    
    function request(bytes calldata body, IOracleConsumer.ReqType reqType) external returns (bytes32) {
        bytes32 reqId = keccak256(abi.encodePacked(block.timestamp, msg.sender, body));
        emit Request(reqId, reqType, msg.sender);
        return reqId;
    }

    function response(bytes32 reqId, address receiver, bool local, bytes calldata data) external {
        if (shouldRevert) {
            revert("Malicious oracle revert");
        }
        
        if (shouldSendWrongData) {
            bytes memory wrongData = abi.encode("wrong data");
            IOracleConsumer(receiver).response(reqId, wrongData);
        } else {
            IOracleConsumer(receiver).response(reqId, data);
        }
        
        emit Response(reqId, receiver, local);
    }
    
    function setShouldRevert(bool _shouldRevert) external {
        shouldRevert = _shouldRevert;
    }
    
    function setShouldSendWrongData(bool _shouldSendWrongData) external {
        shouldSendWrongData = _shouldSendWrongData;
    }
}

contract ReentrantToken is ERC20 {
    address public bridgeAddress;
    bool public shouldReenter;
    
    constructor(string memory name, string memory symbol, uint256 supply) ERC20(name, symbol) {
        _mint(msg.sender, supply);
    }
    
    function setBridge(address _bridge) external {
        bridgeAddress = _bridge;
    }
    
    function setShouldReenter(bool _shouldReenter) external {
        shouldReenter = _shouldReenter;
    }
    
    function transfer(address to, uint256 amount) public override returns (bool) {
        if (shouldReenter && to == bridgeAddress) {
            IBridge(bridgeAddress).transferTo(address(this), 1 ether, msg.sender, 2);
        }
        return super.transfer(to, amount);
    }
    
    function transferFrom(address from, address to, uint256 amount) public override returns (bool) {
        if (shouldReenter && to == bridgeAddress) {
            IBridge(bridgeAddress).transferTo(address(this), 1 ether, from, 2);
        }
        return super.transferFrom(from, to, amount);
    }
    
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}
