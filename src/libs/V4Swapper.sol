// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SafeCast} from "v4-core/libraries/SafeCast.sol";
import {SafeTransfer} from "./SafeTransfer.sol";

/// @title V4Swapper
/// @notice Executes one exact-input swap, with a price limit, against a Uniswap v4 pool from this contract's own balance.
/// @dev Uniswap v4 settles through the singleton PoolManager inside `unlock`: swap, then `sync` + transfer + `settle`
///      for the input currency, then `take` for the output currency. ERC20 only (no native currency). Adapted from the
///      V4Ops helper used in the feasibility spikes, reduced to the swap path.
abstract contract V4Swapper is IUnlockCallback {
    using SafeTransfer for address;

    error NotPoolManager();

    IPoolManager public immutable POOL_MANAGER;

    struct SwapRequest {
        PoolKey key;
        bool zeroForOne;
        uint256 amountIn;
        uint160 sqrtPriceLimitX96; // the swap stops here, filling only part of `amountIn` if it must
    }

    constructor(IPoolManager poolManager_) {
        POOL_MANAGER = poolManager_;
    }

    /// @dev The price limit every swap here uses: the furthest the pool can be pushed in that direction. A pool whose price
    ///      already sits at or beyond it cannot be swapped in that direction at all.
    function _priceLimit(bool zeroForOne) internal pure returns (uint160) {
        return zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
    }

    /// @dev Swaps up to `amountIn` of the input currency for the output currency, no further than `sqrtPriceLimitX96`
    ///      (`_priceLimit` for no practical limit). Only the input actually consumed is paid; the rest never leaves.
    ///      Callers enforce their own minimum output. Returns the amount of output received.
    function _swapExactIn(PoolKey memory key, bool zeroForOne, uint256 amountIn, uint160 sqrtPriceLimitX96)
        internal
        returns (uint256 amountOut)
    {
        bytes memory result =
            POOL_MANAGER.unlock(abi.encode(SwapRequest(key, zeroForOne, amountIn, sqrtPriceLimitX96)));
        amountOut = abi.decode(result, (uint256));
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(POOL_MANAGER)) revert NotPoolManager();
        SwapRequest memory r = abi.decode(data, (SwapRequest));

        BalanceDelta d = POOL_MANAGER.swap(
            r.key, SwapParams(r.zeroForOne, -SafeCast.toInt256(r.amountIn), r.sqrtPriceLimitX96), ""
        );

        (Currency cIn, Currency cOut, int128 owed, int128 got) = r.zeroForOne
            ? (r.key.currency0, r.key.currency1, d.amount0(), d.amount1())
            : (r.key.currency1, r.key.currency0, d.amount1(), d.amount0());

        if (owed < 0) {
            POOL_MANAGER.sync(cIn);
            Currency.unwrap(cIn).safeTransfer(address(POOL_MANAGER), uint128(-owed));
            POOL_MANAGER.settle();
        }
        uint256 out = got > 0 ? uint128(got) : 0;
        if (out > 0) POOL_MANAGER.take(cOut, address(this), out);
        return abi.encode(out);
    }
}
