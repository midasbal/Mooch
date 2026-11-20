// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {LegsGateBase} from "../MoochLegsGate.t.sol";

/// @dev The same crafted-operation gate against the REAL Uniswap v4 PoolManager deployed on Base Sepolia, on a fork. The
///      fork is a local copy: nothing is sent to a live network. Skipped unless `BASE_SEPOLIA_RPC` is configured. The leader's
///      tokens and pools are created fresh on the forked chain; only the PoolManager is the deployed one. The vault's own
///      pool lives on a vendored PoolManager (the destination side), as in the other tests.
contract LegsGateFork is LegsGateBase {
    address constant BASE_PM = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;

    function setUp() public override {
        string memory b = vm.envOr("BASE_SEPOLIA_RPC", string(""));
        if (bytes(b).length == 0) vm.skip(true);
        vm.createSelectFork(b);
        super.setUp();
    }

    function _originPM() internal pure override returns (IPoolManager) {
        return IPoolManager(BASE_PM);
    }
}
