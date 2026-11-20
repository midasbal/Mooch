// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams, ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

interface IERC20Crafted {
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
}

/// @dev Test-only router that composes arbitrary v4 operations inside ONE unlock (swaps, liquidity changes with a salt,
///      donations, an optional router fee taken from a swap's output) and then settles the NET per currency, exactly as a
///      real router does with flash accounting. A job may hold several sessions (several unlocks in one transaction). Used to
///      build the leader-liquidity phantom shapes on a real PoolManager.
contract CraftRouter is IUnlockCallback {
    error NotPoolManager();

    enum Kind {
        SWAP,
        MODIFY,
        DONATE
    }

    struct Action {
        Kind kind;
        PoolKey key;
        bool zeroForOne; // SWAP
        uint256 amountIn; // SWAP (exact input); 0 = the previous swap's output
        uint16 feeBps; // SWAP: a router fee taken from the output and sent to `feeTo`, so the payer receives less
        address feeTo;
        int24 lo; // MODIFY
        int24 hi;
        int256 liq;
        bytes32 salt;
        uint256 d0; // DONATE
        uint256 d1;
    }

    struct Session {
        bool takeFirst; // take positive nets before settling negative ones (the other log order)
        Action[] actions;
    }

    IPoolManager public immutable PM;

    constructor(IPoolManager pm_) {
        PM = pm_;
    }

    function run(Session[] calldata sessions) external {
        for (uint256 i = 0; i < sessions.length; i++) {
            PM.unlock(abi.encode(msg.sender, sessions[i]));
        }
    }

    struct Acc {
        address[4] cur;
        int256[4] net;
        uint8 n;
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(PM)) revert NotPoolManager();
        (address payer, Session memory s) = abi.decode(data, (address, Session));
        Acc memory acc;
        uint256 prevOut;
        for (uint256 i = 0; i < s.actions.length; i++) {
            Action memory a = s.actions[i];
            if (a.kind == Kind.SWAP) {
                uint256 amt = a.amountIn == 0 ? prevOut : a.amountIn;
                uint160 limit = a.zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1;
                BalanceDelta d = PM.swap(a.key, SwapParams(a.zeroForOne, -int256(amt), limit), "");
                _add(acc, Currency.unwrap(a.key.currency0), d.amount0());
                _add(acc, Currency.unwrap(a.key.currency1), d.amount1());
                int128 outAmt = a.zeroForOne ? d.amount1() : d.amount0();
                prevOut = uint256(uint128(outAmt));
                if (a.feeBps != 0) {
                    uint256 fee = (prevOut * a.feeBps) / 10_000;
                    Currency outCur = a.zeroForOne ? a.key.currency1 : a.key.currency0;
                    PM.take(outCur, a.feeTo, fee);
                    _add(acc, Currency.unwrap(outCur), -int128(int256(fee)));
                    prevOut -= fee;
                }
            } else if (a.kind == Kind.MODIFY) {
                (BalanceDelta d,) =
                    PM.modifyLiquidity(a.key, ModifyLiquidityParams(a.lo, a.hi, a.liq, a.salt), "");
                _add(acc, Currency.unwrap(a.key.currency0), d.amount0());
                _add(acc, Currency.unwrap(a.key.currency1), d.amount1());
            } else {
                BalanceDelta d = PM.donate(a.key, a.d0, a.d1, "");
                _add(acc, Currency.unwrap(a.key.currency0), d.amount0());
                _add(acc, Currency.unwrap(a.key.currency1), d.amount1());
            }
        }
        if (s.takeFirst) _takes(acc, payer);
        for (uint256 k = 0; k < acc.n; k++) {
            if (acc.net[k] < 0) _settle(Currency.wrap(acc.cur[k]), payer, uint256(-acc.net[k]));
        }
        if (!s.takeFirst) _takes(acc, payer);
        return "";
    }

    function _takes(Acc memory acc, address to) private {
        for (uint256 k = 0; k < acc.n; k++) {
            if (acc.net[k] > 0) PM.take(Currency.wrap(acc.cur[k]), to, uint256(acc.net[k]));
        }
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
        PM.sync(c);
        IERC20Crafted(Currency.unwrap(c)).transferFrom(payer, address(PM), amt);
        PM.settle();
    }
}
