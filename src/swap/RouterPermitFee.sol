// SPDX-License-Identifier: MIT
pragma solidity ^0.8.13;

import {IERC20Permit} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Permit.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {IUniswapV2Router02} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router02.sol";
import {IUniswapV2Router01} from "@uniswap/v2-periphery/contracts/interfaces/IUniswapV2Router01.sol";
import {IRouterPermitFee} from "./interface/IRouterPermitFee.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

/// @title Uniswap V2 Router Proxy with Fee and Permit Support
contract RouterPermitFee is Ownable, IRouterPermitFee {
    address public immutable factory;
    address public immutable WETH;

    IUniswapV2Router02 immutable uniswapRouter;

    bool public feeEnabled = true;

    uint16 constant FEE_BPS = 100;
    /// @dev Mask to identify if the calldata is suffixed with permit data.
    bytes16 constant PERMIT_MASK = bytes16(keccak256("permit"));
    bytes16 constant PARTNER_MASK = bytes16(keccak256("partner_mask"));
    /// @dev The size of one permit data structure in bytes.
    uint8 constant PERMIT_SIZE = 149;

    bytes4 constant ONLY_ROUTER = 0x00000403;

    error UserEthTransfer();
    error DelegateFailed();
    error NotRecipient();
    error InsufficientBalance();

    mapping(bytes32 => PartnerFee) public partnerFee;

    struct PartnerFee {
        address feeRecipient;
        uint16 feeBps;
    }

    mapping(address => mapping(address => uint256)) public vault;
    mapping(address => uint256) public ownerVault;

    constructor(IUniswapV2Router02 _uniswapRouter) Ownable(msg.sender) {
        uniswapRouter = _uniswapRouter;
        factory = _uniswapRouter.factory();
        WETH = _uniswapRouter.WETH();
    }

    /// @dev Determines swap configuration based on the function selector.
    /// @return feeOn True if a fee should be taken for this swap type.
    /// @return pathIsSecondArg True if the path argument is the second argument in the function call.
    /// @return isEthOut True if the swap's output is ETH.
    function _cfg() internal pure returns (bool, bool, bool) {
        if (msg.sig == IUniswapV2Router01.swapETHForExactTokens.selector)
            return (true, true, false);

        if (msg.sig == IUniswapV2Router01.swapExactETHForTokens.selector)
            return (true, true, false);

        if (msg.sig == IUniswapV2Router01.swapExactTokensForETH.selector)
            return (true, false, true);

        if (msg.sig == IUniswapV2Router01.swapExactTokensForTokens.selector)
            return (true, false, false);

        if (msg.sig == IUniswapV2Router01.swapTokensForExactETH.selector)
            return (true, false, true);

        if (msg.sig == IUniswapV2Router01.swapTokensForExactTokens.selector)
            return (true, false, false);

        if (
            msg.sig ==
            IUniswapV2Router02
                .swapExactETHForTokensSupportingFeeOnTransferTokens
                .selector
        ) return (true, true, false);

        if (
            msg.sig ==
            IUniswapV2Router02
                .swapExactTokensForETHSupportingFeeOnTransferTokens
                .selector
        ) return (true, false, true);

        if (
            msg.sig ==
            IUniswapV2Router02
                .swapExactTokensForTokensSupportingFeeOnTransferTokens
                .selector
        ) return (true, false, false);

        return (false, false, false);
    }

    fallback() external payable {
        bytes16 mask = bytes16(msg.data[msg.data.length - 16:]);
        address feeRecipient;
        uint16 feeBps;
        uint256 suffix = 0;

        if (mask == PARTNER_MASK) {
            suffix = 48;
            bytes32 feePartnerKey = bytes32(
                msg.data[msg.data.length - suffix:msg.data.length - mask.length]
            );
            feeRecipient = partnerFee[feePartnerKey].feeRecipient;
            feeBps = partnerFee[feePartnerKey].feeBps;

            mask = bytes16(
                msg.data[msg.data.length - suffix - 16:msg.data.length - suffix]
            );
        }

        if (mask == PERMIT_MASK) {
            performPermit(suffix);
        }

        (bool isFee, bool isPathSecond, bool isEthOut) = _cfg();
        address tokenOutAddr;

        if (isFee) {
            bytes32 tokenOut;

            uint8 pathIdx = isPathSecond ? 1 : 2;
            assembly {
                let toOffset := add(4, mul(add(pathIdx, 1), 32))
                let raw := calldataload(toOffset)
                let toAddr := and(raw, shr(96, not(0)))

                if iszero(eq(toAddr, address())) {
                    mstore(0x00, ONLY_ROUTER)
                    revert(0x00, 0x04)
                }

                let ptrOff := calldataload(add(4, mul(pathIdx, 32)))
                let arrPtr := add(4, ptrOff)
                let len := calldataload(arrPtr)
                let lastPtr := add(arrPtr, add(32, mul(sub(len, 1), 32)))
                tokenOut := calldataload(lastPtr)
            }

            tokenOutAddr = address(uint160(uint256(tokenOut)));
        }

        uint balanceBefore = tokenOutAddr == address(0) ? 0 : isEthOut
            ? address(this).balance
            : IERC20(tokenOutAddr).balanceOf(address(this));

        address router = address(uniswapRouter);

        bytes memory delegateRet;
        uint delegateSize;

        // Delegate the call to the Uniswap router.
        assembly {
            let inPtr := mload(0x40)
            calldatacopy(inPtr, 0, calldatasize())

            let success := delegatecall(
                gas(),
                router,
                inPtr,
                calldatasize(),
                0,
                0
            )

            let size := returndatasize()

            let outPtr := mload(0x40)
            returndatacopy(outPtr, 0, size)

            mstore(0x40, add(outPtr, and(add(size, 31), not(31))))

            delegateRet := outPtr
            delegateSize := size

            if iszero(success) {
                revert(delegateRet, delegateRet)
            }
        }

        if (isFee) {
            // Calculate the amount of tokens received from the swap.
            uint diff = (
                isEthOut
                    ? address(this).balance
                    : IERC20(tokenOutAddr).balanceOf(address(this))
            ) - balanceBefore;

            if (feeEnabled) {
                diff = takeFee(
                    diff,
                    tokenOutAddr,
                    isEthOut,
                    feeRecipient,
                    feeBps
                );
            }

            if (isEthOut) {
                (bool success, ) = payable(msg.sender).call{value: diff}("");
                if (!success) {
                    revert UserEthTransfer();
                }
            } else {
                IERC20(tokenOutAddr).transfer(msg.sender, diff);
            }
        }

        assembly {
            let size := mload(delegateRet)
            if iszero(delegateSize) {
                return(0, 0)
            }
            return(delegateRet, delegateSize)
        }
    }

    function takeFee(
        uint256 diff,
        address tokenOutAddr,
        bool isEthOut,
        address feeRecipient,
        uint16 feeBps
    ) internal returns (uint256) {
        uint mainFeeDiff = (diff * FEE_BPS) / 10000;

        diff -= mainFeeDiff;

        ownerVault[isEthOut ? address(0) : tokenOutAddr] += mainFeeDiff;

        if (feeRecipient != address(0) && feeBps > 0) {
            uint partnerFeeDiff = (mainFeeDiff * feeBps) / 10000;
            ownerVault[isEthOut ? address(0) : tokenOutAddr] -= partnerFeeDiff;

            vault[feeRecipient][
                isEthOut ? address(0) : tokenOutAddr
            ] += partnerFeeDiff;
        }

        return diff;
    }

    function performPermit(uint256 suffix) internal {
        uint256 permitEnd = msg.data.length - suffix;
        uint8 count = uint8(bytes1(msg.data[permitEnd - 17]));
        bytes calldata data = msg.data[:permitEnd - 17];

        for (uint i = 0; i < count; i++) {
            uint offset = data.length - (i + 1) * PERMIT_SIZE;

            // Decode and execute the permit call from the packed data.
            IERC20Permit(address(bytes20(data[offset:offset + 20]))).permit(
                address(bytes20(data[offset + 20:offset + 40])),
                address(bytes20(data[offset + 40:offset + 60])),
                uint128(bytes16(data[offset + 60:offset + 76])),
                uint64(bytes8(data[offset + 76:offset + 84])),
                uint8(bytes1(data[offset + 84:offset + 85])),
                bytes32(data[offset + 85:offset + 117]),
                bytes32(data[offset + 117:offset + 149])
            );
        }
    }

    function setFee(bool _enabled) external onlyOwner {
        feeEnabled = _enabled;
    }

    receive() external payable {
        assert(msg.sender == WETH || msg.sender == address(this));
    }

    function setPartnerFee(
        bytes32[] calldata keys,
        address[] calldata recipients,
        uint16[] calldata bps
    ) external onlyOwner {
        for (uint i = 0; i < keys.length; i++) {
            partnerFee[keys[i]] = PartnerFee(recipients[i], bps[i]);
        }
    }

    function withdraw(address token) external {
        uint256 amount;

        if (msg.sender == owner()) {
            amount = ownerVault[token];
            ownerVault[token] = 0;
        } else {
            amount = vault[msg.sender][token];
            vault[msg.sender][token] = 0;
        }

        if (amount == 0) {
            revert InsufficientBalance();
        }

        if (address(token) == address(0)) {
            (bool success, ) = payable(msg.sender).call{value: amount}("");

            if (!success) {
                revert UserEthTransfer();
            }
            return;
        }

        SafeERC20.safeTransfer(IERC20(token), msg.sender, amount);
    }
}
