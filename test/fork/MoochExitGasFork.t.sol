// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {ExitFixture} from "../utils/ExitFixture.sol";

/// @dev The partial-exit gas worst cases against the REAL Uniswap v4 PoolManager deployed on Base Sepolia, on a fork (a
///      local copy: nothing is sent to a live network). The tokens and pools are mocks created on the fork; only the
///      PoolManager is the deployed one. Each delivery gets exactly the 520,000 gas the vault receives. Skipped unless
///      `BASE_SEPOLIA_RPC` is configured.
contract MoochExitGasFork is ExitFixture {
    address constant BASE_PM = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    uint256 internal constant L = 1e20;

    function setUp() public {
        string memory b = vm.envOr("BASE_SEPOLIA_RPC", string(""));
        if (bytes(b).length == 0) vm.skip(true);
        vm.createSelectFork(b);
    }

    function _deployPoolManager() internal pure override returns (IPoolManager) {
        return IPoolManager(BASE_PM);
    }

    function _check(string memory label, uint256 amount, uint256 gets) internal {
        (uint256 used, Out memory o) = _coldCallback(rTok, rWeth, amount, gets);
        console2.log(label, used);
        assertTrue(o.traded, "executes within the 520,000 the vault receives, with no capacity skip");
        assertEq(o.residualEvents, 1);
    }

    function test_realPM_gas_oneAttemptPartialExit() public {
        _setup(L, true);
        _hold(2_000);
        (uint256 amount, uint256 gets) = _worstSetting();
        _check("real PoolManager gas, one-attempt partial exit, every exit feature", amount, gets);
    }

    function _two(bool tokenIsToken0, string memory label) internal {
        _unevenPool(tokenIsToken0);
        (uint256 amount, uint256 gets) = _worstSetting();
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), 2);
        _check(label, amount, gets);
    }

    function test_realPM_gas_twoAttemptPartialExit_token0() public {
        _two(true, "real PoolManager gas, two-attempt partial exit, token0");
    }

    function test_realPM_gas_twoAttemptPartialExit_token1() public {
        _two(false, "real PoolManager gas, two-attempt partial exit, token1");
    }
}
