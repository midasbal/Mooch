// SPDX-License-Identifier: UNLICENSED
// PoolManager pins solc 0.8.26 exactly, so it compiles as its own unit. Tests deploy it from the artifact with deployCode.
pragma solidity 0.8.26;

import {PoolManager} from "v4-core/PoolManager.sol";

contract PoolManagerImport is PoolManager {
    constructor() PoolManager(msg.sender) {}
}
