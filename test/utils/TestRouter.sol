// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

interface IERC20Min {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/// Test router standing in for a real trading router: multi-hop and multi-swap paths, native ETH legs, liquidity add and remove.
/// Net flash-accounting settlement: only the net per currency is transferred, which is what a real router does.
contract TestRouter is IUnlockCallback {
    error NotPoolManager();

    IPoolManager public immutable PM;

    struct Hop {
        PoolKey key;
        bool zeroForOne;
        uint256 amountIn; // 0 = use the previous hop's output
    }

    struct Job {
        bool isSwap;
        address payer;
        address recipient;
        Hop[] hops;
        PoolKey key;
        int24 lo;
        int24 hi;
        int256 liq;
    }

    struct Acc {
        address[4] cur;
        int256[4] net;
        uint8 n;
    }

    constructor(IPoolManager pm_) {
        PM = pm_;
    }

    receive() external payable {}

    function swapPath(Hop[] calldata hops) external payable {
        Job memory j;
        j.isSwap = true;
        j.payer = msg.sender;
        j.recipient = msg.sender;
        j.hops = hops;
        PM.unlock(abi.encode(j));
        _refund();
    }

    function modify(PoolKey calldata key, int24 lo, int24 hi, int256 liq) external payable {
        Job memory j;
        j.payer = msg.sender;
        j.recipient = msg.sender;
        j.key = key;
        j.lo = lo;
        j.hi = hi;
        j.liq = liq;
        PM.unlock(abi.encode(j));
        _refund();
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(PM)) revert NotPoolManager();
        Job memory j = abi.decode(data, (Job));
        Acc memory acc;
        if (j.isSwap) {
            uint256 prevOut;
            for (uint256 i = 0; i < j.hops.length; i++) {
                Hop memory h = j.hops[i];
                uint256 amt = h.amountIn == 0 ? prevOut : h.amountIn;
                uint160 limit = h.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
                BalanceDelta d = PM.swap(h.key, SwapParams(h.zeroForOne, -int256(amt), limit), "");
                _add(acc, Currency.unwrap(h.key.currency0), d.amount0());
                _add(acc, Currency.unwrap(h.key.currency1), d.amount1());
                int128 outAmt = h.zeroForOne ? d.amount1() : d.amount0();
                prevOut = uint256(uint128(outAmt));
            }
        } else {
            (BalanceDelta d,) = PM.modifyLiquidity(j.key, ModifyLiquidityParams(j.lo, j.hi, j.liq, bytes32(0)), "");
            _add(acc, Currency.unwrap(j.key.currency0), d.amount0());
            _add(acc, Currency.unwrap(j.key.currency1), d.amount1());
        }
        for (uint256 k = 0; k < acc.n; k++) {
            int256 v = acc.net[k];
            Currency c = Currency.wrap(acc.cur[k]);
            if (v < 0) _settle(c, j.payer, uint256(-v));
        }
        for (uint256 k = 0; k < acc.n; k++) {
            int256 v = acc.net[k];
            Currency c = Currency.wrap(acc.cur[k]);
            if (v > 0) PM.take(c, j.recipient, uint256(v));
        }
        return "";
    }

    function _add(Acc memory acc, address cur, int128 delta) private pure {
        for (uint256 i = 0; i < acc.n; i++) {
            if (acc.cur[i] == cur) {
                acc.net[i] += int256(delta);
                return;
            }
        }
        acc.cur[acc.n] = cur;
        acc.net[acc.n] = int256(delta);
        acc.n++;
    }

    function _settle(Currency c, address payer, uint256 amt) private {
        address token = Currency.unwrap(c);
        if (token == address(0)) {
            PM.settle{value: amt}();
        } else {
            PM.sync(c);
            IERC20Min(token).transferFrom(payer, address(PM), amt);
            PM.settle();
        }
    }

    function _refund() private {
        uint256 b = address(this).balance;
        if (b > 0) {
            (bool ok,) = payable(msg.sender).call{value: b}("");
            require(ok, "refund");
        }
    }
}
