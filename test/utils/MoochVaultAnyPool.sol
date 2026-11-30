// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochVault} from "../../src/MoochVault.sol";

/// @dev TEST ONLY, never deployed. The vault with its containment rules switched off, so that the exit logic, the buy
///      controls and the accounting can be tested on pools and slippage settings the real vault refuses. Nothing else
///      differs. The rules themselves are tested against the real `MoochVault` (MoochEnforcement.t.sol).
contract MoochVaultAnyPool is MoochVault {
    constructor(
        IPayable callbackProxy,
        address watcher,
        IPoolManager poolManager,
        address owner_,
        address leader,
        address localBase,
        address remoteBase,
        uint8 baseDecimals,
        Limits memory limits_
    )
        MoochVault(callbackProxy, watcher, poolManager, owner_, leader, localBase, remoteBase, baseDecimals, limits_)
    {}

    function _contained() internal pure override returns (bool) {
        return false;
    }
}
