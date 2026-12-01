// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {MoochWatcher} from "../src/MoochWatcher.sol";
import {PriceAligner} from "./MoochDeploy.s.sol";

interface IERC20Proof {
    function balanceOf(address) external view returns (uint256);
    function approve(address, uint256) external returns (bool);
    function transfer(address, uint256) external returns (bool);
}

interface ILeaderRouter {
    function swap(PoolKey calldata, bool, uint256) external returns (int256);
}

interface IDebt {
    function debt(address) external view returns (uint256);
}

/// @notice The transactions of the live proofs on the 2026-12 testnet pair, ONE transaction per function, each with a check
///         before (nothing is sent if it fails) and a check of the simulated result.
///
/// @dev Keys are read from the environment (`PRIVATE_KEY` for the deployer, `LEADER_PRIVATE_KEY` for the leader) and never
///      go on a command line; each must belong to the address fixed here. Never run with verbosity flags.
contract MoochProofOps is Script {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant BASE = 84532;
    uint256 constant UNICHAIN = 1301;
    uint256 constant LASNA = 5318007;

    address constant DEPLOYER = 0x4E913316596C819bb4b95F4432739bb63BDCe422;
    address constant LEADER = 0x17a8DC98599cE1f18183EE40215BA8927b7218Cb;
    address payable constant WATCHER = payable(0x688565A4B5ED88b1999305Bdd3B47a290767575c);
    address payable constant VAULT = payable(0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8);

    address constant SUB = 0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213;
    address constant SUA = 0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2;
    address constant SBB = 0x5E0D986Ea61693b394f16D2344F0d23bA25b697d;
    address constant SBA = 0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03;
    address constant BASE_PM = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant SYSTEM = 0x8888888888888888888888888888888888888888;
    address constant UNI_ROUTER = 0xf587f73dd937EA4C0f1A1baB7Cc804dA52464c7A;

    uint256 constant ALIGNER_ALLOWANCE = 5 ether;
    uint256 constant MAX_PUSH = 2 ether;

    // ------------------------------------------------------------------ helpers

    function _on(uint256 chain) internal view {
        require(block.chainid == chain, "REFUSED: this RPC is not the chain this step belongs on");
    }

    function _deployerKey() internal view returns (uint256 pk) {
        pk = vm.envUint("PRIVATE_KEY");
        require(vm.addr(pk) == DEPLOYER, "REFUSED: PRIVATE_KEY is not the deployer's");
    }

    function _leaderKey() internal view returns (uint256 pk) {
        pk = vm.envUint("LEADER_PRIVATE_KEY");
        require(vm.addr(pk) == LEADER, "REFUSED: LEADER_PRIVATE_KEY is not the leader's");
    }

    function _leaderPool() internal pure returns (PoolKey memory) {
        return PoolKey(Currency.wrap(SUB), Currency.wrap(SUA), 3000, 60, IHooks(address(0)));
    }

    function _basePool() internal pure returns (PoolKey memory) {
        return PoolKey(Currency.wrap(SBB), Currency.wrap(SBA), 3000, 1000, IHooks(address(0)));
    }

    // ------------------------------------------------------------------ swaps on the leader pool (Unichain)

    /// @dev `buy`: the base (SUB, currency0) goes in. `AMOUNT` is the exact input.
    function _swap(uint256 pk, bool buy) internal {
        _on(UNICHAIN);
        address who = vm.addr(pk);
        uint256 amount = vm.envUint("AMOUNT");
        (address tin, address tout) = buy ? (SUB, SUA) : (SUA, SUB);
        require(amount > 0 && IERC20Proof(tin).balanceOf(who) >= amount, "REFUSED: bad amount or balance");
        uint256 in0 = IERC20Proof(tin).balanceOf(who);
        uint256 out0 = IERC20Proof(tout).balanceOf(who);
        vm.startBroadcast(pk);
        ILeaderRouter(UNI_ROUTER).swap(_leaderPool(), buy, amount);
        vm.stopBroadcast();
        require(in0 - IERC20Proof(tin).balanceOf(who) == amount, "not an exact-input swap");
        require(IERC20Proof(tout).balanceOf(who) > out0, "nothing received");
    }

    function leaderBuy() external {
        _swap(_leaderKey(), true);
    }

    function leaderSell() external {
        _swap(_leaderKey(), false);
    }

    /// @notice A swap on the leader pool by an account that is not the leader.
    function foreignBuy() external {
        _swap(_deployerKey(), true);
    }

    // ------------------------------------------------------------------ the vault's switches and funds (Base)

    function enableVault() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        require(!MoochVault(VAULT).enabled(), "REFUSED: already enabled");
        vm.startBroadcast(pk);
        MoochVault(VAULT).setEnabled(true);
        vm.stopBroadcast();
        require(MoochVault(VAULT).enabled(), "not enabled");
    }

    function exitOnlyOn() external {
        _setExitOnly(true);
    }

    function exitOnlyOff() external {
        _setExitOnly(false);
    }

    function _setExitOnly(bool on) internal {
        _on(BASE);
        uint256 pk = _deployerKey();
        require(MoochVault(VAULT).exitOnly() != on, "REFUSED: already in that mode");
        vm.startBroadcast(pk);
        MoochVault(VAULT).setExitOnly(on);
        vm.stopBroadcast();
        require(MoochVault(VAULT).exitOnly() == on, "mode not set");
    }

    function withdrawAllVaultEth() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        uint256 amount = VAULT.balance;
        require(amount > 0, "REFUSED: no ETH to withdraw");
        require(IDebt(PROXY).debt(VAULT) == 0, "REFUSED: the vault is already in debt");
        vm.startBroadcast(pk);
        MoochVault(VAULT).withdraw(address(0), amount);
        vm.stopBroadcast();
        require(VAULT.balance == 0, "ETH left behind");
    }

    /// @notice `coverDebt`, sending exactly the debt with the call.
    function coverVaultDebt() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        uint256 owed = IDebt(PROXY).debt(VAULT);
        require(owed > 0, "REFUSED: the vault owes nothing");
        vm.startBroadcast(pk);
        MoochVault(VAULT).coverDebt{value: owed}();
        vm.stopBroadcast();
        require(IDebt(PROXY).debt(VAULT) == 0, "debt remains");
    }

    function sendVaultEth() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        uint256 amount = vm.envUint("AMOUNT");
        uint256 before_ = VAULT.balance;
        vm.startBroadcast(pk);
        (bool ok,) = VAULT.call{value: amount}("");
        vm.stopBroadcast();
        require(ok && VAULT.balance == before_ + amount, "ETH not received");
    }

    function sendVaultBase() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        uint256 amount = vm.envUint("AMOUNT");
        uint256 before_ = IERC20Proof(SBB).balanceOf(VAULT);
        vm.startBroadcast(pk);
        IERC20Proof(SBB).transfer(VAULT, amount);
        vm.stopBroadcast();
        require(IERC20Proof(SBB).balanceOf(VAULT) == before_ + amount, "base not received");
    }

    function withdrawVaultBase() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        uint256 amount = vm.envUint("AMOUNT");
        uint256 before_ = IERC20Proof(SBB).balanceOf(VAULT);
        vm.startBroadcast(pk);
        MoochVault(VAULT).withdraw(SBB, amount);
        vm.stopBroadcast();
        require(IERC20Proof(SBB).balanceOf(VAULT) == before_ - amount, "base not withdrawn");
    }

    // ------------------------------------------------------------------ moving the Base pool's price

    function deployAligner() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        vm.startBroadcast(pk);
        new PriceAligner(IPoolManager(BASE_PM));
        vm.stopBroadcast();
    }

    function approveAlignerBase() external {
        _approveAligner(SBB);
    }

    function approveAlignerToken() external {
        _approveAligner(SBA);
    }

    function _approveAligner(address token) internal {
        _on(BASE);
        uint256 pk = _deployerKey();
        address a = vm.envAddress("ALIGNER");
        require(address(PriceAligner(a).PM()) == BASE_PM, "REFUSED: ALIGNER is not the price helper");
        vm.startBroadcast(pk);
        IERC20Proof(token).approve(a, ALIGNER_ALLOWANCE);
        vm.stopBroadcast();
    }

    /// @notice Swap the Base pool, from the deployer's own tokens, until its price is exactly `TARGET_SQRT`.
    function moveBasePool() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        PriceAligner a = PriceAligner(vm.envAddress("ALIGNER"));
        uint160 target = uint160(vm.envUint("TARGET_SQRT"));
        PoolKey memory k = _basePool();
        (uint160 cur,,,) = IPoolManager(BASE_PM).getSlot0(k.toId());
        require(target != cur, "REFUSED: already at that price");
        vm.startBroadcast(pk);
        a.align(k, target < cur, target, MAX_PUSH);
        vm.stopBroadcast();
        (uint160 after_,,,) = IPoolManager(BASE_PM).getSlot0(k.toId());
        require(after_ == target, "did not reach the target price");
    }

    // ------------------------------------------------------------------ the watcher (Lasna)

    function setReserveThresholds() external {
        _on(LASNA);
        uint256 pk = _deployerKey();
        uint96 low = uint96(vm.envUint("LOW"));
        uint96 critical = uint96(vm.envUint("CRITICAL"));
        vm.startBroadcast(pk);
        MoochWatcher(WATCHER).setReserveThresholds(low, critical);
        vm.stopBroadcast();
        require(
            MoochWatcher(WATCHER).reserveLowThreshold() == low
                && MoochWatcher(WATCHER).reserveCriticalThreshold() == critical,
            "thresholds not set"
        );
    }

    /// @notice Withdraw the reserve down to `KEEP` wei.
    function lowerWatcherReserve() external {
        _on(LASNA);
        uint256 pk = _deployerKey();
        uint256 keep = vm.envUint("KEEP");
        require(WATCHER.balance > keep, "REFUSED: nothing above KEEP");
        require(IDebt(SYSTEM).debt(WATCHER) == 0, "REFUSED: the watcher is already in debt");
        uint256 amount = WATCHER.balance - keep;
        vm.startBroadcast(pk);
        MoochWatcher(WATCHER).withdrawReserve(amount);
        vm.stopBroadcast();
        require(WATCHER.balance == keep, "unexpected reserve left");
    }

    /// @notice `coverDebt`, sending exactly the debt with the call.
    function coverWatcherDebt() external {
        _on(LASNA);
        uint256 pk = _deployerKey();
        uint256 owed = IDebt(SYSTEM).debt(WATCHER);
        require(owed > 0, "REFUSED: the watcher owes nothing");
        vm.startBroadcast(pk);
        MoochWatcher(WATCHER).coverDebt{value: owed}();
        vm.stopBroadcast();
        require(IDebt(SYSTEM).debt(WATCHER) == 0, "debt remains");
    }

    /// @notice Fund the watcher by direct transfer, as its notes require.
    function topUpWatcher() external {
        _on(LASNA);
        uint256 pk = _deployerKey();
        uint256 amount = vm.envUint("AMOUNT");
        uint256 before_ = WATCHER.balance;
        vm.startBroadcast(pk);
        (bool ok,) = WATCHER.call{value: amount}("");
        vm.stopBroadcast();
        require(ok && WATCHER.balance == before_ + amount, "not received");
    }
}
