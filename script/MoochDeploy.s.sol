// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {MoochWatcher} from "../src/MoochWatcher.sol";

/// @title MoochDeploy
/// @notice The deployment wiring, shared by the live scripts (below) and the fork tests, so the dry run exercises exactly
///         the code the live deploy will run.
///
/// @dev Binding between vault and watcher (the two reference each other, on different chains):
///      1. deploy the WATCHER on Reactive (Lasna). It needs no vault address.
///      2. deploy the VAULT on the destination chain with the watcher's address as its immutable callback sender.
///      3. call `watcher.setVault(vault)` once, from the watcher's owner, then verify both directions on-chain.
///      The alternative, predicting both addresses from deployer nonces and binding them immutably, was rejected. It would
///      remove the one-time setter, but it fails closed only after the fact: one stray transaction from either deployer
///      shifts a nonce, the binding is then permanently wrong, and the watcher (immutable) must be redeployed. The chosen
///      order uses real, already-deployed addresses at every step, so there is nothing to predict; the remaining risk, a
///      wrong address passed to `setVault`, is removed by the script reading the address from the deployment and `_verify`
///      checking both directions before any funds move. The watcher has no vault until `setVault`, and callbacks are simply
///      not requested in that window. The has-code guard in `setVault` cannot help across chains (the vault has no code on
///      the Reactive network), so it applies only to same-chain deployments; verification replaces it here.
abstract contract MoochDeploy is Script {
    struct WatcherConfig {
        uint256 originChainId;
        uint256 destChainId;
        address leader;
        address originPoolManager;
        address[] tokens; // origin-chain tokens the leader is followed for (include the base)
        PoolKey[] pools; // origin-chain pools whose Swap logs corroborate (hookless, ERC20)
        uint64 callbackGas;
        uint256 reserve; // lREACT sent with the deployment, the balance the system contract settles fees from
    }

    struct VaultConfig {
        address owner; // the account that will send the configuration calls (the broadcaster, or the test contract)
        address callbackProxy; // the Reactive callback proxy on the destination chain
        address watcher;
        address poolManager; // the destination chain's v4 PoolManager
        address leader;
        address localBase; // WETH here
        address remoteBase; // the same asset on the origin chain
        uint8 baseDecimals;
        address localToken;
        address remoteToken;
        uint8 tokenDecimals;
        uint24 fee;
        int24 tickSpacing;
        MoochVault.Limits limits;
        bool enable;
    }

    /// @dev Conservative testnet limits (18-decimal WETH): buys up to 0.01, exposure 0.05, 0.05 per hour, 3% buy and 5% exit
    ///      tolerance, breaker after 3 hard failures, drawdown stop at 0.01 of realized loss.
    function defaultLimits() public pure returns (MoochVault.Limits memory l) {
        l.maxSlippageBps = 300;
        l.exitSlippageBps = 500;
        l.failureStreakThreshold = 3;
        l.perTradeCap = 0.01 ether;
        l.maxOpenExposure = 0.05 ether;
        l.rollingWindow = 3600;
        l.rollingWindowBuyCap = 0.05 ether;
        l.minBuySize = 0.0001 ether;
        l.maxDrawdown = 0.01 ether;
    }

    function _deployWatcher(WatcherConfig memory c) internal returns (MoochWatcher w) {
        w = new MoochWatcher{value: c.reserve}(
            c.originChainId, c.destChainId, c.leader, c.originPoolManager, c.tokens, c.pools, c.callbackGas
        );
    }

    /// @dev Deploys the vault (the caller becomes its owner), configures the base, one token and its pool, and optionally
    ///      enables mirroring.
    function _deployVault(VaultConfig memory c) internal returns (MoochVault v) {
        v = new MoochVault(
            IPayable(payable(c.callbackProxy)),
            c.watcher,
            IPoolManager(c.poolManager),
            c.owner,
            c.leader,
            c.localBase,
            c.remoteBase,
            c.baseDecimals,
            c.limits
        );
        v.configureToken(c.remoteToken, c.localToken, c.tokenDecimals, c.remoteBase, c.fee, c.tickSpacing);
        if (c.enable) v.setEnabled(true);
    }

    /// @dev The two checks run on different chains (the watcher on Reactive, the vault on the destination), so they are two
    ///      functions: each reverts unless its side points at the other. Run both before funding anything.
    function _verifyWatcherSide(MoochWatcher w, address vault_, address leader_) internal view {
        require(w.vault() == vault_, "watcher does not point at the vault");
        require(w.LEADER() == leader_, "watcher follows another leader");
    }

    function _verifyVaultSide(MoochVault v, address watcher_, address leader_) internal view {
        require(v._CALLBACK_SENDER() == watcher_, "vault does not accept this watcher");
        require(v.LEADER() == leader_, "vault follows another leader");
    }

    // ------------------------------------------------------------------ live entry points (never run in this step)

    function _env(string memory k) internal view returns (string memory) {
        return vm.envString(k);
    }

    /// @dev forge script script/MoochDeploy.s.sol:Live --sig "watcher()" --rpc-url $LASNA_RPC --broadcast
    function liveWatcher() internal {
        WatcherConfig memory c;
        c.originChainId = vm.envUint("ORIGIN_CHAIN_ID");
        c.destChainId = vm.envUint("DEST_CHAIN_ID");
        c.leader = vm.envAddress("LEADER");
        c.originPoolManager = vm.envAddress("ORIGIN_POOL_MANAGER");
        c.tokens = new address[](2);
        c.tokens[0] = vm.envAddress("ORIGIN_BASE");
        c.tokens[1] = vm.envAddress("ORIGIN_TOKEN");
        c.pools = new PoolKey[](1);
        (address a, address b) = c.tokens[0] < c.tokens[1] ? (c.tokens[0], c.tokens[1]) : (c.tokens[1], c.tokens[0]);
        c.pools[0] = PoolKey(
            Currency.wrap(a),
            Currency.wrap(b),
            uint24(vm.envUint("ORIGIN_POOL_FEE")),
            int24(vm.envInt("ORIGIN_POOL_TICK_SPACING")),
            IHooks(address(0))
        );
        c.callbackGas = uint64(vm.envOr("CALLBACK_GAS", uint256(650_000)));
        c.reserve = vm.envOr("WATCHER_RESERVE", uint256(1 ether));
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        MoochWatcher w = _deployWatcher(c);
        vm.stopBroadcast();
        emit Deployed("watcher", address(w));
    }

    function liveVault() internal {
        VaultConfig memory c;
        c.owner = vm.addr(vm.envUint("PRIVATE_KEY"));
        c.callbackProxy = vm.envAddress("CALLBACK_PROXY");
        c.watcher = vm.envAddress("WATCHER");
        c.poolManager = vm.envAddress("POOL_MANAGER");
        c.leader = vm.envAddress("LEADER");
        c.localBase = vm.envAddress("LOCAL_BASE");
        c.remoteBase = vm.envAddress("ORIGIN_BASE");
        c.baseDecimals = 18;
        c.localToken = vm.envAddress("LOCAL_TOKEN");
        c.remoteToken = vm.envAddress("ORIGIN_TOKEN");
        c.tokenDecimals = uint8(vm.envUint("TOKEN_DECIMALS"));
        c.fee = uint24(vm.envUint("LOCAL_POOL_FEE"));
        c.tickSpacing = int24(vm.envInt("LOCAL_POOL_TICK_SPACING"));
        c.limits = defaultLimits();
        c.enable = false; // enable by hand after the binding is verified and the vault is funded
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        MoochVault v = _deployVault(c);
        vm.stopBroadcast();
        emit Deployed("vault", address(v));
    }

    /// @dev Run on the Reactive network after both deployments: binds the watcher to the vault, then verifies the watcher
    ///      side. The vault side is verified with `verifyVault()` on the destination chain.
    function liveBind() internal {
        MoochWatcher w = MoochWatcher(payable(vm.envAddress("WATCHER")));
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        w.setVault(vm.envAddress("VAULT"));
        vm.stopBroadcast();
        _verifyWatcherSide(w, vm.envAddress("VAULT"), vm.envAddress("LEADER"));
    }

    function liveVerifyVault() internal view {
        _verifyVaultSide(MoochVault(payable(vm.envAddress("VAULT"))), vm.envAddress("WATCHER"), vm.envAddress("LEADER"));
    }

    event Deployed(string what, address at);
}

/// @dev Live entry points: `forge script script/MoochDeploy.s.sol:Live --sig "watcher()|vault()|bind()" ...` with the
///      environment documented in `.env.example`. Never run by the tests or by this step.
contract Live is MoochDeploy {
    function watcher() external {
        liveWatcher();
    }

    function vault() external {
        liveVault();
    }

    function bind() external {
        liveBind();
    }

    function verifyVault() external view {
        liveVerifyVault();
    }
}
