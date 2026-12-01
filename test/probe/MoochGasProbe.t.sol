// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm, console2} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {SwapParams} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochDeploy} from "../../script/MoochDeploy.s.sol";
import {MoochVault} from "../../src/MoochVault.sol";
import {PROVENANCE_LEGS} from "../../src/interfaces/IMoochVault.sol";
import {MockERC20} from "../utils/MockERC20.sol";
import {TestRouter} from "../utils/TestRouter.sol";
import {V4Fixture} from "../utils/V4Fixture.sol";

contract ProbeRules is MoochDeploy {
    function refusal(PoolShape memory s, uint24 fee, int24 ts, bool tokenIs0, MoochVault.Limits memory l)
        external
        pure
        returns (string memory)
    {
        return _containmentRefusal(s, fee, ts, tokenIs0, l);
    }

    function ahead(int24 tick, int24 spacing, bool tokenIs0) external pure returns (int24, int24) {
        return _boundariesAhead(tick, spacing, tokenIs0);
    }

    function tickSlot(bytes32 id, int24 tick) external pure returns (bytes32) {
        return _tickSlot(id, tick);
    }
}

/// @dev Put where a callback recipient would be: reports the gas it was handed. `GAS` costs 2, so the frame was given the
///      logged figure plus 2.
contract GasSpy {
    fallback() external payable {
        assembly {
            mstore(0, gas())
            log0(0, 32)
        }
    }
}

/// @dev Calls a target with an exact gas allowance. Etched at the proxy's address, so the vault sees its proxy.
contract ProbeForwarder {
    function deliver(address to, bytes calldata data, uint256 gasGiven) external returns (bool ok, uint256 used) {
        uint256 g = gasleft();
        (ok,) = to.call{gas: gasGiven}(data);
        used = g - gasleft();
    }
}

/// @dev Moves a pool to an exact price, paying from ITS OWN balance (a candidate token has no open mint).
contract ProbeMover is IUnlockCallback {
    using StateLibrary for IPoolManager;

    IPoolManager internal immutable PM;

    constructor(IPoolManager pm_) {
        PM = pm_;
    }

    function moveTo(PoolKey calldata key, uint160 target) external {
        (uint160 now_,,,) = PM.getSlot0(key.toId());
        if (now_ != target) PM.unlock(abi.encode(key, now_ > target, target));
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        require(msg.sender == address(PM));
        (PoolKey memory k, bool zeroForOne, uint160 target) = abi.decode(data, (PoolKey, bool, uint160));
        BalanceDelta d = PM.swap(k, SwapParams(zeroForOne, -1e36, target), "");
        _settle(k.currency0, d.amount0());
        _settle(k.currency1, d.amount1());
        return "";
    }

    function _settle(Currency c, int128 delta) private {
        if (delta < 0) {
            PM.sync(c);
            (bool ok, bytes memory r) = Currency.unwrap(c).call(
                abi.encodeWithSignature("transfer(address,uint256)", address(PM), uint256(uint128(-delta)))
            );
            require(ok && (r.length == 0 || abi.decode(r, (bool))), "the price mover could not pay");
            PM.settle();
        } else if (delta > 0) {
            PM.take(c, address(this), uint128(delta));
        }
    }
}

