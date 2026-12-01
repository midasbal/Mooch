// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";
import {ISystemContract} from "reactive-lib-omni/interfaces/ISystemContract.sol";

import {MoochVault} from "../../src/MoochVault.sol";
import {MoochWatcher} from "../../src/MoochWatcher.sol";
import {IMoochVault, PROVENANCE_LEGS} from "../../src/interfaces/IMoochVault.sol";
import {MoochDeploy} from "../../script/MoochDeploy.s.sol";
import {TestRouter} from "../utils/TestRouter.sol";

interface IWETH {
    function deposit() external payable;
    function approve(address, uint256) external returns (bool);
    function transfer(address, uint256) external returns (bool);
    function balanceOf(address) external view returns (uint256);
}

interface IERC20Like {
    function balanceOf(address) external view returns (uint256);
    function approve(address, uint256) external returns (bool);
    function decimals() external view returns (uint8);
}

/// @dev Fork-based validation against the REAL deployed contracts, with the REAL vault (deployed by the deploy script). The
///      vault trades only pools with tick spacing at least 1,000, and none exists yet for these pairs on Base Sepolia, so
///      each test creates one on the fork, for the same two real tokens, at the live pool's current price. Skipped unless both RPC endpoints are configured
///      (`BASE_SEPOLIA_RPC`, `LASNA_RPC`). Nothing here sends a transaction to a live network: a fork is a local copy.
///      Addresses come from the official deployment sources: Uniswap v4 deployments page (Base Sepolia), Reactive's
///      Origins and Destinations page (callback proxy) and the Reactive system contract address.
contract MoochForkTest is Test, MoochDeploy {
    using PoolIdLibrary for PoolKey;
    using StateLibrary for IPoolManager;

    // Base Sepolia (84532)
    address constant BASE_PM = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    address constant BASE_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant BASE_WETH = 0x4200000000000000000000000000000000000006;
    // Hookless WETH pools that exist on Base Sepolia with active liquidity (found by scanning Initialize logs). Their tick
    // spacings are below the vault's minimum: they give each test's own pool its price.
    // TEST_V1: a plain ERC20; its live pool charges 1.2% and has about 4e21 of liquidity.
    address constant TEST_V1 = 0xBB7FE630aCF5f482A76b145A6969465376373d78;
    // MEME: a compliance and vote-checkpoint token whose transfer alone costs about 600k gas. Used to show the gas effect.
    address constant MEME = 0xa6EDf18899449715A93503c5F4D251Ce0D837869;
    // Reactive
    address constant SYSTEM_ADDR = 0x8888888888888888888888888888888888888888;
    uint256 constant IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;
    uint256 constant LASNA_ID = 5318007;
    uint256 constant BASE_ID = 84532;

    uint256 baseFork;
    uint256 lasnaFork;
    address tok = TEST_V1; // the token traded in the current test
    uint24 poolFee = 10_000; // 1 percent: the most the deploy script accepts
    uint24 liveFee = 12_000; // the live pool's fee and tick spacing: only its price is used
    int24 liveTs = 200;
    int24 constant POOL_TS = 1_000; // the pool each test creates and trades
    address liquidityProvider = makeAddr("liquidityProvider");
    address leader = makeAddr("leader");
    address deployer = makeAddr("deployer");

    function setUp() public {
        string memory b = vm.envOr("BASE_SEPOLIA_RPC", string(""));
        string memory l = vm.envOr("LASNA_RPC", string(""));
        if (bytes(b).length == 0 || bytes(l).length == 0) vm.skip(true);
        baseFork = vm.createFork(b);
        lasnaFork = vm.createFork(l);
    }

    function _keyOf(uint24 fee, int24 tickSpacing) internal view returns (PoolKey memory) {
        (address a, address c) = BASE_WETH < tok ? (BASE_WETH, tok) : (tok, BASE_WETH);
        return PoolKey(Currency.wrap(a), Currency.wrap(c), fee, tickSpacing, IHooks(address(0)));
    }

    function _liveKey() internal view returns (PoolKey memory) {
        return _keyOf(liveFee, liveTs);
    }

    /// @dev The pool under test.
    function _key() internal view returns (PoolKey memory) {
        return _keyOf(poolFee, POOL_TS);
    }

    /// @dev On the Base fork: create the spacing-1,000 pool at the live pool's price and seed it with a base-side virtual
    ///      reserve of 20 WETH, about the live TEST_V1 pool's depth, over about 10,000 ticks each side. WETH is wrapped from
    ///      fork ether. TEST_V1 is a plain ERC20 and its balance is set directly. MEME keeps vote checkpoints, so a balance
    ///      set that way does not transfer: it is bought from the live pool, through the token's own transfers.
    function _createPool() internal {
        assertEq(block.chainid, BASE_ID);
        IPoolManager pm = IPoolManager(BASE_PM);
        (uint160 sqrtP, int24 tick,,) = pm.getSlot0(_liveKey().toId());
        assertTrue(sqrtP != 0, "the live pool this one takes its price from");
        PoolKey memory k = _key();
        (uint160 already,,,) = pm.getSlot0(k.toId());
        assertEq(already, 0, "no such pool on the live chain yet");
        pm.initialize(k, sqrtP);

        TestRouter lpRouter = new TestRouter(pm);
        vm.deal(liquidityProvider, 100 ether);
        vm.startPrank(liquidityProvider);
        IWETH(BASE_WETH).deposit{value: 60 ether}();
        IWETH(BASE_WETH).approve(address(lpRouter), type(uint256).max);
        IERC20Like(tok).approve(address(lpRouter), type(uint256).max);
        vm.stopPrank();
        if (tok == MEME) {
            TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
            h[0] = TestRouter.Hop(_liveKey(), true, 20 ether); // WETH is currency0
            vm.prank(liquidityProvider);
            lpRouter.swapPath(h);
        } else {
            deal(tok, liquidityProvider, 2_000_000 ether);
        }
        assertTrue(BASE_WETH < tok);
        int24 mid = (tick / POOL_TS) * POOL_TS;
        uint256 liquidity = FullMath.mulDiv(20 ether, sqrtP, 1 << 96); // base is currency0: reserve = L / sqrtP
        vm.prank(liquidityProvider);
        lpRouter.modify(k, mid - 10_000, mid + 11_000, int256(liquidity));
    }

    /// @dev The pool under test as the deploy script's second check sees it.
    function _scriptRefusal() internal view returns (string memory) {
        IPoolManager pm = IPoolManager(BASE_PM);
        PoolKey memory k = _key();
        PoolShape memory shape;
        (shape.sqrtP, shape.tick,,) = pm.getSlot0(k.toId());
        shape.liquidity = pm.getLiquidity(k.toId());
        bool tokenIs0 = tok < BASE_WETH;
        (int24 near, int24 far) = _boundariesAhead(shape.tick, POOL_TS, tokenIs0);
        bytes32 id = PoolId.unwrap(k.toId());
        shape.netNear = int128(int256(uint256(pm.extsload(_tickSlot(id, near))) >> 128));
        shape.netFar = int128(int256(uint256(pm.extsload(_tickSlot(id, far))) >> 128));
        return _containmentRefusal(shape, poolFee, POOL_TS, tokenIs0, defaultLimits());
    }

    // ------------------------------------------------------------------ feasibility facts

    function test_F0_realDeploymentsExistAndThePoolIsUsable() public {
        vm.selectFork(baseFork);
        assertEq(block.chainid, BASE_ID);
        assertGt(BASE_PM.code.length, 0, "PoolManager has code");
        assertGt(BASE_PROXY.code.length, 0, "callback proxy has code");
        IPoolManager pm = IPoolManager(BASE_PM);
        _createPool();
        PoolKey memory k = _key();
        (uint160 sqrtP, int24 tick,,) = pm.getSlot0(k.toId());
        uint128 liq = pm.getLiquidity(k.toId());
        console2.log("pool sqrtPriceX96 nonzero", sqrtP != 0);
        console2.log("pool tick", tick);
        console2.log("pool liquidity", liq);
        assertTrue(sqrtP != 0, "pool initialized");
        assertGt(liq, 0, "active liquidity");
        assertEq(IERC20Like(tok).decimals(), 18);
        assertEq(_scriptRefusal(), "", "the deploy script accepts the pool");
        vm.selectFork(lasnaFork);
        assertEq(block.chainid, LASNA_ID);
        assertGt(SYSTEM_ADDR.code.length, 0, "Reactive system contract has code on Lasna");
    }

    // ------------------------------------------------------------------ Lasna: the watcher against the real system contract

    function _watcherConfig(uint256 originChain, address originPm, address leader_, address baseT, address tokenT)
        internal
        view
        returns (WatcherConfig memory c)
    {
        c.originChainId = originChain;
        c.destChainId = BASE_ID;
        c.leader = leader_;
        c.originPoolManager = originPm;
        c.tokens = new address[](2);
        c.tokens[0] = baseT;
        c.tokens[1] = tokenT;
        c.callbackGas = DEFAULT_CALLBACK_GAS;
        c.reserve = 1 ether;
        c.owner = address(this);
    }

    function test_F1_watcherConstructorSubscribesAgainstTheRealSystemContract() public {
        vm.selectFork(lasnaFork);
        vm.deal(address(this), 10 ether);
        // an origin of Unichain Sepolia (1301) with placeholder token addresses: only the subscription values matter here
        WatcherConfig memory c = _watcherConfig(
            1301,
            0x00B036B58a818B1BC34d502D3fE730Db729e62AC,
            leader,
            0x4200000000000000000000000000000000000006,
            0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2
        );
        vm.recordLogs();
        MoochWatcher w = _deployWatcher(c);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        // The real system contract emits `Subscribe(subscriber indexed, chainId indexed, contract indexed, t0, t1, t2, t3)`
        // for each subscription. Decode all of them and check the exact parameters our constructor requested.
        bytes32 subscribed = keccak256("Subscribe(address,uint256,address,uint256,uint256,uint256,uint256)");
        uint256 n;
        uint256 pm = uint256(uint160(0x00B036B58a818B1BC34d502D3fE730Db729e62AC));
        uint256 me = uint256(uint160(leader));
        uint256 transferT = uint256(keccak256("Transfer(address,address,uint256)"));
        uint256 outSeen;
        uint256 inSeen;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != SYSTEM_ADDR || logs[i].topics[0] != subscribed) continue;
            n++;
            assertEq(address(uint160(uint256(logs[i].topics[1]))), address(w), "subscriber is the watcher");
            assertEq(uint256(logs[i].topics[2]), 1301, "origin chain");
            (uint256 t0, uint256 t1, uint256 t2, uint256 t3) =
                abi.decode(logs[i].data, (uint256, uint256, uint256, uint256));
            assertEq(t3, IGNORE, "topic3 open");
            if (t0 == transferT) {
                if (t1 == me && t2 == pm) outSeen++; // OUT: leader to the PoolManager
                else if (t1 == pm && t2 == me) inSeen++; // IN: the PoolManager to the leader
                else revert("unexpected Transfer subscription");
            } else {
                revert("unexpected subscription: legs-only watches Transfer legs and nothing else");
            }
        }
        assertEq(n, 4, "2 tokens x 2 legs, all accepted by the real system contract, and no pool subscription");
        assertEq(outSeen, 2);
        assertEq(inSeen, 2);
        assertEq(address(w).balance, 1 ether, "reserve held by the watcher");
        assertEq(w.watchedTokens().length, 2);
    }

    // ------------------------------------------------------------------ the whole pipeline on real contracts, except the relayer

    struct Leg {
        Vm.Log l;
        uint256 idx;
    }

    /// @dev A real swap by the leader through the REAL Base Sepolia PoolManager and the real WETH and tok tokens, using
    ///      our own minimal router (the repo's test router) so that settle and take move tokens directly against the real
    ///      PoolManager, exactly as the Universal Router path does. Returns the real logs.
    function _leaderSwapOnBase(TestRouter router_, bool buyMeme, uint256 amountIn) internal returns (Vm.Log[] memory) {
        PoolKey memory k = _key();
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        // currency0 is WETH (its address is lower than tok), so buying tok is zeroForOne
        h[0] = TestRouter.Hop(
            k, buyMeme ? Currency.unwrap(k.currency0) == BASE_WETH : Currency.unwrap(k.currency0) == tok, amountIn
        );
        vm.recordLogs();
        vm.prank(leader);
        router_.swapPath(h);
        return vm.getRecordedLogs();
    }

    /// @dev Turn the real logs of one leader swap into the LogRecords the watcher would be handed, keeping only those the
    ///      pinned subscriptions would deliver (the leader's legs against the PoolManager; there is no pool subscription).
    function _toRecords(Vm.Log[] memory logs, uint256 txHash, uint256 chainId, address pmAddr)
        internal
        view
        returns (IReactive.LogRecord[] memory out)
    {
        uint256 n;
        IReactive.LogRecord[] memory tmp = new IReactive.LogRecord[](logs.length);
        bytes32 trSig = keccak256("Transfer(address,address,uint256)");
        for (uint256 i = 0; i < logs.length; i++) {
            Vm.Log memory l = logs[i];
            bool isLeg = l.topics.length == 3 && l.topics[0] == trSig
                && ((address(uint160(uint256(l.topics[1]))) == leader
                        && address(uint160(uint256(l.topics[2]))) == pmAddr)
                    || (address(uint160(uint256(l.topics[1]))) == pmAddr
                        && address(uint160(uint256(l.topics[2]))) == leader));
            if (!isLeg) continue;
            IReactive.LogRecord memory r;
            r.chainId = chainId;
            r.contractAddress = l.emitter;
            r.topic0 = uint256(l.topics[0]);
            r.topic1 = l.topics.length > 1 ? uint256(l.topics[1]) : 0;
            r.topic2 = l.topics.length > 2 ? uint256(l.topics[2]) : 0;
            r.topic3 = l.topics.length > 3 ? uint256(l.topics[3]) : 0;
            r.data = l.data;
            r.blockNumber = block.number;
            r.opCode = l.topics.length;
            r.blockHash = uint256(keccak256("real block"));
            r.txHash = txHash;
            r.logIndex = i;
            tmp[n++] = r;
        }
        out = new IReactive.LogRecord[](n);
        for (uint256 i = 0; i < n; i++) {
            out[i] = tmp[i];
        }
    }

    function _vaultConfig(address watcher_) internal view returns (VaultConfig memory c) {
        c.owner = address(this);
        c.callbackProxy = BASE_PROXY;
        c.watcher = watcher_;
        c.poolManager = BASE_PM;
        c.leader = leader;
        c.localBase = BASE_WETH;
        c.remoteBase = BASE_WETH; // origin = Base in this synthetic run, so the "origin" addresses equal the local ones
        c.baseDecimals = 18;
        c.localToken = tok;
        c.remoteToken = tok;
        c.tokenDecimals = 18;
        c.fee = poolFee;
        c.tickSpacing = POOL_TS;
        c.limits = defaultLimits();
        c.enable = true;
    }

    MoochWatcher watcher;
    MoochVault vault;
    TestRouter router;
    uint256 txCounter;

    /// @dev The deploy wiring exactly as the live script will run it: watcher on Reactive, vault on the destination, bind,
    ///      verify both sides. Funds the vault and the leader with real WETH and approves the test router.
    function _deployAll() internal {
        vm.selectFork(lasnaFork);
        vm.deal(address(this), 10 ether);
        watcher = _deployWatcher(_watcherConfig(BASE_ID, BASE_PM, leader, BASE_WETH, tok));
        vm.selectFork(baseFork);
        _createPool();
        vault = _deployVault(_vaultConfig(address(watcher)));
        vm.selectFork(lasnaFork);
        assertEq(address(vault).code.length, 0, "the vault does not exist on the Reactive network");
        watcher.setVault(address(vault));
        _verifyWatcherSide(watcher, address(vault), leader);
        vm.selectFork(baseFork);
        _verifyVaultSide(vault, address(watcher), leader);

        vm.deal(address(this), 10 ether);
        IWETH(BASE_WETH).deposit{value: 1 ether}();
        IWETH(BASE_WETH).transfer(address(vault), 0.5 ether);
        vm.deal(leader, 10 ether);
        vm.prank(leader);
        IWETH(BASE_WETH).deposit{value: 1 ether}();
        router = new TestRouter(IPoolManager(BASE_PM));
        vm.prank(leader);
        IWETH(BASE_WETH).approve(address(router), type(uint256).max);
        vm.prank(leader);
        IERC20Like(tok).approve(address(router), type(uint256).max);
    }

    struct Relayed {
        ISystemContract.CallbackConfiguration_V_1_0 cb;
        uint256 detected;
        uint256 requests;
        uint256 reactGas;
        uint256 txHash;
    }

    /// @dev Hand the real logs to the watcher as the real system contract would, and return the callback the real system
    ///      contract recorded. Leaves the Base fork selected.
    function _relayToWatcher(Vm.Log[] memory logs) internal returns (Relayed memory r) {
        r.txHash = uint256(keccak256(abi.encode("leader tx", ++txCounter)));
        IReactive.LogRecord[] memory recs = _toRecords(logs, r.txHash, BASE_ID, BASE_PM);
        vm.selectFork(lasnaFork);
        vm.recordLogs();
        for (uint256 i = 0; i < recs.length; i++) {
            vm.prank(SYSTEM_ADDR);
            uint256 g = gasleft();
            watcher.react(recs[i]);
            g = g - gasleft();
            if (g > r.reactGas) r.reactGas = g;
        }
        Vm.Log[] memory sysLogs = vm.getRecordedLogs();
        for (uint256 i = 0; i < sysLogs.length; i++) {
            if (sysLogs[i].emitter == address(watcher)) r.detected++;
            if (sysLogs[i].emitter == SYSTEM_ADDR) {
                r.requests++;
                (uint8 version, bytes memory cfg) = abi.decode(sysLogs[i].data, (uint8, bytes));
                assertEq(version, 0, "callback version V_1_0");
                r.cb = abi.decode(cfg, (ISystemContract.CallbackConfiguration_V_1_0));
            }
        }
        vm.selectFork(baseFork);
    }

    /// @dev What the callback proxy does on the destination, minus the cross-chain relay: the proxy address calls the vault
    ///      with the watcher's address in the first argument slot (the real system overwrites the placeholder with it).
    function _deliverToVault(bytes memory payload, uint256 gasLimit) internal returns (bool ok, uint256 gasUsed) {
        vm.selectFork(baseFork);
        bytes memory delivered = payload;
        bytes32 w32 = bytes32(uint256(uint160(address(watcher))));
        assembly {
            mstore(add(delivered, 36), w32)
        }
        vm.prank(BASE_PROXY);
        uint256 g = gasleft();
        (ok,) = address(vault).call{gas: gasLimit}(delivered);
        gasUsed = g - gasleft();
    }

    /// @dev A partial exit on the REAL PoolManager, with 520,000, the least the vault receives. The pool charges 1 percent and
    ///      is deep, so the exit tolerance is set a hair above the fee to make only part of the holding fit. This is also the
    ///      vault's first sale, with the first backlog write and the residual report.
    function test_F8_aPartialExitOnTheRealPoolManagerFitsTheCallbackBudget() public {
        _deployAll();
        vm.selectFork(baseFork);
        MoochVault.Limits memory l = defaultLimits();
        l.perTradeCap = 1 ether;
        l.maxOpenExposure = 0;
        l.rollingWindow = 0;
        l.rollingWindowBuyCap = 0;
        l.maxDrawdown = 0;
        vault.setLimits(BASE_WETH, l);
        Relayed memory buy = _relayToWatcher(_leaderSwapOnBase(router, true, 0.05 ether));
        uint256 leaderTok = IERC20Like(tok).balanceOf(leader);
        (bool ok,) = _deliverToVault(buy.cb.payload, buy.cb.gasLimit);
        assertTrue(ok);
        uint256 inv = vault.inventory(BASE_WETH, tok);
        assertGt(inv, 0);

        Relayed memory sell = _relayToWatcher(_leaderSwapOnBase(router, false, leaderTok));
        vm.selectFork(baseFork);
        l.maxSlippageBps = 102;
        l.exitSlippageBps = 102;
        vault.setLimits(BASE_WETH, l);
        vm.cool(address(vault));
        vm.cool(BASE_PM);
        vm.cool(BASE_WETH);
        vm.cool(tok);
        vm.recordLogs();
        (bool ok2, uint256 g) = _deliverToVault(sell.cb.payload, 520_000);
        assertTrue(ok2);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool residual;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter == address(vault) && logs[i].topics[0] == MoochVault.ExitResidual.selector) {
                residual = true;
            }
        }
        uint256 sold = inv - vault.inventory(BASE_WETH, tok);
        console2.log("vault.mirror() gas, partial exit, real PoolManager, cold", g);
        console2.log("sold, as bps of the holding", (sold * 10_000) / inv);
        assertGt(sold, 0, "part of it sells");
        assertLt(sold, inv, "and only part: this is the partial path");
        assertEq(vault.exitBacklog(BASE_WETH, tok), inv - sold);
        assertTrue(residual);
        assertLt(g, 470_000);
    }

    /// @dev The slot of `target` (the real system contract or callback proxy) in which `debt(who)` lives, found by writing
    ///      to each slot the call reads.
    function _debtSlot(address target, address who) internal returns (bytes32 slot) {
        vm.record();
        IPayable(payable(target)).debt(who);
        (bytes32[] memory reads,) = vm.accesses(target);
        for (uint256 i = 0; i < reads.length; i++) {
            bytes32 before_ = vm.load(target, reads[i]);
            vm.store(target, reads[i], bytes32(uint256(424242)));
            (bool ok, bytes memory ret) = target.staticcall(abi.encodeCall(IPayable.debt, (who)));
            vm.store(target, reads[i], before_);
            if (ok && ret.length >= 32 && abi.decode(ret, (uint256)) == 424242) return reads[i];
        }
        revert("debt slot not found");
    }

    /// @dev `coverDebt` against the REAL system contract's code. The debt itself is planted in its storage: how the
    ///      network creates one, and whether it resumes deliveries afterwards, cannot be exercised on a fork.
    function test_F5_coverDebtSettlesADebtOnTheRealSystemContract() public {
        vm.selectFork(lasnaFork);
        vm.deal(address(this), 10 ether);
        MoochWatcher w = _deployWatcher(_watcherConfig(BASE_ID, BASE_PM, leader, BASE_WETH, tok));
        ISystemContract system = ISystemContract(payable(SYSTEM_ADDR));
        assertEq(system.debt(address(w)), 0);
        w.coverDebt(); // nothing owed: reads the real system contract and moves nothing
        assertEq(address(w).balance, 1 ether);

        bytes32 slot = _debtSlot(SYSTEM_ADDR, address(w));
        vm.store(SYSTEM_ADDR, slot, bytes32(uint256(0.01 ether)));
        assertEq(system.debt(address(w)), 0.01 ether, "the contract reports the planted debt");
        uint256 systemBefore = SYSTEM_ADDR.balance;
        vm.prank(makeAddr("anyone"));
        w.coverDebt();
        assertEq(system.debt(address(w)), 0, "the real receive() credits the payment to the watcher's debt");
        assertEq(address(w).balance, 0.99 ether, "exactly the debt left the watcher");
        assertEq(SYSTEM_ADDR.balance - systemBefore, 0.01 ether);
    }

    /// @dev The vault's `coverDebt` against the REAL Base Sepolia callback proxy's code, with the debt planted in its
    ///      storage in the same way.
    function test_F7_vaultCoverDebtSettlesADebtOnTheRealCallbackProxy() public {
        _deployAll();
        vm.selectFork(baseFork);
        IPayable realProxy = IPayable(payable(BASE_PROXY));
        vm.deal(address(vault), 1 ether);
        assertEq(realProxy.debt(address(vault)), 0);
        bytes32 slot = _debtSlot(BASE_PROXY, address(vault));
        vm.store(BASE_PROXY, slot, bytes32(uint256(0.01 ether)));
        MoochVault.Health memory h = vault.health(BASE_WETH);
        assertTrue(h.proxyDebtKnown);
        assertEq(h.proxyDebt, 0.01 ether, "health reports the real proxy's debt");
        uint256 proxyBefore = BASE_PROXY.balance;
        vm.prank(makeAddr("anyone"));
        vault.coverDebt();
        assertEq(realProxy.debt(address(vault)), 0, "the real receive() credits the payment to the vault's debt");
        assertEq(address(vault).balance, 0.99 ether, "exactly the debt left the vault");
        assertEq(BASE_PROXY.balance - proxyBefore, 0.01 ether);
    }

    /// @dev One reaction on the real system contract with cold storage.
    function _coldRealReact(IReactive.LogRecord memory r) internal returns (uint256 used) {
        vm.cool(address(watcher));
        vm.cool(SYSTEM_ADDR);
        vm.prank(SYSTEM_ADDR);
        uint256 g = gasleft();
        watcher.react(r);
        used = g - gasleft();
    }

    function _coldRealPair(IReactive.LogRecord[] memory recs, uint256 crossOn)
        internal
        returns (uint256 first, uint256 completing)
    {
        if (crossOn == 1) vm.deal(address(watcher), 1);
        first = _coldRealReact(recs[0]);
        if (crossOn == 2) vm.deal(address(watcher), 1);
        completing = _coldRealReact(recs[1]);
    }

    /// @dev The reserve signal's cost on the real system contract: both legs, off, on and quiet, and crossing.
    function test_F6_reactGasWithTheReserveSignalOnTheRealSystemContract() public {
        _deployAll();
        Vm.Log[] memory logs = _leaderSwapOnBase(router, true, 0.005 ether);
        IReactive.LogRecord[] memory recs = _toRecords(logs, uint256(keccak256("gas tx")), BASE_ID, BASE_PM);
        assertEq(recs.length, 2, "the two legs");
        vm.selectFork(lasnaFork);
        uint256 snap = vm.snapshotState();
        (uint256 offFirst, uint256 offLast) = _coldRealPair(recs, 0);
        vm.revertToState(snap);
        watcher.setReserveThresholds(0.5 ether, 0.25 ether); // the watcher holds 1 ether
        snap = vm.snapshotState();
        (uint256 onFirst, uint256 onLast) = _coldRealPair(recs, 0);
        vm.revertToState(snap);
        snap = vm.snapshotState();
        (uint256 crossFirst,) = _coldRealPair(recs, 1);
        assertEq(uint256(watcher.reserveSignalled()), 2);
        vm.revertToState(snap);
        (, uint256 crossLast) = _coldRealPair(recs, 2);
        assertEq(uint256(watcher.reserveSignalled()), 2);
        console2.log("real react cold, first leg: off / on / crossing", offFirst, onFirst, crossFirst);
        console2.log("real react cold, completing leg: off / on / crossing", offLast, onLast, crossLast);
        assertLt(crossFirst, 900_000);
        assertLt(crossLast, 900_000);
    }

    function test_F2_wholePipelineOnRealContracts() public {
        _deployAll();
        // the real callback proxy answers `debt`, which `health` and `coverDebt` depend on
        MoochVault.Health memory h = vault.health(BASE_WETH);
        assertTrue(h.proxyDebtKnown, "the real proxy's debt is readable");
        assertEq(h.proxyDebt, 0);
        vm.prank(makeAddr("anyone"));
        vault.coverDebt(); // nothing owed: reads the real proxy and moves nothing
        // the live pool for this pair has tick spacing 200: the deployed vault refuses it
        vm.expectRevert(MoochVault.OutsideContainment.selector);
        vault.configureToken(tok, tok, 18, BASE_WETH, liveFee, liveTs);
        // ---- the leader buys with WETH on the real pool
        Vm.Log[] memory logs = _leaderSwapOnBase(router, true, 0.005 ether);
        uint256 leaderGot = IERC20Like(tok).balanceOf(leader);
        assertGt(leaderGot, 0, "the real swap executed");
        // ---- the real system contract delivers (impersonated) and the watcher requests the callback
        Relayed memory r = _relayToWatcher(logs);
        assertEq(r.detected, 1, "the watcher reported exactly one SwapDetected");
        assertEq(r.requests, 1, "and the real system contract recorded exactly one callback request");
        assertEq(r.cb.chainId, BASE_ID);
        assertEq(r.cb.recipient, address(vault));
        assertEq(r.cb.gasLimit, DEFAULT_CALLBACK_GAS, "the deploy script's default request");
        assertEq(bytes4(r.cb.payload), IMoochVault.mirror.selector);
        console2.log("worst react() gas on the real system contract (cold)", r.reactGas);
        // the placeholder first argument is zero here: the real system rewrites it at delivery, which a fork cannot do
        Decoded memory d = _decode(r.cb.payload);
        assertEq(d.placeholder, address(0));
        assertEq(uint256(d.txh), r.txHash);
        assertEq(d.ld, leader);
        assertEq(d.sold, BASE_WETH);
        assertEq(d.bought, tok);
        assertEq(d.aSold, 0.005 ether, "the leader's real WETH amount");
        assertEq(d.aBought, leaderGot, "equals what the leader really received, from the leader's real IN leg");
        assertEq(d.prov, PROVENANCE_LEGS);

        // ---- Base: the vault mirrors on the real PoolManager
        uint256 wethBefore = IWETH(BASE_WETH).balanceOf(address(vault));
        vm.selectFork(baseFork);
        vm.recordLogs();
        (bool ok, uint256 g) = _deliverToVault(r.cb.payload, r.cb.gasLimit);
        assertTrue(ok, "mirror() did not revert");
        console2.log("vault.mirror() gas, first buy, every control on, cold, real PoolManager", g);
        assertLt(g + 100_000, r.cb.gasLimit - 130_000, "100k of margin under the gas the proxy forwards");
        Vm.Log[] memory vlogs = vm.getRecordedLogs();
        bool mirrored;
        for (uint256 i = 0; i < vlogs.length; i++) {
            if (
                vlogs[i].emitter == address(vault)
                    && vlogs[i].topics[0]
                        == keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)")
            ) {
                mirrored = true;
                (bool isBuy,, uint256 amtIn,, bool clipped,) =
                    abi.decode(vlogs[i].data, (bool, address, uint256, uint256, bool, uint8));
                assertTrue(isBuy);
                assertEq(amtIn, 0.005 ether);
                assertFalse(clipped);
            }
        }
        assertTrue(mirrored, "a Mirrored event from a real swap");
        assertEq(wethBefore - IWETH(BASE_WETH).balanceOf(address(vault)), 0.005 ether, "real WETH left the vault");
        assertGt(IERC20Like(tok).balanceOf(address(vault)), 0, "real tokens arrived");
        assertEq(vault.inventory(BASE_WETH, tok), IERC20Like(tok).balanceOf(address(vault)));
        assertEq(vault.totalCostBasis(BASE_WETH), 0.005 ether);
    }

    function test_F3_aBuyThenAProportionalExitOnRealContracts() public {
        _deployAll();
        vm.selectFork(baseFork);
        Relayed memory buy = _relayToWatcher(_leaderSwapOnBase(router, true, 0.005 ether));
        // the leader's position in the token is what it received
        uint256 leaderTok = IERC20Like(tok).balanceOf(leader);
        (bool ok,) = _deliverToVault(buy.cb.payload, buy.cb.gasLimit);
        assertTrue(ok);
        uint256 inv = vault.inventory(BASE_WETH, tok);
        assertGt(inv, 0);
        assertEq(vault.leaderPosition(tok), leaderTok);

        // the leader sells half of its tokens back
        vm.selectFork(baseFork);
        Relayed memory sell = _relayToWatcher(_leaderSwapOnBase(router, false, leaderTok / 2));
        assertEq(sell.requests, 1, "the exit is detected from the real logs too");
        uint256 wethBefore = IWETH(BASE_WETH).balanceOf(address(vault));
        vm.selectFork(baseFork);
        (bool ok2, uint256 g) = _deliverToVault(sell.cb.payload, sell.cb.gasLimit);
        assertTrue(ok2);
        console2.log("vault.mirror() gas, proportional exit, real PoolManager (slot0 read included)", g);
        uint256 sold = inv - vault.inventory(BASE_WETH, tok);
        assertApproxEqAbs(
            sold, inv / 2, 2, "the vault sold half of its own inventory, as the leader sold half of its position"
        );
        assertGt(IWETH(BASE_WETH).balanceOf(address(vault)), wethBefore, "real WETH came back");
        assertLt(vault.realizedPnl(BASE_WETH), 0, "round trip through a 1% fee pool is a small realized loss");
        console2.log("realized PnL after the partial exit (wei, negative)", uint256(-vault.realizedPnl(BASE_WETH)));
        assertLt(g + 100_000, 650_000 - 130_000);
    }

    function test_F4_aHeavyTokenIsACapacitySkipNotABreakerFailure() public {
        // MEME is a compliance and vote-checkpoint token: its transfer costs about 600k gas inside the PoolManager's take.
        tok = MEME;
        poolFee = 3000;
        liveFee = 3000;
        liveTs = 60;
        _deployAll();
        vm.selectFork(baseFork);
        Relayed memory buy = _relayToWatcher(_leaderSwapOnBase(router, true, 0.005 ether));
        assertEq(buy.requests, 1);
        // the gas the vault really receives from the proxy at the default 800k request: 800k less the 130k withheld
        vm.recordLogs();
        (bool ok, uint256 g) = _deliverToVault(buy.cb.payload, buy.cb.gasLimit - 130_000);
        assertTrue(ok, "mirror itself does not revert: the swap's out of gas is caught and reported");
        console2.log("gas used when the swap ran out of its allowance", g);
        assertEq(vault.inventory(BASE_WETH, tok), 0, "nothing was bought");
        Vm.Log[] memory vl = vm.getRecordedLogs();
        bool capacity;
        for (uint256 i = 0; i < vl.length; i++) {
            if (
                vl[i].emitter == address(vault)
                    && vl[i].topics[0] == keccak256("Skipped(bytes32,uint8,address,address,uint8)")
            ) {
                capacity = uint256(vl[i].topics[2]) == uint256(MoochVault.SkipReason.CapacityExceeded);
            }
        }
        assertTrue(capacity, "reported as a capacity skip, on the real PoolManager and the real heavy token");
        MoochVault.BuyControls memory c = vault.buyControls(BASE_WETH);
        assertEq(c.failureStreak, 0, "an out-of-gas swap no longer counts toward the breaker");
        assertFalse(c.breakerTripped);
        // with unlimited gas the same buy needs more than the proxy would ever forward
        vm.selectFork(baseFork);
        Relayed memory buy2 = _relayToWatcher(_leaderSwapOnBase(router, true, 0.004 ether));
        (bool ok2, uint256 g2) = _deliverToVault(buy2.cb.payload, 10_000_000);
        assertTrue(ok2);
        console2.log("gas the same buy really needs for this token", g2);
        assertGt(g2, DEFAULT_CALLBACK_GAS - 130_000, "more than the vault receives at the default request");
    }

    struct Decoded {
        address placeholder;
        bytes32 txh;
        address ld;
        address sold;
        address bought;
        uint256 aSold;
        uint256 aBought;
        uint8 prov;
    }

    function _decode(bytes memory payload) internal pure returns (Decoded memory d) {
        (d.placeholder, d.txh, d.ld, d.sold, d.bought, d.aSold, d.aBought, d.prov) =
            abi.decode(_tail(payload), (address, bytes32, address, address, address, uint256, uint256, uint8));
    }

    function _tail(bytes memory data) internal pure returns (bytes memory out) {
        out = new bytes(data.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = data[i + 4];
        }
    }
}
