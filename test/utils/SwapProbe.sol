// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

/// @dev What an exact-input swap would pay and receive right now, found by doing it and reverting: it changes nothing.
contract SwapProbe is IUnlockCallback {
    error Quoted(uint256 spent, uint256 got);

    IPoolManager internal immutable PM;

    constructor(IPoolManager pm_) {
        PM = pm_;
    }

    function quote(PoolKey calldata key, bool zeroForOne, uint256 amountIn)
        external
        returns (uint256 spent, uint256 got)
    {
        try PM.unlock(abi.encode(key, zeroForOne, amountIn)) {}
        catch (bytes memory reason) {
            if (reason.length == 68 && bytes4(reason) == Quoted.selector) {
                assembly {
                    spent := mload(add(reason, 36))
                    got := mload(add(reason, 68))
                }
            }
        }
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        (PoolKey memory k, bool z, uint256 amountIn) = abi.decode(data, (PoolKey, bool, uint256));
        uint160 limit = z ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
        BalanceDelta d = PM.swap(k, SwapParams(z, -int256(amountIn), limit), "");
        (int128 paid, int128 received) = z ? (d.amount0(), d.amount1()) : (d.amount1(), d.amount0());
        revert Quoted(paid < 0 ? uint128(-paid) : 0, received > 0 ? uint128(received) : 0);
    }
}
