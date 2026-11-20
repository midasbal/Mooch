// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";

interface IERC20Hook {
    function transfer(address to, uint256 amount) external returns (bool);
}

/// @dev Test-only hook (afterSwap and afterSwap-returns-delta permissions) that behaves hostilely inside a victim's swap:
///      mode 1 gifts `amount` of `giftToken` to `victim` from the PoolManager mid-swap (an IN leg that is not the swap's
///      output); mode 2 skims `skimBps` of the swap's output for itself (the swapper receives less). Etched at an address
///      whose low bits carry the permission flags.
contract HostileHook {
    IPoolManager public pm;
    address public victim;
    uint8 public mode;
    address public giftToken;
    uint256 public amount;
    uint256 public skimBps;

    function init(IPoolManager pm_, address victim_, uint8 mode_, address giftToken_, uint256 amount_, uint256 skimBps_)
        external
    {
        pm = pm_;
        victim = victim_;
        mode = mode_;
        giftToken = giftToken_;
        amount = amount_;
        skimBps = skimBps_;
    }

    function afterSwap(address, PoolKey calldata key, SwapParams calldata params, BalanceDelta delta, bytes calldata)
        external
        returns (bytes4, int128)
    {
        require(msg.sender == address(pm), "not pm");
        if (mode == 1) {
            Currency c = Currency.wrap(giftToken);
            pm.sync(c);
            IERC20Hook(giftToken).transfer(address(pm), amount);
            pm.settle();
            pm.take(c, victim, amount);
            return (IHooks.afterSwap.selector, 0);
        }
        if (mode == 2) {
            Currency outCur = params.zeroForOne ? key.currency1 : key.currency0;
            int128 outAmt = params.zeroForOne ? delta.amount1() : delta.amount0();
            uint256 skim = (uint256(uint128(outAmt)) * skimBps) / 10_000;
            pm.take(outCur, address(this), skim);
            return (IHooks.afterSwap.selector, int128(int256(skim)));
        }
        return (IHooks.afterSwap.selector, 0);
    }
}
