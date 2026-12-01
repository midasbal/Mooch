// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {PoolIdLibrary, PoolId} from "v4-core/types/PoolId.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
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
        uint64 callbackGas;
        uint256 reserve; // lREACT sent with the deployment, the balance the system contract settles fees from
        address owner; // the watcher's owner; it must send `setVault`, so the live script uses the broadcaster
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

    // ------------------------------------------------------------------ the pool the deployment accepts

    /// @dev The vault itself enforces the containment rules on pools and slippage (see its "Containment" notes). These
    ///      checks are the second line, run before the vault exists and again by `check()`. `MIN_POOL_FEE` equals the vault's
    ///      (internal) constant, and `MAX_EXIT_SLIPPAGE_BPS` equals its public `MAX_SLIPPAGE_BPS`, which bounds every
    ///      slippage field. The spacing is stricter here: exactly the
    ///      vault's minimum of 1,000. Two rules are checked HERE ONLY, on the state of that moment; the vault enforces
    ///      neither. DEPTH: own liquidity this many times the largest holding lets the whole holding exit in one sale, at
    ///      fees up to `MAX_POOL_FEE`, until the token's price has risen about 3.9 times (0.3 percent fee) or 2.9 times
    ///      (1 percent) from where it was bought (computed; tested up to double). FEE CEILING: at higher fees one sale takes
    ///      less of the pool, and this depth stops being enough (computed: from about 2.7 percent).
    int24 public constant REQUIRED_TICK_SPACING = 1_000;
    uint24 public constant MIN_POOL_FEE = 1_190;
    uint24 public constant MAX_POOL_FEE = 10_000;
    uint16 public constant MAX_EXIT_SLIPPAGE_BPS = 500;
    uint256 public constant REQUIRED_DEPTH_MULTIPLE = 40;
    /// @dev How far below the spot the depth must hold: a little over 10 percent of price (1,054 ticks).
    int24 internal constant DEPTH_REACH_TICKS = 1_060;

    /// @dev What the check needs of a pool: spot, active liquidity, and `liquidityNet` at the two spacing boundaries ahead
    ///      of the spot in the direction an exit moves the price, nearest first (zero where nothing is initialized).
    struct PoolShape {
        uint160 sqrtP;
        int24 tick;
        uint128 liquidity;
        int128 netNear;
        int128 netFar;
    }

    /// @dev Selling currency0 lowers the tick, selling currency1 raises it. A boundary at the current tick is ahead of a
    ///      falling price (it is crossed on the way down) and behind a rising one.
    function _boundariesAhead(int24 tick, int24 spacing, bool tokenIsCurrency0)
        internal
        pure
        returns (int24 near, int24 far)
    {
        int24 floor_ = tick / spacing;
        if (tick < 0 && tick % spacing != 0) floor_--;
        floor_ *= spacing;
        if (tokenIsCurrency0) return (floor_, floor_ - spacing);
        return (floor_ + spacing, floor_ + 2 * spacing);
    }

    /// @dev The PoolManager storage slot whose high half is a tick's `liquidityNet`.
    function _tickSlot(bytes32 poolId, int24 tick) internal pure returns (bytes32) {
        bytes32 state = keccak256(abi.encodePacked(poolId, bytes32(uint256(6))));
        return keccak256(abi.encodePacked(int256(tick), bytes32(uint256(state) + 4)));
    }

    /// @dev False when the exit tolerance does not clear the pool fee (by the vault's 1 bp margin), so that no exit could
    ///      ever fill. The vault accepts such a setting: its exits would all be refused by the price guard.
    function _anExitCanFill(uint24 fee, uint16 exitSlippageBps) internal pure returns (bool) {
        uint256 floorRatio = uint256(10_000 - exitSlippageBps) * 1e14;
        return FullMath.mulDivRoundingUp(floorRatio + 1e14, 1_000_000, 1_000_000 - fee) < 1e18;
    }

    /// @dev Why this pool and these limits are refused, or the empty string.
    function _containmentRefusal(
        PoolShape memory s,
        uint24 fee,
        int24 tickSpacing,
        bool tokenIsCurrency0,
        MoochVault.Limits memory l
    ) internal pure returns (string memory) {
        if (tickSpacing != REQUIRED_TICK_SPACING) return "the pool's tick spacing must be 1000";
        if (fee < MIN_POOL_FEE) return "the pool fee is below the vault's minimum";
        if (fee > MAX_POOL_FEE) return "the pool fee is above 1 percent";
        // a buy tolerance may not be wider than the exit one, so the cap on exits is a cap on buys
        if (
            l.exitSlippageBps > MAX_EXIT_SLIPPAGE_BPS || l.maxSlippageBps > l.exitSlippageBps
                || l.perTokenMaxSlippageBps > MAX_EXIT_SLIPPAGE_BPS
        ) {
            return "the slippage limits are outside the vault's cap";
        }
        uint256 holding = l.maxOpenExposure;
        if (holding == 0) return "maxOpenExposure must be set: the pool depth is judged against it";
        if (l.perTokenCap != 0 && l.perTokenCap < holding) holding = l.perTokenCap;
        if (!_anExitCanFill(fee, l.exitSlippageBps)) {
            return "the exit slippage does not clear the pool fee: no exit could fill";
        }
        // the liquidity that makes the BASE side of the virtual reserve the required multiple of the holding
        uint256 need = holding * REQUIRED_DEPTH_MULTIPLE;
        uint256 required = tokenIsCurrency0
            ? FullMath.mulDivRoundingUp(need, 1 << 96, s.sqrtP) // base is currency1: reserve is L * sqrtP
            : FullMath.mulDivRoundingUp(need, s.sqrtP, 1 << 96); // base is currency0: reserve is L / sqrtP
        if (s.liquidity < required) return "the pool is shallower than 40 times the holding cap at the spot";
        (int24 near, int24 far) = _boundariesAhead(s.tick, tickSpacing, tokenIsCurrency0);
        int256 active = int256(uint256(s.liquidity));
        for (uint256 i = 0; i < 2; i++) {
            int256 distance = int256(s.tick) - int256(i == 0 ? near : far);
            if (distance < 0) distance = -distance;
            if (distance > DEPTH_REACH_TICKS) break;
            int256 net = i == 0 ? s.netNear : s.netFar;
            active = tokenIsCurrency0 ? active - net : active + net;
            if (active < int256(required)) {
                return "the pool thins below 40 times the holding cap within 10 percent below the spot";
            }
        }
        return "";
    }

    // ------------------------------------------------------------------ more than one base

    /// @dev The vault's own limit on bases over its life, removed ones included (its `MAX_BASES`, which is internal).
    uint256 public constant MAX_DEPLOY_BASES = 4;
    /// @dev The storage slot of the vault's private list of every base it was ever configured with (`_baseRemotes`). It is
    ///      the only complete record on-chain. A test compares what this slot holds with a real vault's configuration.
    uint256 internal constant VAULT_BASE_LIST_SLOT = 17;

    /// @dev One base: the asset on both chains, and the two pools that trade the token against it.
    struct BaseSlot {
        address originBase;
        address localBase;
        uint24 originFee;
        int24 originTs;
        uint24 localFee;
        int24 localTs;
    }

    /// @dev How many base slots the environment declares. Slot 1 is required; the others must be filled in order, each with
    ///      both addresses; a fifth is refused. `originSet[i]` and `localSet[i]` are about slot i + 1.
    function _slotCount(bool[5] memory originSet, bool[5] memory localSet)
        internal
        pure
        returns (uint256 n, string memory why)
    {
        if (!originSet[0] || !localSet[0]) return (0, "ORIGIN_BASE and LOCAL_BASE are required");
        for (uint256 i = 0; i < 5; i++) {
            if (originSet[i] != localSet[i]) {
                return (0, "every base needs both ORIGIN_BASE_<n> and LOCAL_BASE_<n>");
            }
            if (!originSet[i]) continue;
            if (i == MAX_DEPLOY_BASES) return (0, "at most 4 bases: the vault refuses a fifth");
            if (i != n) return (0, "bases must be numbered without a gap");
            n++;
        }
    }

    /// @dev Why this list of bases cannot be used with this token, or the empty string.
    function _slotsRefusal(BaseSlot[] memory slots, address originToken, address localToken)
        internal
        pure
        returns (string memory)
    {
        if (slots.length == 0 || slots.length > MAX_DEPLOY_BASES) return "between 1 and 4 bases are needed";
        for (uint256 i = 0; i < slots.length; i++) {
            BaseSlot memory a = slots[i];
            if (a.originBase == address(0) || a.localBase == address(0)) return "a base address is zero";
            if (a.originBase == originToken || a.localBase == localToken) return "a base is the token itself";
            for (uint256 j = 0; j < i; j++) {
                if (slots[j].originBase == a.originBase) return "two bases have the same ORIGIN_BASE";
                if (slots[j].localBase == a.localBase) return "two bases have the same LOCAL_BASE";
            }
        }
        return "";
    }

    /// @dev The tokens a watcher must follow: every origin base, then the token.
    function _tokensToWatch(BaseSlot[] memory slots, address originToken) internal pure returns (address[] memory t) {
        t = new address[](slots.length + 1);
        for (uint256 i = 0; i < slots.length; i++) {
            t[i] = slots[i].originBase;
        }
        t[slots.length] = originToken;
    }

    function _contains(address[] memory list, address a) internal pure returns (bool) {
        for (uint256 i = 0; i < list.length; i++) {
            if (list[i] == a) return true;
        }
        return false;
    }

    /// @dev Why a watcher's followed tokens are not exactly the declared bases and the token, or the empty string.
    function _watchedRefusal(address[] memory watched, BaseSlot[] memory slots, address originToken)
        internal
        pure
        returns (string memory)
    {
        address[] memory want = _tokensToWatch(slots, originToken);
        if (watched.length != want.length) return "watcher does not follow exactly the declared bases and the token";
        for (uint256 i = 0; i < want.length; i++) {
            if (!_contains(watched, want[i])) {
                return "watcher's tokens are not the declared ORIGIN_BASEs and ORIGIN_TOKEN";
            }
        }
        return "";
    }

    /// @dev Why the bases on a vault are not the declared ones. `onVault` is every base the vault ever had and `active`
    ///      which of them it still mirrors. Returns the first offending address with the reason; ("", 0) when they agree.
    ///      A removed base that is not declared is allowed: the vault does not mirror against it.
    function _vaultBasesRefusal(address[] memory onVault, bool[] memory active, BaseSlot[] memory slots)
        internal
        pure
        returns (string memory why, address who)
    {
        for (uint256 i = 0; i < onVault.length; i++) {
            if (!active[i]) continue;
            bool declared;
            for (uint256 j = 0; j < slots.length; j++) {
                if (slots[j].originBase == onVault[i]) declared = true;
            }
            if (!declared) return ("the vault has an active base that the environment does not declare", onVault[i]);
        }
        for (uint256 j = 0; j < slots.length; j++) {
            bool found;
            for (uint256 i = 0; i < onVault.length; i++) {
                if (onVault[i] == slots[j].originBase && active[i]) found = true;
            }
            if (!found) return ("a declared base is not an active base of the vault", slots[j].originBase);
        }
        return ("", address(0));
    }

    /// @dev Adds a further base and the token's pool against it to a vault being set up. The caller is the owner.
    function _addBase(
        MoochVault v,
        BaseSlot memory b,
        address remoteToken,
        address localToken,
        uint8 decimals,
        MoochVault.Limits memory limits_
    ) internal {
        v.configureBase(b.originBase, b.localBase, decimals, limits_);
        v.configureToken(remoteToken, localToken, decimals, b.originBase, b.localFee, b.localTs);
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

    /// @dev The callback gas the watcher is deployed with unless `CALLBACK_GAS` says otherwise. It is the delivery
    ///      transaction's whole gas limit: the base cost, the proxy's own work and the proxy's reserve of 130,000
    ///      (owner-changeable) come out of it, and the vault receives about 612,700 (measured on 2026-12-01 by replaying
    ///      live deliveries; `tools/gas_probe.py` measures it again). The watcher CONTRACT accepts 650,000 to 900,000.
    uint64 public constant DEFAULT_CALLBACK_GAS = 800_000;
    /// @dev The least this script accepts. The watcher contract's own minimum, 650,000, is too permissive: the vault then
    ///      receives only about 465,000, which two measured two-attempt exits (472,000 and 519,500) do not fit. The script
    ///      cannot change the contract, so it refuses here; a watcher deployed by other means is not protected by this.
    uint64 public constant MIN_DEPLOY_CALLBACK_GAS = 800_000;

    /// @dev Why a requested callback gas is refused, or the empty string. Takes the full word, so that a huge value cannot
    ///      pass by being cut to 64 bits.
    function _callbackGasRefusal(uint256 requested) internal pure returns (string memory) {
        if (requested < MIN_DEPLOY_CALLBACK_GAS) return "CALLBACK_GAS is below 800000, the least this script deploys or accepts";
        if (requested > type(uint64).max) return "CALLBACK_GAS does not fit 64 bits";
        return "";
    }

    function _deployWatcher(WatcherConfig memory c) internal returns (MoochWatcher w) {
        w = new MoochWatcher{value: c.reserve}(
            c.originChainId, c.destChainId, c.leader, c.originPoolManager, c.tokens, c.callbackGas, c.owner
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
}

/// @dev Moves a pool's price to a target by swapping with a price limit, paying from and paying out to the caller. Used only by
///      `Live.align()` on the private mock pools of the testnet stand-up. Deployed once per alignment.
contract PriceAligner is IUnlockCallback {
    IPoolManager public immutable PM;

    struct Job {
        PoolKey key;
        bool zeroForOne;
        uint160 limit;
        uint256 maxIn;
        address who;
    }

    constructor(IPoolManager pm_) {
        PM = pm_;
    }

    function align(PoolKey calldata key, bool zeroForOne, uint160 limit, uint256 maxIn) external {
        PM.unlock(abi.encode(Job(key, zeroForOne, limit, maxIn, msg.sender)));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(PM), "not the PoolManager");
        Job memory j = abi.decode(data, (Job));
        BalanceDelta d = PM.swap(j.key, SwapParams(j.zeroForOne, -int256(j.maxIn), j.limit), "");
        (Currency cIn, Currency cOut, int128 owed, int128 got) = j.zeroForOne
            ? (j.key.currency0, j.key.currency1, d.amount0(), d.amount1())
            : (j.key.currency1, j.key.currency0, d.amount1(), d.amount0());
        if (owed < 0) {
            PM.sync(cIn);
            (bool ok,) = Currency.unwrap(cIn)
                .call(
                    abi.encodeWithSignature(
                        "transferFrom(address,address,uint256)", j.who, address(PM), uint256(uint128(-owed))
                    )
                );
            require(ok, "payment to the PoolManager failed");
            PM.settle();
        }
        if (got > 0) PM.take(cOut, j.who, uint256(uint128(got)));
        return "";
    }
}

/// @dev Live entry points. Run each with `forge script script/MoochDeploy.s.sol:Live --sig "<fn>()" --ffi [--rpc-url <that
///      chain's RPC> --broadcast]`; the environment is documented in `.env.example`. Order, recording each address in `.env`:
///      watcher (Reactive) -> record WATCHER -> vault (destination) -> record VAULT -> align (if the pools drifted) ->
///      check (must print GO) -> bind (Reactive) -> check again -> fund -> enable. Never run by the tests.
///
///      Cross-chain reads. A forge script cannot hold forks of different network types (Base and the Reactive chain), so every
///      verification read goes through `cast rpc` over `--ffi`, against the RPC named in the environment
///      (`LASNA_RPC`, `BASE_SEPOLIA_RPC`, `UNICHAIN_SEPOLIA_RPC`). Reads only; nothing is sent by `check()`.
///
///      The vault step and `check()` also refuse a local pool outside the containment rules above (tick spacing 1000, a fee
///      from the vault's minimum to 1 percent, the slippage limits, and depth 40 times the holding cap down to about 10
///      percent below the spot). What `check()` compares, and what it leaves out, is listed on `_verifyAll`.
///
///      Safety properties, each tested on local forks (see REPORT-build13.md; the containment refusal was added later and
///      is tested as a pure function, not through a live run):
///      - every step asserts the chain it runs on;
///      - deploy steps refuse if their address is already recorded, so a step cannot silently deploy twice;
///      - `bind()` runs the whole cross-chain verification itself and sends nothing unless it passes;
///      - the vault's deployment and its configuration are two transactions (configureToken is owner-only and ownership
///        transfer is two-step, so one transaction would need a vault constructor change). The script simulates both before
///        sending either, and the verification refuses a vault that is not fully configured, so a half-done vault is never bound.
contract Live is MoochDeploy {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    event Deployed(string what, address at);

    struct Env {
        uint256 reactiveChain;
        uint256 originChain;
        uint256 destChain;
        address deployer;
        address leader;
        address originPm;
        address originBase;
        address originToken;
        uint24 originFee;
        int24 originTs;
        address proxy;
        address localPm;
        address localBase;
        address localToken;
        uint8 decimals;
        uint24 localFee;
        int24 localTs;
        address watcher;
        address vault;
        uint64 callbackGas;
        uint256 minWatcherBalance;
        uint256 priceBps;
        BaseSlot[] bases; // every declared base; the first is the one in the base fields above
        uint256 vaultFromBlock; // 0: pools are looked for among watched and declared tokens only
    }

    // ------------------------------------------------------------------ environment

    function _addrOrZero(string memory name) internal view returns (address) {
        string memory v = vm.envOr(name, string(""));
        if (bytes(v).length == 0) return address(0);
        return vm.parseAddress(v);
    }

    function _env() internal view returns (Env memory e) {
        e.reactiveChain = vm.envOr("REACTIVE_CHAIN_ID", uint256(5318007));
        e.originChain = vm.envUint("ORIGIN_CHAIN_ID");
        e.destChain = vm.envUint("DEST_CHAIN_ID");
        e.deployer = _deployerAddress();
        e.leader = vm.envAddress("LEADER");
        e.originPm = vm.envAddress("ORIGIN_POOL_MANAGER");
        e.originBase = vm.envAddress("ORIGIN_BASE");
        e.originToken = vm.envAddress("ORIGIN_TOKEN");
        e.originFee = uint24(vm.envUint("ORIGIN_POOL_FEE"));
        e.originTs = int24(vm.envInt("ORIGIN_POOL_TICK_SPACING"));
        e.proxy = vm.envAddress("CALLBACK_PROXY");
        e.localPm = vm.envAddress("POOL_MANAGER");
        e.localBase = vm.envAddress("LOCAL_BASE");
        e.localToken = vm.envAddress("LOCAL_TOKEN");
        e.decimals = uint8(vm.envUint("TOKEN_DECIMALS"));
        e.localFee = uint24(vm.envUint("LOCAL_POOL_FEE"));
        e.localTs = int24(vm.envInt("LOCAL_POOL_TICK_SPACING"));
        e.watcher = _addrOrZero("WATCHER");
        e.vault = _addrOrZero("VAULT");
        e.callbackGas = _callbackGas();
        e.minWatcherBalance = vm.envOr("MIN_WATCHER_BALANCE", uint256(0.5 ether));
        e.priceBps = vm.envOr("PRICE_TOLERANCE_BPS", uint256(150));
        e.vaultFromBlock = vm.envOr("VAULT_FROM_BLOCK", uint256(0));
        e.bases = _envBases(e);
    }

    /// @dev Base 1 from ORIGIN_BASE and LOCAL_BASE; bases 2 to 4 from the same names with `_2`, `_3`, `_4`. Their pool fees
    ///      and spacings (the same names, suffixed) default to base 1's.
    function _envBases(Env memory e) internal view returns (BaseSlot[] memory slots) {
        bool[5] memory originSet;
        bool[5] memory localSet;
        originSet[0] = true;
        localSet[0] = true;
        for (uint256 i = 1; i < 5; i++) {
            string memory n = vm.toString(i + 1);
            originSet[i] = bytes(vm.envOr(string.concat("ORIGIN_BASE_", n), string(""))).length != 0;
            localSet[i] = bytes(vm.envOr(string.concat("LOCAL_BASE_", n), string(""))).length != 0;
        }
        (uint256 count, string memory why) = _slotCount(originSet, localSet);
        require(bytes(why).length == 0, string.concat("REFUSED: ", why));
        slots = new BaseSlot[](count);
        slots[0] = BaseSlot(e.originBase, e.localBase, e.originFee, e.originTs, e.localFee, e.localTs);
        for (uint256 i = 1; i < count; i++) {
            string memory x = string.concat("_", vm.toString(i + 1));
            slots[i] = BaseSlot(
                vm.envAddress(string.concat("ORIGIN_BASE", x)),
                vm.envAddress(string.concat("LOCAL_BASE", x)),
                uint24(vm.envOr(string.concat("ORIGIN_POOL_FEE", x), uint256(e.originFee))),
                int24(vm.envOr(string.concat("ORIGIN_POOL_TICK_SPACING", x), int256(e.originTs))),
                uint24(vm.envOr(string.concat("LOCAL_POOL_FEE", x), uint256(e.localFee))),
                int24(vm.envOr(string.concat("LOCAL_POOL_TICK_SPACING", x), int256(e.localTs)))
            );
        }
    }

    /// @dev The deployer's address. `DEPLOYER_ADDRESS`, a public value, lets the read-only `check()` run without a key; the
    ///      steps that send still need `PRIVATE_KEY`, and the two must name the same account.
    function _deployerAddress() internal view returns (address) {
        address declared = _addrOrZero("DEPLOYER_ADDRESS");
        uint256 pk = vm.envOr("PRIVATE_KEY", uint256(0));
        (address who, string memory why) = _pickDeployer(declared, pk == 0 ? address(0) : vm.addr(pk));
        require(bytes(why).length == 0, string.concat("REFUSED: ", why));
        return who;
    }

    function _pickDeployer(address declared, address fromKey) internal pure returns (address, string memory) {
        if (declared == address(0)) {
            if (fromKey == address(0)) return (address(0), "set PRIVATE_KEY, or DEPLOYER_ADDRESS for check()");
            return (fromKey, "");
        }
        if (fromKey != address(0) && fromKey != declared) {
            return (address(0), "DEPLOYER_ADDRESS is not the address of PRIVATE_KEY");
        }
        return (declared, "");
    }

    /// @dev A COPY of the environment with base `i` (from 0) in the single-base fields, which the per-base checks read.
    function _withBase(Env memory e, uint256 i) internal pure returns (Env memory c) {
        c = abi.decode(abi.encode(e), (Env));
        BaseSlot memory b = e.bases[i];
        c.originBase = b.originBase;
        c.localBase = b.localBase;
        c.originFee = b.originFee;
        c.originTs = b.originTs;
        c.localFee = b.localFee;
        c.localTs = b.localTs;
    }

    function _requireSlots(Env memory e) internal pure {
        string memory why = _slotsRefusal(e.bases, e.originToken, e.localToken);
        require(bytes(why).length == 0, string.concat("REFUSED: ", why));
    }

    /// @dev Every live entry point reads the environment through here, so each one, `check()` included, refuses a request
    ///      below the script's minimum.
    function _callbackGas() internal view returns (uint64) {
        uint256 requested = _callbackGasRequested();
        string memory why = _callbackGasRefusal(requested);
        require(bytes(why).length == 0, string.concat("REFUSED: ", why));
        return uint64(requested);
    }

    /// @dev `virtual` so that a test can ask for a value without changing the process environment.
    function _callbackGasRequested() internal view virtual returns (uint256) {
        return vm.envOr("CALLBACK_GAS", uint256(DEFAULT_CALLBACK_GAS));
    }

    function _s(address a) internal pure returns (string memory) {
        return vm.toString(a);
    }

    function _requireChain(uint256 expected, string memory what) internal view {
        require(
            block.chainid == expected,
            string.concat(
                "REFUSED: ",
                what,
                ": this RPC is chain ",
                vm.toString(block.chainid),
                " but this step belongs on chain ",
                vm.toString(expected)
            )
        );
    }

    function _key(address a, address b, uint24 fee, int24 ts) internal pure returns (PoolKey memory) {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        return PoolKey(Currency.wrap(c0), Currency.wrap(c1), fee, ts, IHooks(address(0)));
    }

    // ------------------------------------------------------------------ reads over ffi (any chain, read only)

    function _sh(string memory cmd) internal returns (bytes memory) {
        string[] memory c = new string[](3);
        c[0] = "sh";
        c[1] = "-c";
        c[2] = cmd;
        return vm.ffi(c);
    }

    /// @dev `eth_call` against the RPC named by the environment variable `rpcVar`. Empty bytes when the call reverts or the
    ///      target has no code. `virtual` so that a test can answer it from a local deployment.
    function _call(string memory rpcVar, address to, bytes memory data) internal virtual returns (bytes memory) {
        return _sh(
            string.concat(
                "r=$(cast rpc eth_call '{\"to\":\"",
                _s(to),
                "\",\"data\":\"",
                vm.toString(data),
                "\"}' latest --rpc-url \"$",
                rpcVar,
                "\" 2>/dev/null) && echo \"$r\" | tr -d '\"' || echo 0x"
            )
        );
    }

    function _codeLen(string memory rpcVar, address a) internal virtual returns (uint256) {
        return _sh(string.concat("cast code ", _s(a), " --rpc-url \"$", rpcVar, "\" 2>/dev/null || echo 0x")).length;
    }

    /// @dev A decimal number printed by a command. The prefix keeps `vm.ffi` from decoding digits that happen to look like hex.
    function _num(string memory cmd) internal returns (uint256) {
        bytes memory o = _sh(string.concat("printf 'v=%s' \"$(", cmd, ")\""));
        bytes memory d = new bytes(o.length - 2);
        for (uint256 i = 0; i < d.length; i++) {
            d[i] = o[i + 2];
        }
        return vm.parseUint(string(d));
    }

    function _balance(string memory rpcVar, address a) internal virtual returns (uint256) {
        return _num(string.concat("cast balance ", _s(a), " --rpc-url \"$", rpcVar, "\""));
    }

    function _chainOf(string memory rpcVar) internal virtual returns (uint256) {
        return _num(string.concat("cast chain-id --rpc-url \"$", rpcVar, "\""));
    }

    /// @dev A storage word. Empty bytes when it cannot be read. `virtual` for the same reason as `_call`.
    function _storage(string memory rpcVar, address a, bytes32 slot) internal virtual returns (bytes memory) {
        return _sh(
            string.concat(
                "cast storage ", _s(a), " ", vm.toString(slot), " --rpc-url \"$", rpcVar, "\" 2>/dev/null || echo 0x"
            )
        );
    }

    /// @dev Every token the vault's logs ever show configured, from `tools/vault_tokens.py` (all of the range or nothing).
    function _scannedTokens(Env memory e) internal virtual returns (address[] memory) {
        bytes memory o = _sh(
            string.concat(
                "python3 tools/vault_tokens.py BASE_SEPOLIA_RPC ", _s(e.vault), " ", vm.toString(e.vaultFromBlock),
                " || echo 0x"
            )
        );
        require(o.length >= 64, "NO-GO: the vault's logs could not be read completely from VAULT_FROM_BLOCK");
        return abi.decode(o, (address[]));
    }

    function _addrAt(string memory rpcVar, address to, string memory sig, string memory what)
        internal
        returns (address)
    {
        bytes memory d = _call(rpcVar, to, abi.encodeWithSignature(sig));
        require(d.length >= 32, string.concat("NO-GO: ", what, " is not readable on ", _s(to)));
        return abi.decode(d, (address));
    }

    function _uintAt(string memory rpcVar, address to, string memory sig, string memory what)
        internal
        returns (uint256)
    {
        bytes memory d = _call(rpcVar, to, abi.encodeWithSignature(sig));
        require(d.length >= 32, string.concat("NO-GO: ", what, " is not readable on ", _s(to)));
        return abi.decode(d, (uint256));
    }

    function _decimalsOf(string memory rpcVar, address token, string memory what) internal returns (uint8) {
        bytes memory d = _call(rpcVar, token, abi.encodeWithSignature("decimals()"));
        require(d.length >= 32, string.concat("NO-GO: ", what, ": decimals() is not readable on ", _s(token)));
        return uint8(abi.decode(d, (uint256)));
    }

    /// @dev A pool's (sqrtPriceX96, tick, liquidity) from the PoolManager's storage, over ffi.
    function _pool(string memory rpcVar, address pm, PoolKey memory k)
        internal
        returns (uint160 sqrtP, int24 tick, uint128 liq)
    {
        bytes32 slot = keccak256(abi.encodePacked(PoolId.unwrap(k.toId()), bytes32(uint256(6))));
        bytes memory a = _call(rpcVar, pm, abi.encodeWithSignature("extsload(bytes32)", slot));
        bytes memory b = _call(rpcVar, pm, abi.encodeWithSignature("extsload(bytes32)", bytes32(uint256(slot) + 3)));
        require(
            a.length >= 32 && b.length >= 32,
            "NO-GO: the PoolManager's state is not readable (wrong ORIGIN or local POOL_MANAGER?)"
        );
        uint256 w = abi.decode(a, (uint256));
        sqrtP = uint160(w);
        tick = int24(uint24(w >> 160));
        liq = uint128(abi.decode(b, (uint256)));
    }

    /// @dev Reverts unless the local pool, as it is now, is one the deployment accepts (`_containmentRefusal`).
    function _requireContained(Env memory e) internal {
        PoolKey memory k = _key(e.localBase, e.localToken, e.localFee, e.localTs);
        bool tokenIs0 = e.localToken < e.localBase;
        PoolShape memory s;
        (s.sqrtP, s.tick, s.liquidity) = _pool("BASE_SEPOLIA_RPC", e.localPm, k);
        require(s.sqrtP != 0, "NO-GO: the local pool is not initialized (fee or spacing wrong, or it does not exist)");
        if (e.localTs == REQUIRED_TICK_SPACING) {
            (int24 near, int24 far) = _boundariesAhead(s.tick, e.localTs, tokenIs0);
            s.netNear = _netAt("BASE_SEPOLIA_RPC", e.localPm, PoolId.unwrap(k.toId()), near);
            s.netFar = _netAt("BASE_SEPOLIA_RPC", e.localPm, PoolId.unwrap(k.toId()), far);
        }
        string memory why = _containmentRefusal(s, e.localFee, e.localTs, tokenIs0, defaultLimits());
        require(bytes(why).length == 0, string.concat("REFUSED: ", why));
    }

    function _netAt(string memory rpcVar, address pm, bytes32 poolId, int24 tick) internal returns (int128) {
        bytes memory w = _call(rpcVar, pm, abi.encodeWithSignature("extsload(bytes32)", _tickSlot(poolId, tick)));
        require(w.length >= 32, "NO-GO: the PoolManager's tick state is not readable");
        return int128(int256(abi.decode(w, (uint256)) >> 128));
    }

    // ------------------------------------------------------------------ the three chain checks

    function _watchedTokensOf(Env memory e) internal returns (address[] memory) {
        bytes memory tk = _call("LASNA_RPC", e.watcher, abi.encodeWithSignature("watchedTokens()"));
        require(tk.length >= 64, "NO-GO: watchedTokens() is not readable");
        return abi.decode(tk, (address[]));
    }

    /// @dev Reactive chain. Returns whether the watcher is already bound to VAULT; reverts if it is bound elsewhere.
    function _checkWatcher(Env memory e) internal returns (bool bound) {
        require(_chainOf("LASNA_RPC") == e.reactiveChain, "NO-GO: LASNA_RPC is not the Reactive chain");
        require(
            _codeLen("LASNA_RPC", e.watcher) > 0,
            string.concat("NO-GO: WATCHER ", _s(e.watcher), " has no contract code on the Reactive chain")
        );
        require(
            _addrAt("LASNA_RPC", e.watcher, "OWNER()", "watcher OWNER") == e.deployer,
            "NO-GO: watcher owner is not the deployer key"
        );
        require(
            _addrAt("LASNA_RPC", e.watcher, "LEADER()", "watcher LEADER") == e.leader,
            "NO-GO: watcher follows a different LEADER than the environment"
        );
        require(
            _addrAt("LASNA_RPC", e.watcher, "POOL_MANAGER()", "watcher POOL_MANAGER") == e.originPm,
            "NO-GO: watcher's origin POOL_MANAGER differs from ORIGIN_POOL_MANAGER"
        );
        require(
            _uintAt("LASNA_RPC", e.watcher, "ORIGIN_CHAIN_ID()", "ORIGIN_CHAIN_ID") == e.originChain,
            "NO-GO: watcher's ORIGIN_CHAIN_ID differs from the environment"
        );
        require(
            _uintAt("LASNA_RPC", e.watcher, "DEST_CHAIN_ID()", "DEST_CHAIN_ID") == e.destChain,
            "NO-GO: watcher's DEST_CHAIN_ID differs from the environment"
        );
        require(
            _uintAt("LASNA_RPC", e.watcher, "CALLBACK_GAS_LIMIT()", "CALLBACK_GAS_LIMIT") == e.callbackGas,
            "NO-GO: watcher's callback gas differs from CALLBACK_GAS"
        );
        require(
            _uintAt("LASNA_RPC", e.watcher, "paused()", "paused") == 0
                && _uintAt("LASNA_RPC", e.watcher, "retired()", "retired") == 0,
            "NO-GO: watcher is paused or retired"
        );
        string memory wrong = _watchedRefusal(_watchedTokensOf(e), e.bases, e.originToken);
        require(bytes(wrong).length == 0, string.concat("NO-GO: ", wrong));
        require(
            _balance("LASNA_RPC", e.watcher) >= e.minWatcherBalance,
            "NO-GO: watcher balance is below MIN_WATCHER_BALANCE"
        );
        address v = _addrAt("LASNA_RPC", e.watcher, "vault()", "watcher vault");
        if (v == address(0)) return false;
        require(v == e.vault, string.concat("NO-GO: watcher is bound to ", _s(v), ", not to VAULT ", _s(e.vault)));
        return true;
    }

    /// @dev Everything about the vault: what is common to all bases, which bases it has, each declared base with its pool,
    ///      and every pool it could trade.
    function _checkVault(Env memory e) internal {
        _requireSlots(e);
        _checkVaultCommon(e);
        address[] memory onVault = _checkVaultBaseList(e);
        for (uint256 i = 0; i < e.bases.length; i++) {
            console2.log("checking base", i + 1, "of", e.bases.length);
            console2.log("  origin base", e.bases[i].originBase);
            _checkVaultBase(_withBase(e, i));
        }
        _checkEveryPool(e, onVault);
    }

    function _checkVaultCommon(Env memory e) internal {
        string memory R = "BASE_SEPOLIA_RPC";
        require(_chainOf(R) == e.destChain, "NO-GO: BASE_SEPOLIA_RPC is not the destination chain");
        require(_codeLen(R, e.proxy) > 0, "NO-GO: CALLBACK_PROXY has no code on the destination chain");
        require(_codeLen(R, e.localPm) > 0, "NO-GO: POOL_MANAGER has no code on the destination chain");
        require(
            _codeLen(R, e.vault) > 0,
            string.concat("NO-GO: VAULT ", _s(e.vault), " has no contract code on the destination chain")
        );
        bytes memory cs = _call(R, e.vault, abi.encodeWithSignature("_CALLBACK_SENDER()"));
        require(cs.length >= 32, string.concat("NO-GO: VAULT ", _s(e.vault), " does not look like a MoochVault"));
        require(
            abi.decode(cs, (address)) == e.watcher, "NO-GO: vault does not accept this WATCHER as its callback sender"
        );
        require(
            _addrAt(R, e.vault, "_SERVICE_PROVIDER()", "vault callback proxy") == e.proxy,
            "NO-GO: vault's callback proxy differs from CALLBACK_PROXY"
        );
        require(
            _addrAt(R, e.vault, "POOL_MANAGER()", "vault PoolManager") == e.localPm,
            "NO-GO: vault's PoolManager differs from POOL_MANAGER"
        );
        require(
            _addrAt(R, e.vault, "owner()", "vault owner") == e.deployer, "NO-GO: vault owner is not the deployer key"
        );
        require(
            _addrAt(R, e.vault, "LEADER()", "vault LEADER") == e.leader,
            "NO-GO: vault follows a different LEADER than the environment"
        );
        bytes memory t = _call(R, e.vault, abi.encodeWithSignature("tokens(address)", e.originToken));
        require(t.length >= 64, "NO-GO: tokens() is not readable");
        (address tl, bool ta) = abi.decode(t, (address, bool));
        require(
            ta && tl == e.localToken,
            "NO-GO: vault token is not configured as ORIGIN_TOKEN -> LOCAL_TOKEN (half-configured vault?)"
        );
        require(
            _decimalsOf(R, e.localToken, "LOCAL_TOKEN") == e.decimals,
            "NO-GO: LOCAL_TOKEN decimals differ from TOKEN_DECIMALS"
        );
    }

    /// @dev Every base the vault was ever configured with, read from its storage, must agree with the declared ones.
    function _checkVaultBaseList(Env memory e) internal returns (address[] memory onVault) {
        onVault = _vaultBaseList(e);
        bool[] memory active = new bool[](onVault.length);
        for (uint256 i = 0; i < onVault.length; i++) {
            (, active[i]) = _vaultBase(e, onVault[i]);
            if (!active[i]) console2.log("note: a removed base is on the vault (not mirrored)", onVault[i]);
        }
        (string memory why, address who) = _vaultBasesRefusal(onVault, active, e.bases);
        require(bytes(why).length == 0, string.concat("NO-GO: ", why, ": ", _s(who)));
    }

    function _vaultBaseList(Env memory e) internal returns (address[] memory list) {
        bytes memory w = _storage("BASE_SEPOLIA_RPC", e.vault, bytes32(VAULT_BASE_LIST_SLOT));
        require(w.length == 32, "NO-GO: the vault's list of bases is not readable");
        uint256 n = abi.decode(w, (uint256));
        require(n != 0 && n <= MAX_DEPLOY_BASES, "NO-GO: the vault's list of bases does not have 1 to 4 entries");
        list = new address[](n);
        uint256 first = uint256(keccak256(abi.encode(VAULT_BASE_LIST_SLOT)));
        for (uint256 i = 0; i < n; i++) {
            bytes memory item = _storage("BASE_SEPOLIA_RPC", e.vault, bytes32(first + i));
            require(item.length == 32, "NO-GO: the vault's list of bases is not readable");
            list[i] = abi.decode(item, (address));
        }
    }

    function _vaultBase(Env memory e, address originBase) internal returns (address local, bool active) {
        bytes memory b = _call("BASE_SEPOLIA_RPC", e.vault, abi.encodeWithSignature("bases(address)", originBase));
        require(b.length >= 96, "NO-GO: bases() is not readable");
        (local,, active) = abi.decode(b, (address, uint8, bool));
    }

    /// @dev No pool of the vault that could trade may be undeclared. Looked at: every watched and declared token (and, with
    ///      VAULT_FROM_BLOCK, every token in the vault's logs), against every base on the vault. The declared pairs are
    ///      checked in full by `_checkVaultBase`; any OTHER active pool of an active base is NO-GO.
    function _checkEveryPool(Env memory e, address[] memory onVault) internal {
        address[] memory watched = _watchedTokensOf(e);
        address[] memory scanned = new address[](0);
        if (e.vaultFromBlock != 0) scanned = _scannedTokens(e);
        for (uint256 i = 0; i < onVault.length; i++) {
            (, bool active) = _vaultBase(e, onVault[i]);
            _checkPoolsAgainst(e, watched, onVault[i], active);
            _checkPoolsAgainst(e, scanned, onVault[i], active);
        }
        if (e.vaultFromBlock != 0) {
            console2.log("pools: every token in the vault's logs was examined, from block", e.vaultFromBlock);
        } else {
            console2.log(
                "pools: watched and declared tokens examined. A pool for any other token cannot trade (the watcher does not report it) and is not listed; set VAULT_FROM_BLOCK to examine the vault's logs too."
            );
        }
    }

    function _checkPoolsAgainst(Env memory e, address[] memory toks, address originBase, bool baseActive) internal {
        for (uint256 i = 0; i < toks.length; i++) {
            if (toks[i] == e.originToken) continue; // the declared pair
            bytes memory p =
                _call("BASE_SEPOLIA_RPC", e.vault, abi.encodeWithSignature("pools(address,address)", toks[i], originBase));
            require(p.length >= 96, "NO-GO: pools() is not readable");
            (,, bool on) = abi.decode(p, (uint24, int24, bool));
            if (!on) continue;
            if (!baseActive) {
                console2.log("note: a pool of a removed base (not mirrored), token", toks[i]);
                continue;
            }
            require(
                false,
                string.concat(
                    "NO-GO: the vault has a pool the environment does not declare: token ",
                    _s(toks[i]),
                    " against base ",
                    _s(originBase)
                )
            );
        }
    }

    /// @dev One declared base (in the single-base fields of `e`): its configuration, limits, and the token's pool against it.
    function _checkVaultBase(Env memory e) internal {
        string memory R = "BASE_SEPOLIA_RPC";
        bytes memory b = _call(R, e.vault, abi.encodeWithSignature("bases(address)", e.originBase));
        require(b.length >= 96, "NO-GO: bases() is not readable");
        (address bl, uint8 bd, bool ba) = abi.decode(b, (address, uint8, bool));
        require(ba && bl == e.localBase, "NO-GO: vault base asset is not configured as ORIGIN_BASE -> LOCAL_BASE");
        require(bd == e.decimals, "NO-GO: vault base decimals differ from TOKEN_DECIMALS");
        require(
            _decimalsOf(R, e.localBase, "LOCAL_BASE") == e.decimals,
            "NO-GO: LOCAL_BASE decimals differ from TOKEN_DECIMALS"
        );
        bytes memory p =
            _call(R, e.vault, abi.encodeWithSignature("pools(address,address)", e.originToken, e.originBase));
        require(p.length >= 96, "NO-GO: pools() is not readable");
        (uint24 pf, int24 pts, bool pa) = abi.decode(p, (uint24, int24, bool));
        require(
            pa && pf == e.localFee && pts == e.localTs,
            "NO-GO: vault's pool for the token differs from LOCAL_POOL_FEE and spacing"
        );
        _checkLimits(e, R);
        (uint160 sqrtP,, uint128 liq) = _pool(R, e.localPm, _key(e.localBase, e.localToken, e.localFee, e.localTs));
        require(sqrtP != 0, "NO-GO: the local pool is not initialized (fee or spacing wrong, or it does not exist)");
        require(liq > 0, "NO-GO: the local pool has no liquidity");
        // `_checkLimits` made every limit of this base equal `defaultLimits()`, which is what this checks the pool against
        _requireContained(e);
    }

    /// @dev The vault's limits for the base in `e` (called once for every declared base) must equal `defaultLimits()` in every field, and
    ///      its public slippage cap must be the one this script requires (500).
    function _checkLimits(Env memory e, string memory R) internal {
        bytes memory l = _call(R, e.vault, abi.encodeWithSignature("limits(address)", e.originBase));
        uint256 cap = _uintAt(R, e.vault, "MAX_SLIPPAGE_BPS()", "vault slippage cap");
        string memory why = _limitsRefusal(l, cap);
        require(bytes(why).length == 0, string.concat("NO-GO: ", why));
    }

    /// @dev Why a vault's `limits(base)` answer and slippage cap are refused, or the empty string. The answer is compared as
    ///      a whole with the encoding of `defaultLimits()`, so no field of `Limits` can be left out, now or later.
    function _limitsRefusal(bytes memory answer, uint256 vaultCap) internal pure returns (string memory) {
        bytes memory want = abi.encode(defaultLimits());
        if (answer.length != want.length) return "limits() is not readable";
        if (keccak256(answer) != keccak256(want)) return "vault limits differ from defaultLimits()";
        if (vaultCap != MAX_EXIT_SLIPPAGE_BPS) return "the vault's slippage cap is not 500";
        return "";
    }

    function _checkOrigin(Env memory e) internal {
        string memory R = "UNICHAIN_SEPOLIA_RPC";
        require(_chainOf(R) == e.originChain, "NO-GO: UNICHAIN_SEPOLIA_RPC is not the origin chain");
        require(_codeLen(R, e.originPm) > 0, "NO-GO: ORIGIN_POOL_MANAGER has no code on the origin chain");
        (uint160 sqrtP,, uint128 liq) = _pool(R, e.originPm, _key(e.originBase, e.originToken, e.originFee, e.originTs));
        require(
            sqrtP != 0,
            "NO-GO: no hookless pool with ORIGIN_POOL_FEE and ORIGIN_POOL_TICK_SPACING exists for these tokens on the origin chain"
        );
        require(liq > 0, "NO-GO: the origin pool has no liquidity");
        require(
            _decimalsOf(R, e.originBase, "ORIGIN_BASE") == e.decimals,
            "NO-GO: ORIGIN_BASE decimals differ from TOKEN_DECIMALS"
        );
        require(
            _decimalsOf(R, e.originToken, "ORIGIN_TOKEN") == e.decimals,
            "NO-GO: ORIGIN_TOKEN decimals differ from TOKEN_DECIMALS"
        );
    }

    // ------------------------------------------------------------------ price gap

    /// @dev Token-per-base price as a WAD, and the tick in the same orientation, from a pool's raw sqrt price and tick.
    function _norm(uint160 sqrtP, int24 tick, bool baseIs0) internal pure returns (uint256 pWad, int24 nTick) {
        require(sqrtP != 0, "NO-GO: a pool is not initialized");
        uint256 priceX96 = FullMath.mulDiv(sqrtP, sqrtP, 1 << 96);
        uint256 w0 = FullMath.mulDiv(priceX96, 1e18, 1 << 96);
        require(w0 > 0, "NO-GO: a pool price rounds to zero");
        if (baseIs0) return (w0, tick);
        return (1e36 / w0, -tick);
    }

    function _prices(Env memory e)
        internal
        returns (uint256 pOrigin, uint256 pLocal, int256 tickGap, uint160 sqrtO, uint160 sqrtL)
    {
        int24 tO;
        int24 tL;
        (sqrtO, tO,) =
            _pool("UNICHAIN_SEPOLIA_RPC", e.originPm, _key(e.originBase, e.originToken, e.originFee, e.originTs));
        (sqrtL, tL,) = _pool("BASE_SEPOLIA_RPC", e.localPm, _key(e.localBase, e.localToken, e.localFee, e.localTs));
        int24 nO;
        int24 nL;
        (pOrigin, nO) = _norm(sqrtO, tO, e.originBase < e.originToken);
        (pLocal, nL) = _norm(sqrtL, tL, e.localBase < e.localToken);
        tickGap = int256(nL) - int256(nO);
    }

    function _gapBps(uint256 pOrigin, uint256 pLocal) internal pure returns (uint256) {
        uint256 d = pLocal > pOrigin ? pLocal - pOrigin : pOrigin - pLocal;
        return d * 10_000 / pOrigin;
    }

    // ------------------------------------------------------------------ full verification and the readiness gate

    /// @dev Reverts naming the first mismatch. Returns whether the watcher is already bound to VAULT (false: ready to bind).
    ///      What is checked, for EVERY declared base (1 to 4) and the ONE token named in the environment:
    ///      WATCHER (Reactive chain): chain id and code; owner is the deployer; leader, origin PoolManager, origin and
    ///      destination chain ids; callback gas equals `CALLBACK_GAS` (default `DEFAULT_CALLBACK_GAS`, and never below
    ///      `MIN_DEPLOY_CALLBACK_GAS`); not paused or
    ///      retired; follows exactly the declared bases and the token; balance at least `MIN_WATCHER_BALANCE`; bound to
    ///      nothing or to VAULT.
    ///      VAULT (destination chain): chain id; code at the proxy, the PoolManager and the vault; callback sender, callback
    ///      proxy, PoolManager, owner and leader; the token's local address and decimals; the vault's own list of bases, read
    ///      from storage, has no active base that is not declared and no declared base is missing or removed; for EACH base:
    ///      local address and decimals, the token's pool fee and spacing, EVERY field of its limits equals
    ///      `defaultLimits()`, the slippage cap reads 500, and the pool is initialized with active liquidity and passes
    ///      `_containmentRefusal` (spacing 1,000, fee 0.119 to 1 percent, the slippage rules, an exposure cap, an exit able
    ///      to fill, depth 40 times the holding cap at the spot and down to about 10 percent below it).
    ///      EVERY POOL: no other pool of an active base is on for any watched token (or, with `VAULT_FROM_BLOCK`, any token
    ///      in the vault's logs). Pools of other tokens cannot be enumerated from state and cannot trade while unwatched.
    ///      ORIGIN: chain id; PoolManager code; for each base the origin pool exists with active liquidity; decimals.
    ///      PRICE: for each base the two pools' prices are within `PRICE_TOLERANCE_BPS`.
    ///      All bases share TOKEN_DECIMALS and `defaultLimits()`, whose amounts suit an 18-decimal base worth about one WETH:
    ///      a base that needs other decimals or other limits is refused, since this script cannot judge it.
    ///      NOT CHECKED: the reference and exit bands; whether the vault is enabled or exit-only; the vault's ETH balance and
    ///      low-ETH threshold; the watcher's reserve thresholds; pending owners; `VERSION`; and the deployed bytecode.
    function _verifyAll(Env memory e) internal returns (bool bound) {
        require(e.watcher != address(0), "NO-GO: WATCHER is not recorded in the environment");
        require(e.vault != address(0), "NO-GO: VAULT is not recorded in the environment");
        _requireSlots(e);
        bound = _checkWatcher(e);
        _checkVault(e);
        for (uint256 i = 0; i < e.bases.length; i++) {
            Env memory c = _withBase(e, i);
            _checkOrigin(c);
            _checkPrice(c, i + 1);
        }
    }

    function _checkPrice(Env memory e, uint256 number) internal {
        (uint256 pO, uint256 pL, int256 tickGap,,) = _prices(e);
        uint256 gap = _gapBps(pO, pL);
        console2.log("prices of base", number);
        console2.log("price gap (bps)", gap);
        console2.log("tick gap (local minus origin)", tickGap);
        console2.log("origin price (token per base, wad)", pO);
        console2.log("local price (token per base, wad)", pL);
        require(
            gap <= e.priceBps,
            string.concat(
                "NO-GO: base ",
                vm.toString(number),
                ": the two pools' prices differ by ",
                vm.toString(gap),
                " bps, above PRICE_TOLERANCE_BPS ",
                vm.toString(e.priceBps),
                "; run align() with ALIGN_BASE=",
                vm.toString(number)
            )
        );
    }

    /// @notice The readiness gate: the checks listed on `_verifyAll`. Read only (no RPC needed to run it; it reads all three
    ///         chains itself). Prints GO, or reverts with the first NO-GO reason so a wrapper sees a failing exit code.
    ///         It needs no key: set `DEPLOYER_ADDRESS`.
    function check() external {
        Env memory e = _env();
        bool bound = _verifyAll(e);
        console2.log(
            bound ? "GO: bound and consistent across all three chains" : "GO: ready to bind (watcher not yet bound)"
        );
    }

    // ------------------------------------------------------------------ steps

    /// @dev Reactive chain. Refuses if WATCHER is already recorded.
    function watcher() external {
        Env memory e = _env();
        _requireChain(e.reactiveChain, "watcher step");
        require(
            e.watcher == address(0),
            string.concat(
                "REFUSED: WATCHER is already recorded (",
                _s(e.watcher),
                "): not deploying a second watcher and stranding another reserve. Clear it from .env only if that watcher is abandoned."
            )
        );
        WatcherConfig memory c;
        c.originChainId = e.originChain;
        c.destChainId = e.destChain;
        c.leader = e.leader;
        c.originPoolManager = e.originPm;
        _requireSlots(e);
        c.tokens = _tokensToWatch(e.bases, e.originToken);
        c.callbackGas = e.callbackGas;
        c.reserve = vm.envOr("WATCHER_RESERVE", uint256(1 ether));
        c.owner = e.deployer;
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        MoochWatcher w = _deployWatcher(c);
        vm.stopBroadcast();
        console2.log("RECORD THIS in .env:  WATCHER =", address(w));
        emit Deployed("watcher", address(w));
    }

    /// @dev Destination chain. Refuses if VAULT is recorded, if WATCHER is not recorded, if the watcher does not exist on the
    ///      Reactive chain or does not match the environment, or if the local pool does not exist.
    function vault() external {
        Env memory e = _env();
        _requireChain(e.destChain, "vault step");
        require(
            e.vault == address(0),
            string.concat("REFUSED: VAULT is already recorded (", _s(e.vault), "): not deploying a second vault")
        );
        require(e.watcher != address(0), "REFUSED: WATCHER is not recorded: deploy and record the watcher first");
        // the watcher must exist and be unbound, and match the environment, before a vault is created for it
        require(_chainOf("LASNA_RPC") == e.reactiveChain, "REFUSED: LASNA_RPC is not the Reactive chain");
        require(
            _codeLen("LASNA_RPC", e.watcher) > 0,
            string.concat("REFUSED: WATCHER ", _s(e.watcher), " has no contract code on the Reactive chain")
        );
        require(
            _addrAt("LASNA_RPC", e.watcher, "OWNER()", "watcher OWNER") == e.deployer
                && _addrAt("LASNA_RPC", e.watcher, "LEADER()", "watcher LEADER") == e.leader
                && _addrAt("LASNA_RPC", e.watcher, "POOL_MANAGER()", "watcher POOL_MANAGER") == e.originPm,
            "REFUSED: WATCHER does not match the environment (owner, leader or origin PoolManager)"
        );
        require(
            _addrAt("LASNA_RPC", e.watcher, "vault()", "watcher vault") == address(0),
            "REFUSED: WATCHER is already bound to a vault"
        );
        _requireSlots(e);
        string memory wrong = _watchedRefusal(_watchedTokensOf(e), e.bases, e.originToken);
        require(bytes(wrong).length == 0, string.concat("REFUSED: ", wrong));
        // every base's pool, before anything is deployed
        for (uint256 i = 0; i < e.bases.length; i++) {
            Env memory b = _withBase(e, i);
            (uint160 sqrtP,,) =
                _pool("BASE_SEPOLIA_RPC", b.localPm, _key(b.localBase, b.localToken, b.localFee, b.localTs));
            require(
                sqrtP != 0,
                string.concat(
                    "REFUSED: base ",
                    vm.toString(i + 1),
                    ": the local pool is not initialized, so the token configuration would fail half way"
                )
            );
            _requireContained(b);
        }
        VaultConfig memory c;
        c.owner = e.deployer;
        c.callbackProxy = e.proxy;
        c.watcher = e.watcher;
        c.poolManager = e.localPm;
        c.leader = e.leader;
        c.localBase = e.localBase;
        c.remoteBase = e.originBase;
        c.baseDecimals = e.decimals;
        c.localToken = e.localToken;
        c.remoteToken = e.originToken;
        c.tokenDecimals = e.decimals;
        c.fee = e.localFee;
        c.tickSpacing = e.localTs;
        c.limits = defaultLimits();
        c.enable = false; // enable by hand after the binding is verified and the vault is funded
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        MoochVault v = _deployVault(c);
        for (uint256 i = 1; i < e.bases.length; i++) {
            _addBase(v, e.bases[i], e.originToken, e.localToken, e.decimals, defaultLimits());
        }
        vm.stopBroadcast();
        console2.log("RECORD THIS in .env:  VAULT =", address(v));
        emit Deployed("vault", address(v));
    }

    /// @dev Reactive chain. Runs the full cross-chain verification first (it reverts, and nothing is sent, unless it passes
    ///      and the watcher is unbound), then sends the irreversible `setVault`, then confirms the result.
    function bind() external {
        Env memory e = _env();
        _requireChain(e.reactiveChain, "bind step");
        bool bound = _verifyAll(e);
        require(!bound, "REFUSED: the watcher is already bound to this VAULT: nothing to do");
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        MoochWatcher(payable(e.watcher)).setVault(e.vault);
        vm.stopBroadcast();
        require(MoochWatcher(payable(e.watcher)).vault() == e.vault, "bind did not take effect");
        console2.log("bound. Run check() again; it must print GO: bound and consistent.");
    }

    // ------------------------------------------------------------------ price alignment helper

    /// @dev Moves the LOCAL pool (default) or the ORIGIN pool (`ALIGN_CHAIN=origin`) to the other pool's price by a price-limited
    ///      swap, minting the input first when the token has an open `mint(address,uint256)` (the testnet mocks). Run on the
    ///      chain of the pool that moves. Afterwards the gap must be within PRICE_TOLERANCE_BPS. A no-op when the pools already
    ///      agree.
    function align() external {
        Env memory all = _env();
        _requireSlots(all);
        uint256 number = vm.envOr("ALIGN_BASE", uint256(1));
        require(number >= 1 && number <= all.bases.length, "REFUSED: ALIGN_BASE is not a declared base");
        Env memory e = _withBase(all, number - 1);
        bool moveOrigin = keccak256(bytes(vm.envOr("ALIGN_CHAIN", string("local")))) == keccak256("origin");
        _requireChain(moveOrigin ? e.originChain : e.destChain, "align step");
        (uint256 pO, uint256 pL,, uint160 sqrtO, uint160 sqrtL) = _prices(e);
        uint256 gap = _gapBps(pO, pL);
        console2.log("gap before (bps)", gap);
        if (gap <= e.priceBps / 3) {
            console2.log("already aligned");
            return;
        }
        address pm = moveOrigin ? e.originPm : e.localPm;
        (address base, address token, uint24 fee, int24 ts) = moveOrigin
            ? (e.originBase, e.originToken, e.originFee, e.originTs)
            : (e.localBase, e.localToken, e.localFee, e.localTs);
        // the target: the OTHER pool's sqrt price, in this pool's orientation
        bool otherBaseIs0 = moveOrigin ? e.localBase < e.localToken : e.originBase < e.originToken;
        uint160 otherSqrt = moveOrigin ? sqrtL : sqrtO;
        uint256 pOther = moveOrigin ? pL : pO;
        bool baseIs0 = base < token;
        uint160 target = baseIs0 == otherBaseIs0 ? otherSqrt : uint160((uint256(1) << 192) / otherSqrt);
        PoolKey memory k = _key(base, token, fee, ts);
        (uint160 cur,,,) = IPoolManager(pm).getSlot0(k.toId());
        bool zeroForOne = target < cur;
        address tokenIn = Currency.unwrap(zeroForOne ? k.currency0 : k.currency1);
        uint256 maxIn = vm.envOr("ALIGN_MAX_IN", uint256(100 ether));
        vm.startBroadcast(vm.envUint("PRIVATE_KEY"));
        PriceAligner a = new PriceAligner(IPoolManager(pm));
        (bool minted,) = tokenIn.call(abi.encodeWithSignature("mint(address,uint256)", e.deployer, maxIn));
        console2.log(
            minted ? "minted the input token (open mint)" : "input token is not mintable: using the deployer balance"
        );
        (bool ok,) = tokenIn.call(abi.encodeWithSignature("approve(address,uint256)", address(a), maxIn));
        require(ok, "approve failed");
        a.align(k, zeroForOne, target, maxIn);
        vm.stopBroadcast();
        // read the moved pool from the ACTIVE chain, which holds the swap in the simulation
        (uint160 sAfter, int24 tAfter,,) = IPoolManager(pm).getSlot0(k.toId());
        (uint256 pAfter,) = _norm(sAfter, tAfter, baseIs0);
        uint256 gapAfter = _gapBps(pOther, pAfter);
        console2.log("gap after (bps)", gapAfter);
        require(gapAfter <= e.priceBps, "alignment did not bring the gap within PRICE_TOLERANCE_BPS");
    }
}