/// @title The gas probe: run it with `tools/gas_probe.py`, never by hand.
/// @notice On a PINNED Base Sepolia fork, with the deployed test tokens, pool, PoolManager and callback proxy, and a vault
///         built from this repository: what each case needs, against what the vault is actually handed when the REAL proxy
///         delivers a transaction of the requested gas limit. Nothing is sent to a live network.
///
///         A case FITS when the delivery through the real proxy trades the whole expected amount. It is also run at falling
///         gas, straight into the vault, to find the smallest allowance that still does so. Skipped unless
///         `GAS_PROBE_RPC` is set.
/// @dev ISOLATION MUST STAY ON: it makes each delivery its own transaction. Without it, storage written by the setup is
///      priced as already written, and every figure comes out far too low.
/// forge-config: default.isolate = true
contract MoochGasProbe is V4Fixture {
    using StateLibrary for IPoolManager;

    // Base Sepolia
    IPoolManager constant PM = IPoolManager(0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408);
    address constant PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    /// @dev The account whose delivery transactions the proxy accepts (the sender of every delivery seen so far). If the
    ///      proxy stops accepting it, every delivery here reverts and the probe fails.
    address constant DELIVERER = 0xF9F61C1D3325e2d4aBb55dd9e0Db84F7A0D914B0;
    address constant SBB = 0x5E0D986Ea61693b394f16D2344F0d23bA25b697d; // the base
    address constant SBA = 0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03; // the demo token
    uint24 constant DEMO_FEE = 3000;
    int24 constant S = 1000;

    bytes32 constant MIRRORED = keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 constant SKIPPED = keccak256("Skipped(bytes32,uint8,address,address,uint8)");

    struct Cb {
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
    }

    struct Result {
        bool traded;
        uint256 amountIn;
        uint256 reason; // max = no skip event (and, if not traded, the call failed as a whole)
    }

    struct Trade {
        address sold; // origin-side addresses, as the watcher names them
        address bought;
        uint256 amountSold;
        uint256 amountBought;
        uint256 want; // what the vault must spend or sell for the case to count as whole
    }

    ProbeRules rules;
    TestRouter router;
    ProbeMover mover;
    address spy;
    MoochVault vault;
    PoolKey k;
    address token; // the token under test
    bool tokenIs0;
    uint160 startSqrt;
    uint64 request;
    string group;

    address owner = makeAddr("probe owner");
    address leader = makeAddr("probe leader");
    address watcher = makeAddr("probe watcher");
    address mm = makeAddr("probe market maker");
    address third = makeAddr("probe third party");
    address rBase = makeAddr("probe origin base");
    address rTok = makeAddr("probe origin token");
    uint256 nonce;
    bytes proxyCode; // the real proxy's code, restored after the forwarder has stood in for it

    // ------------------------------------------------------------------ entry points

    function _fork() internal {
        string memory rpc = vm.envOr("GAS_PROBE_RPC", string(""));
        if (bytes(rpc).length == 0) vm.skip(true);
        vm.createSelectFork(rpc, vm.envUint("GAS_PROBE_BLOCK"));
        require(block.chainid == 84532, "probe: not Base Sepolia");
        request = uint64(vm.envOr("GAS_PROBE_REQUEST", uint256(800_000)));
        rules = new ProbeRules();
        router = new TestRouter(PM);
        mover = new ProbeMover(PM);
        spy = address(new GasSpy());
        proxyCode = PROXY.code;
        require(proxyCode.length > 0, "probe: no callback proxy at its address");
    }

    function test_probe_deployedPair() public {
        _fork();
        group = "deployed";
        _run(SBA, DEMO_FEE, S);
    }

    function test_probe_candidate() public {
        address candidate = vm.envOr("GAS_PROBE_CANDIDATE", address(0));
        if (candidate == address(0)) vm.skip(true);
        _fork();
        require(candidate.code.length > 0, "probe: the candidate has no code at the pinned block");
        require(candidate != SBB, "probe: the candidate is the base");
        group = "candidate";
        _run(
            candidate,
            uint24(vm.envOr("GAS_PROBE_CANDIDATE_FEE", uint256(3000))),
            int24(int256(vm.envOr("GAS_PROBE_CANDIDATE_SPACING", uint256(1000))))
        );
    }

    /// @dev The measuring method against a real delivery: the exact calldata of a live delivery, replayed on the block before
    ///      it, with the spy where the vault was. The expected figure comes from replaying that same transaction on a local
    ///      node and reading the vault call's gas from the trace.
    function test_probe_calibration() public {
        string memory rpc = vm.envOr("GAS_PROBE_RPC", string(""));
        uint256 expected = vm.envOr("GAS_PROBE_CALIBRATE_GIVEN", uint256(0));
        if (bytes(rpc).length == 0 || expected == 0) vm.skip(true);
        vm.createSelectFork(rpc, vm.envUint("GAS_PROBE_CALIBRATE_BLOCK"));
        address recipient = vm.envAddress("GAS_PROBE_CALIBRATE_RECIPIENT");
        bytes memory data = vm.envBytes("GAS_PROBE_CALIBRATE_CALLDATA");
        vm.etch(recipient, address(new GasSpy()).code);
        uint256 given = _spyThroughProxy(recipient, data, uint64(vm.envOr("GAS_PROBE_REQUEST", uint256(800_000))));
        console2.log(string.concat("CALIBRATION|", vm.toString(given), "|", vm.toString(expected)));
        assertEq(given, expected, "the method does not reproduce the live delivery");
    }

    // ------------------------------------------------------------------ the cases

    function _run(address token_, uint24 fee, int24 spacing) internal {
        token = token_;
        tokenIs0 = token_ < SBB;
        _preparePool(fee, spacing);
        uint256 fresh = vm.snapshotState();
        // counted on the stack: `revertToState` rolls back this contract's own storage too
        uint256 failures;

        // 1 and 2: the very first buy of a new vault (every slot empty), and a later one
        _deployVault();
        failures += _case("first_buy", _buy(0.01 ether), false);
        fresh = _again(fresh);
        _deployVault();
        _buySeveral(3);
        failures += _case("steady_buy", _buy(0.01 ether), false);
        fresh = _again(fresh);

        // 3: a quarter of the position, at the pool's own price, nothing added to the pool
        _deployVault();
        _buySeveral(5);
        failures += _case("proportional_exit_25pct", _sell(2500), false);
        fresh = _again(fresh);

        // 4: the whole holding at the exposure cap, no boundary on the walk
        _deployVault();
        _buySeveral(5);
        _spotShortOfBoundary(700);
        failures += _case("full_exit_no_boundary", _sell(10_000), false);
        fresh = _again(fresh);

        // 5: the same, with one tiny third-party position on the sale's path
        _deployVault();
        _buySeveral(5);
        _spotShortOfBoundary(90);
        _thirdPartyOnThePath();
        failures += _case("full_exit_third_party_on_path", _sell(10_000), true);
        fresh = _again(fresh);

        // 6: the worst contained exit: that, plus every exit feature and all four bases holding the token
        _deployVault();
        _buySeveral(5);
        _heaviestBookkeeping(fee, spacing);
        _spotShortOfBoundary(90);
        _thirdPartyOnThePath();
        failures += _case("full_exit_third_party_4_bases_all_features", _sell(10_000), true);

        console2.log(string.concat("PROBEDONE|", group, "|6"));
        assertEq(failures, 0, "a case does not fit the gas the vault receives");
    }

    function _again(uint256 snapshot_) internal returns (uint256) {
        require(vm.revertToState(snapshot_), "probe: could not revert");
        return vm.snapshotState();
    }

    // ------------------------------------------------------------------ setting up

    function _preparePool(uint24 fee, int24 spacing) internal {
        k = _key(SBB, token, fee, spacing);
        _give(SBB, mm, 1e30);
        _give(token, mm, 1e30);
        _give(SBB, address(mover), 1e30);
        _give(token, address(mover), 1e30);
        _approve(SBB, mm, address(router));
        _approve(token, mm, address(router));
        _give(SBB, third, 1e24);
        _give(token, third, 1e24);
        _approve(SBB, third, address(router));
        _approve(token, third, address(router));
        (uint160 sqrtP,,,) = PM.getSlot0(k.toId());
        bool existed = sqrtP != 0;
        if (!existed) PM.initialize(k, SQRT_1_1); // raw 1:1; the price level does not change what a swap costs
        MoochVault.Limits memory l = rules.defaultLimits();
        string memory why = _refusal(fee, spacing, l);
        bool added;
        if (bytes(why).length != 0) {
            // own liquidity: twice the 40 times depth, on a wide range around the spot
            (uint160 s, int24 tick,,) = PM.getSlot0(k.toId());
            uint256 need = uint256(l.maxOpenExposure) * 80;
            uint256 liquidity = tokenIs0 ? FullMath.mulDiv(need, 1 << 96, s) : FullMath.mulDiv(need, s, 1 << 96);
            int24 mid = (tick / spacing) * spacing;
            vm.prank(mm);
            router.modify(k, mid - 30 * spacing, mid + 30 * spacing, int256(liquidity));
            added = true;
            why = _refusal(fee, spacing, l);
        }
        require(bytes(why).length == 0, string.concat("probe: the pool is not one the vault should trade: ", why));
        (startSqrt,,,) = PM.getSlot0(k.toId());
        console2.log(
            string.concat(
                "PROBEPOOL|", group, "|", vm.toString(token), "|", existed ? "existing" : "created on the fork", "|",
                added ? "own liquidity added on the fork" : "its own liquidity is deep enough"
            )
        );
    }

    function _refusal(uint24 fee, int24 spacing, MoochVault.Limits memory l) internal view returns (string memory) {
        MoochDeploy.PoolShape memory s;
        PoolId id = k.toId();
        (s.sqrtP, s.tick,,) = PM.getSlot0(id);
        s.liquidity = PM.getLiquidity(id);
        if (spacing == S) {
            (int24 near, int24 far) = rules.ahead(s.tick, spacing, tokenIs0);
            s.netNear = int128(int256(uint256(PM.extsload(rules.tickSlot(PoolId.unwrap(id), near))) >> 128));
            s.netFar = int128(int256(uint256(PM.extsload(rules.tickSlot(PoolId.unwrap(id), far))) >> 128));
        }
        return rules.refusal(s, fee, spacing, tokenIs0, l);
    }

    function _give(address t, address who, uint256 amount) internal {
        deal(t, who, amount);
        require(_balance(t, who) == amount, "probe: this token's balances cannot be set on a fork");
    }

    function _balance(address t, address who) internal view returns (uint256) {
        (bool ok, bytes memory r) = t.staticcall(abi.encodeWithSignature("balanceOf(address)", who));
        require(ok && r.length >= 32, "probe: balanceOf failed");
        return abi.decode(r, (uint256));
    }

    function _approve(address t, address who, address spender) internal {
        vm.prank(who);
        (bool ok,) = t.call(abi.encodeWithSignature("approve(address,uint256)", spender, type(uint256).max));
        require(ok, "probe: approve failed");
    }

    function _decimals(address t) internal view returns (uint8) {
        (bool ok, bytes memory r) = t.staticcall(abi.encodeWithSignature("decimals()"));
        require(ok && r.length >= 32, "probe: decimals() failed");
        return uint8(abi.decode(r, (uint256)));
    }

    function _deployVault() internal {
        mover.moveTo(k, startSqrt);
        vault = new MoochVault(IPayable(payable(PROXY)), watcher, PM, owner, leader, SBB, rBase, 18, rules.defaultLimits());
        uint8 d = _decimals(token);
        vm.startPrank(owner);
        vault.configureToken(rTok, token, d, rBase, k.fee, k.tickSpacing);
        vault.setEnabled(true);
        vm.stopPrank();
        _give(SBB, address(vault), 10 ether);
        vm.deal(address(vault), 1 ether); // callback fees
    }

    /// @dev What the pool's mid price gives for `amount` of `tokenIn`.
    function _spot(address tokenIn, uint256 amount) internal view returns (uint256) {
        (uint160 s,,,) = PM.getSlot0(k.toId());
        if (tokenIn == Currency.unwrap(k.currency0)) return FullMath.mulDiv(FullMath.mulDiv(amount, s, 1 << 96), s, 1 << 96);
        return FullMath.mulDiv(FullMath.mulDiv(amount, 1 << 96, s), 1 << 96, s);
    }

    function _buy(uint256 amount) internal view returns (Trade memory) {
        return Trade(rBase, rTok, amount, (_spot(SBB, amount) * 995) / 1000, amount);
    }

    /// @dev The leader sells `shareBps` of its tracked position; the vault must sell the same share of its inventory.
    function _sell(uint256 shareBps) internal view returns (Trade memory) {
        uint256 amount = (vault.leaderPosition(rTok) * shareBps) / 10_000;
        uint256 fraction = FullMath.mulDiv(amount, 1e18, vault.leaderPosition(rTok));
        uint256 want = FullMath.mulDiv(vault.inventory(SBB, token), fraction, 1e18);
        return Trade(rTok, rBase, amount, (_spot(token, amount) * 995) / 1000, want);
    }

    /// @dev Buys of the per-trade cap, the price put back after each, so that the holding builds at one price.
    function _buySeveral(uint256 n) internal {
        for (uint256 i = 0; i < n; i++) {
            uint256 before_ = vault.totalCostBasis(SBB);
            vm.etch(PROXY, address(new ProbeForwarder()).code);
            (, Result memory r) = _intoVault(_payload(_buy(0.01 ether)), 3_000_000);
            require(r.traded && vault.totalCostBasis(SBB) > before_, "probe: a building buy did not trade");
            mover.moveTo(k, startSqrt);
        }
        _restoreProxy();
    }

    function _restoreProxy() internal {
        vm.etch(PROXY, proxyCode);
    }

    /// @dev Put the price `ticks` short of the next spacing boundary ahead of a sale of the token. Selling currency1 raises
    ///      the tick; selling currency0 lowers it.
    function _spotShortOfBoundary(int24 ticks) internal {
        int24 boundary = _boundaryAheadOfStart();
        mover.moveTo(k, TickMath.getSqrtPriceAtTick(tokenIs0 ? boundary + ticks : boundary - ticks));
    }

    function _boundaryAheadOfStart() internal view returns (int24) {
        int24 tick = TickMath.getTickAtSqrtPrice(startSqrt);
        (int24 near,) = rules.ahead(tick, k.tickSpacing, tokenIs0);
        return near;
    }

    /// @dev One tiny position of a stranger starting at that boundary and lying beyond it, so the sale crosses into it.
    function _thirdPartyOnThePath() internal {
        int24 b = _boundaryAheadOfStart();
        vm.prank(third);
        router.modify(k, tokenIs0 ? b - k.tickSpacing : b, tokenIs0 ? b : b + k.tickSpacing, int256(1000));
    }

    /// @dev The most bases the vault allows (4), every one holding the token, the exit leader floor on and the low-ETH
    ///      signal firing in the measured delivery.
    function _heaviestBookkeeping(uint24 fee, int24 spacing) internal {
        uint8 d = _decimals(token);
        for (uint256 i = 2; i <= 4; i++) {
            MockERC20 local = new MockERC20("B", "B", 18);
            address remote = address(uint160(0xBA5E000 + i));
            _fund(local, mm, address(router), 1e33);
            local.mint(address(mover), 1e33);
            PoolKey memory key = _key(address(local), token, fee, spacing);
            PM.initialize(key, SQRT_1_1);
            int24 span = 30 * spacing;
            vm.prank(mm);
            router.modify(key, -span, span, int256(2 ether));
            MoochVault.Limits memory l = rules.defaultLimits();
            vm.startPrank(owner);
            vault.configureBase(remote, address(local), 18, l);
            vault.configureToken(rTok, token, d, remote, fee, spacing);
            vm.stopPrank();
            local.mint(address(vault), 1 ether);
            vm.etch(PROXY, address(new ProbeForwarder()).code);
            (, Result memory r) = _intoVault(
                abi.encodeCall(
                    vault.mirror,
                    (watcher, keccak256(abi.encode("hold", i)), leader, remote, rTok, 0.01 ether, 0.0099 ether, PROVENANCE_LEGS)
                ),
                3_000_000
            );
            require(r.traded && vault.inventory(address(local), token) > 0, "probe: another base does not hold the token");
        }
        _restoreProxy();
        MoochVault.Limits memory floorOn = rules.defaultLimits();
        floorOn.exitLeaderFloorBps = 1_000;
        vm.startPrank(owner);
        vault.setLimits(rBase, floorOn);
        // EthLow fires at the start of the measured delivery: the threshold is set just above the balance while the signal
        // is clear
        vault.setEthLowThreshold(uint128(address(vault).balance));
        vm.stopPrank();
        vm.prank(PROXY);
        vault.pay(1);
    }

    // ------------------------------------------------------------------ delivering

    function _payload(Trade memory t) internal returns (bytes memory) {
        bytes32 h = keccak256(abi.encode("probe", ++nonce));
        return abi.encodeCall(
            vault.mirror, (watcher, h, leader, t.sold, t.bought, t.amountSold, t.amountBought, PROVENANCE_LEGS)
        );
    }

    function _proxyCalldata(address recipient, bytes memory payload) internal view returns (bytes memory) {
        return abi.encodeWithSignature(
            "deliverCallback(uint8,bytes)", uint8(0), abi.encode(Cb(block.chainid, recipient, request, payload))
        );
    }

    function _intrinsic(bytes memory data) internal pure returns (uint256 g) {
        g = 21_000;
        for (uint256 i = 0; i < data.length; i++) {
            g += data[i] == 0 ? 4 : 16;
        }
    }

    function _cool() internal {
        vm.cool(address(vault));
        vm.cool(address(PM));
        vm.cool(PROXY);
        vm.cool(SBB);
        vm.cool(token);
    }

    /// @dev One delivery transaction of `limit` gas to the real proxy: its call gets the limit less the transaction's own
    ///      base cost, as on the chain.
    function _throughProxy(bytes memory data, uint64 limit) internal returns (bool ok) {
        uint256 forProxy = limit - _intrinsic(data);
        vm.prank(DELIVERER);
        (ok,) = PROXY.call{gas: forProxy}(data);
    }

    /// @dev The gas the real proxy hands a recipient for this calldata.
    function _spyThroughProxy(address recipient, bytes memory data, uint64 limit) internal returns (uint256 given) {
        vm.cool(PROXY);
        vm.cool(recipient);
        vm.recordLogs();
        require(_throughProxy(data, limit), "probe: the proxy refused the delivery");
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == recipient && logs[i].topics.length == 0) return abi.decode(logs[i].data, (uint256)) + 2;
        }
        revert("probe: the proxy did not call the recipient");
    }

    function _read(Vm.Log[] memory logs) internal view returns (Result memory o) {
        o.reason = type(uint256).max;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(vault)) continue;
            if (logs[i].topics[0] == MIRRORED) {
                o.traded = true;
                (,, o.amountIn,,,) = abi.decode(logs[i].data, (bool, address, uint256, uint256, bool, uint8));
            } else if (logs[i].topics[0] == SKIPPED) {
                o.reason = uint256(logs[i].topics[2]);
            }
        }
    }

    /// @dev Straight into the vault with exactly `gasGiven`; the forwarder must be at the proxy's address.
    function _intoVault(bytes memory payload, uint256 gasGiven) internal returns (uint256 used, Result memory o) {
        _cool();
        vm.recordLogs();
        bool ok;
        (ok, used) = ProbeForwarder(PROXY).deliver(address(vault), payload, gasGiven);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        o.reason = type(uint256).max;
        if (ok) o = _read(logs);
    }

    function _whole(Result memory o, uint256 want) internal pure returns (bool) {
        return o.traded && o.amountIn == want;
    }

    function _tryAt(bytes memory payload, uint256 gasGiven, uint256 want) internal returns (bool, uint256) {
        uint256 snap = vm.snapshotState();
        (uint256 used, Result memory o) = _intoVault(payload, gasGiven);
        vm.revertToState(snap);
        return (_whole(o, want), used);
    }

    function _tick() internal view returns (int24 t) {
        (, t,,) = PM.getSlot0(k.toId());
    }

    /// @return failed 1 when the case does not fit, 0 when it does.
    function _case(string memory name, Trade memory t, bool mustCross) internal returns (uint256 failed) {
        bytes memory payload = _payload(t);

        // what the real proxy hands a recipient for exactly this calldata
        uint256 snap = vm.snapshotState();
        uint256 given = _spyThroughProxy(spy, _proxyCalldata(spy, payload), request);
        vm.revertToState(snap);

        // the real delivery: the real proxy, the requested limit, the vault as it is
        snap = vm.snapshotState();
        _cool();
        vm.recordLogs();
        bool delivered = _throughProxy(_proxyCalldata(address(vault), payload), request);
        Result memory real = _read(vm.getRecordedLogs());
        vm.revertToState(snap);
        bool fits = delivered && _whole(real, t.want);

        // the smallest allowance that still does the whole thing
        vm.etch(PROXY, address(new ProbeForwarder()).code);
        (uint256 needed, uint256 usedWithPlenty) = _smallestAllowance(payload, t.want, given);
        if (needed == 0 || needed > given) fits = false;

        // whether the sale crossed into the next spacing, where the third party's position starts (a run with plenty)
        snap = vm.snapshotState();
        int24 before_ = _tick();
        _intoVault(payload, 3_000_000);
        bool crossed = _spacingIndex(before_) != _spacingIndex(_tick());
        vm.revertToState(snap);
        _restoreProxy();
        if (mustCross) require(crossed, "probe: the sale did not reach the third party's position");

        console2.log(
            string.concat(
                "PROBE|", group, "|", name, "|", fits ? "1" : "0", "|", vm.toString(given), "|",
                vm.toString(needed), "|", vm.toString(usedWithPlenty), "|",
                string.concat(crossed ? "1" : "0", "|", _why(delivered, real, t.want))
            )
        );
        return fits ? 0 : 1;
    }

    /// @dev The smallest gas straight into the vault with which the whole amount trades (0: not even with 3,000,000), found
    ///      by halving to 500 gas and then swept in steps of 2,000 up to what is handed over, so that a failure above the
    ///      first success is not missed.
    function _smallestAllowance(bytes memory payload, uint256 want, uint256 given)
        internal
        returns (uint256 needed, uint256 usedWithPlenty)
    {
        (bool plenty, uint256 u) = _tryAt(payload, 3_000_000, want);
        if (!plenty) return (0, u);
        uint256 lo = 50_000; // does not work
        uint256 hi = 3_000_000; // works
        while (hi - lo > 500) {
            uint256 mid = (lo + hi) / 2;
            (bool good,) = _tryAt(payload, mid, want);
            if (good) hi = mid;
            else lo = mid;
        }
        needed = hi;
        for (uint256 g = hi; g <= given; g += 2_000) {
            (bool good,) = _tryAt(payload, g, want);
            if (!good) needed = g + 2_000;
        }
        return (needed, u);
    }

    function _spacingIndex(int24 t) internal view returns (int24 q) {
        q = t / k.tickSpacing;
        if (t < 0 && t % k.tickSpacing != 0) q--;
    }

    function _why(bool delivered, Result memory o, uint256 want) internal pure returns (string memory) {
        if (!delivered) return "the delivery transaction failed";
        if (_whole(o, want)) return "whole";
        if (o.traded) return string.concat("filled in part: ", vm.toString(o.amountIn), " of ", vm.toString(want));
        if (o.reason == type(uint256).max) return "no vault event: the callback failed as a whole";
        return string.concat("skipped, reason ", vm.toString(o.reason));
    }
}
