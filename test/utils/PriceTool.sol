// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";

import {MockERC20} from "./MockERC20.sol";

/// @dev Moves a pool's price to an exact target by swapping toward it, minting itself whatever the swap costs. With no
///      liquidity in the way this moves the price for nothing, and `lastPaid` says so.
contract PriceTool is IUnlockCallback {
    using StateLibrary for IPoolManager;

    IPoolManager internal immutable PM;
    uint256 public lastPaid;

    constructor(IPoolManager pm_) {
        PM = pm_;
    }

    function moveTo(PoolKey calldata key, uint160 target) external {
        lastPaid = 0;
        (uint160 now_,,,) = PM.getSlot0(key.toId());
        if (now_ == target) return;
        PM.unlock(abi.encode(key, now_ > target, target));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(PM));
        (PoolKey memory k, bool zeroForOne, uint160 target) = abi.decode(data, (PoolKey, bool, uint160));
        BalanceDelta d = PM.swap(k, SwapParams(zeroForOne, -1e36, target), "");
        _settle(k.currency0, d.amount0());
        _settle(k.currency1, d.amount1());
        return "";
    }

    function _settle(Currency c, int128 delta) private {
        if (delta < 0) {
            uint256 amount = uint128(-delta);
            lastPaid += amount;
            PM.sync(c);
            MockERC20(Currency.unwrap(c)).mint(address(PM), amount);
            PM.settle();
        } else if (delta > 0) {
            PM.take(c, address(this), uint128(delta));
        }
    }
}
