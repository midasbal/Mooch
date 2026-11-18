// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";

import {MoochWatcher} from "../src/MoochWatcher.sol";
import {IMoochVault} from "../src/interfaces/IMoochVault.sol";
import {PROVENANCE_DIRECT} from "../src/interfaces/IMoochVault.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {MockSystem} from "./utils/MockSystem.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";

/// @dev Drives the watcher with logs recorded from real transactions on a real Uniswap v4 PoolManager. Only logs that match
///      the watcher's own constructor subscriptions are delivered, as on the Reactive network.
contract MoochWatcherTest is V4Fixture {
    uint256 internal constant ORIGIN = 1301;
    uint256 internal constant DEST = 84532;
    bytes32 internal constant TRANSFER_SIG = keccak256("Transfer(address,address,uint256)");
    bytes32 internal constant SWAP_SIG = keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)");
    bytes32 internal constant SWAP_DETECTED_SIG = keccak256("SwapDetected(uint256,address,address,uint256,uint256)");
    bytes32 internal constant SKIPPED_SIG = keccak256("Skipped(uint256,uint8,address)");

    IPoolManager internal pm;
    TestRouter internal router;
    MockSystem internal sys;
    MockERC20 internal X;
    MockERC20 internal Y;
    MockERC20 internal Z;
    MockERC20 internal Q;
    PoolKey internal kXY;
    PoolKey internal kXZ;
    PoolKey internal kZY;
    PoolKey internal kXQ;
    PoolKey internal kNat;
    MoochWatcher internal w;

    address internal leader = makeAddr("leader");
    address internal lp = makeAddr("lp");
    address internal other = makeAddr("other");
    address internal trader = makeAddr("trader");
    address internal vaultAddr = makeAddr("vault");
    uint256 internal nonce;

    receive() external payable {}

    function setUp() public {
        sys = _etchSystem();
        pm = _deployPoolManager();
        router = new TestRouter(pm);
        X = _token("X", 18);
        Y = _token("Y", 18);
        Z = _token("Z", 18);
        Q = _token("Q", 18);
        address[4] memory all = [address(X), address(Y), address(Z), address(Q)];
        for (uint256 i = 0; i < 4; i++) {
            _fund(MockERC20(all[i]), lp, address(router), 1e30);
            _fund(MockERC20(all[i]), leader, address(router), 1e30);
            _fund(MockERC20(all[i]), trader, address(router), 1e30);
        }
        vm.deal(lp, 1_000 ether);
        vm.deal(leader, 100 ether);
        kXY = _key(address(X), address(Y), 3000, 60);
        kXZ = _key(address(X), address(Z), 3000, 60);
        kZY = _key(address(Z), address(Y), 3000, 60);
        kXQ = _key(address(X), address(Q), 3000, 60);
        kNat = PoolKey(Currency.wrap(address(0)), Currency.wrap(address(Y)), 3000, 60, kXY.hooks);
        _seed(pm, router, kXY, lp, 1e24, 0);
        _seed(pm, router, kXZ, lp, 1e24, 0);
        _seed(pm, router, kZY, lp, 1e24, 0);
        _seed(pm, router, kXQ, lp, 1e24, 0);
        _seed(pm, router, kNat, lp, 1e20, 100 ether);

        address[] memory tokens = new address[](3);
        tokens[0] = address(X);
        tokens[1] = address(Y);
        tokens[2] = address(Z);
        PoolKey[] memory pools = new PoolKey[](5);
        pools[0] = kXY;
        pools[1] = kXZ;
        pools[2] = kZY;
        pools[3] = kXQ;
        pools[4] = kNat;
        w = new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, pools, 650_000);
        vm.etch(vaultAddr, hex"fe"); // a contract at the vault address, as in a real deployment (setVault requires code)
        w.setVault(vaultAddr);
    }

    // ------------------------------------------------------------------ helpers

    function _nextTx() internal returns (uint256) {
        return uint256(keccak256(abi.encode("tx", ++nonce)));
    }

    function _hop(PoolKey memory key, address tokenIn, uint256 amountIn) internal pure returns (TestRouter.Hop memory) {
        return TestRouter.Hop(key, Currency.unwrap(key.currency0) == tokenIn, amountIn);
    }

    function _run(address who, TestRouter.Hop[] memory hops, uint256 value) internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        vm.prank(who);
        router.swapPath{value: value}(hops);
        return vm.getRecordedLogs();
    }

    function _swap(address who, PoolKey memory key, address tokenIn, uint256 amountIn)
        internal
        returns (Vm.Log[] memory)
    {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = _hop(key, tokenIn, amountIn);
        return _run(who, h, 0);
    }

    function _lp(PoolKey memory key, int256 liq) internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        vm.prank(leader);
        router.modify(key, -1200, 1200, liq);
        return vm.getRecordedLogs();
    }

    function _send(MockERC20 t, address from, address to, uint256 amount) internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        vm.prank(from);
        t.transfer(to, amount);
        return vm.getRecordedLogs();
    }

    function _approve(MockERC20 t, address from) internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        vm.prank(from);
        t.approve(address(0xBEEF), 1);
        return vm.getRecordedLogs();
    }

    /// @dev Deliver the logs the watcher subscribed to, in order or reversed. Returns how many were delivered.
    function _deliver(Vm.Log[] memory logs, uint256 txHash, bool reverse) internal returns (uint256 n) {
        for (uint256 k = 0; k < logs.length; k++) {
            uint256 i = reverse ? logs.length - 1 - k : k;
            if (_subscribed(sys, ORIGIN, logs[i])) {
                vm.prank(SYSTEM);
                w.react(_record(logs[i], ORIGIN, txHash, i));
                n++;
            }
        }
    }

    function _deliver(Vm.Log[] memory logs, uint256 txHash) internal returns (uint256) {
        return _deliver(logs, txHash, false);
    }

    /// @dev Deliver and return only the events the watcher itself emitted.
    function _deliverRecorded(Vm.Log[] memory logs, uint256 txHash, bool reverse)
        internal
        returns (Vm.Log[] memory mine)
    {
        vm.recordLogs();
        _deliver(logs, txHash, reverse);
        Vm.Log[] memory all = vm.getRecordedLogs();
        uint256 n;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(w)) n++;
        }
        mine = new Vm.Log[](n);
        n = 0;
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(w)) mine[n++] = all[i];
        }
    }

    function _count(Vm.Log[] memory ev, bytes32 sig) internal pure returns (uint256 n) {
        for (uint256 i = 0; i < ev.length; i++) {
            if (ev[i].topics[0] == sig) n++;
        }
    }

    function _assertSwapDetected(
        Vm.Log[] memory ev,
        uint256 txh,
        address sold,
        address bought,
        uint256 amtSold,
        uint256 amtBought
    ) internal pure {
        assertEq(_count(ev, SWAP_DETECTED_SIG), 1, "exactly one SwapDetected");
        for (uint256 i = 0; i < ev.length; i++) {
            if (ev[i].topics[0] != SWAP_DETECTED_SIG) continue;
            assertEq(uint256(ev[i].topics[1]), txh);
            (address s, address b, uint256 a, uint256 c) = abi.decode(ev[i].data, (address, address, uint256, uint256));
            assertEq(s, sold);
            assertEq(b, bought);
            assertEq(a, amtSold);
            assertEq(c, amtBought);
        }
    }

    function _assertSkipped(Vm.Log[] memory ev, uint256 txh, MoochWatcher.SkipReason reason, address token)
        internal
        pure
    {
        assertEq(_count(ev, SKIPPED_SIG), 1, "exactly one Skipped");
        for (uint256 i = 0; i < ev.length; i++) {
            if (ev[i].topics[0] != SKIPPED_SIG) continue;
            assertEq(uint256(ev[i].topics[1]), txh);
            assertEq(uint256(ev[i].topics[2]), uint256(reason));
            assertEq(abi.decode(ev[i].data, (address)), token);
        }
    }

    /// @dev Deliver the Swap logs first, then everything else.
    function _deliverSwapLogsFirst(Vm.Log[] memory logs, uint256 txHash) internal {
        for (uint256 pass = 0; pass < 2; pass++) {
            for (uint256 i = 0; i < logs.length; i++) {
                bool isSwap = logs[i].topics.length > 0 && logs[i].topics[0] == SWAP_SIG;
                if ((pass == 0) != isSwap) continue;
                if (_subscribed(sys, ORIGIN, logs[i])) {
                    vm.prank(SYSTEM);
                    w.react(_record(logs[i], ORIGIN, txHash, i));
                }
            }
        }
    }

    /// @dev The leader's ground-truth ERC20 legs in a recorded transaction.
    function _legs(Vm.Log[] memory logs)
        internal
        view
        returns (address tokenOut, uint256 amountOut, address tokenIn, uint256 amountIn, uint256 outs, uint256 ins)
    {
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length != 3 || logs[i].topics[0] != TRANSFER_SIG) continue;
            if (address(uint160(uint256(logs[i].topics[1]))) == leader) {
                tokenOut = logs[i].emitter;
                amountOut += abi.decode(logs[i].data, (uint256));
                outs++;
            } else if (address(uint160(uint256(logs[i].topics[2]))) == leader) {
                tokenIn = logs[i].emitter;
                amountIn += abi.decode(logs[i].data, (uint256));
                ins++;
            }
        }
    }

    function _args(bytes memory p) internal pure returns (bytes memory out) {
        out = new bytes(p.length - 4);
        for (uint256 i = 0; i < out.length; i++) {
            out[i] = p[i + 4];
        }
    }

    function _lastCallback()
        internal
        view
        returns (
            address reactive,
            bytes32 txh,
            address ld,
            address sold,
            address bought,
            uint256 amtSold,
            uint256 amtBought
        )
    {
        MockSystem.Cb memory c = sys.cbAt(sys.cbCount() - 1);
        assertEq(bytes4(c.payload), IMoochVault.mirror.selector, "payload selector");
        (reactive, txh, ld, sold, bought, amtSold, amtBought,) =
            abi.decode(_args(c.payload), (address, bytes32, address, address, address, uint256, uint256, uint8));
    }

    function _lastProvenance() internal view returns (uint8 prov) {
        MockSystem.Cb memory c = sys.cbAt(sys.cbCount() - 1);
        (,,,,,,, prov) =
            abi.decode(_args(c.payload), (address, bytes32, address, address, address, uint256, uint256, uint8));
    }

    function _name(address t) internal view returns (string memory) {
        if (t == address(X)) return "X";
        if (t == address(Y)) return "Y";
        if (t == address(Z)) return "Z";
        if (t == address(Q)) return "Q";
        return "?";
    }

    // ------------------------------------------------------------------ constructor and access control

    function test_constructor_subscribesToLeaderTransfersAndConfiguredPools() public view {
        // 3 tokens x (OUT + IN) + 5 pools
        assertEq(sys.subCount(), 11);
        MockSystem.Sub memory out = sys.subAt(0);
        MockSystem.Sub memory inn = sys.subAt(1);
        assertEq(out.chainId, ORIGIN);
        assertEq(out.contract_, address(X));
        assertEq(out.topic0, uint256(TRANSFER_SIG));
        assertEq(out.topic1, uint256(uint160(leader)), "OUT: from the leader");
        assertEq(out.topic2, uint256(uint160(address(pm))), "OUT: to the PoolManager");
        assertEq(out.topic3, IGNORE);
        assertEq(inn.contract_, address(X));
        assertEq(inn.topic0, uint256(TRANSFER_SIG));
        assertEq(inn.topic1, uint256(uint160(address(pm))), "IN: from the PoolManager");
        assertEq(inn.topic2, uint256(uint160(leader)), "IN: to the leader");
        assertEq(inn.topic3, IGNORE);
        MockSystem.Sub memory pool0 = sys.subAt(6);
        assertEq(pool0.contract_, address(pm));
        assertEq(pool0.topic0, uint256(SWAP_SIG));
        assertEq(pool0.topic1, uint256(keccak256(abi.encode(kXY))), "Swap: topic1 = pool id");
        assertEq(w.TRANSFER_T(), uint256(TRANSFER_SIG));
        assertEq(w.SWAP_T(), uint256(SWAP_SIG));
    }

    function test_constructor_rejectsBadConfig() public {
        address[] memory tokens = new address[](1);
        tokens[0] = address(X);
        PoolKey[] memory pools = new PoolKey[](0);
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        new MoochWatcher(ORIGIN, DEST, address(0), address(pm), tokens, pools, 650_000);
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(0), tokens, pools, 650_000);
        vm.expectRevert(MoochWatcher.EmptyTokenList.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), new address[](0), pools, 650_000);
        vm.expectRevert(MoochWatcher.GasLimitTooLow.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, pools, 649_999);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, pools, 650_000); // the minimum is accepted
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, pools, 900_000); // and so is the maximum
        vm.expectRevert(MoochWatcher.GasLimitTooHigh.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, pools, 900_001);
    }

    function test_setVault_rejectsAnAddressWithNoCodeButKeepsTheOneTimeSemantics() public {
        MoochWatcher fresh =
            new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), new PoolKey[](0), 650_000);
        address eoa = makeAddr("noCode");
        // The code check applies only when the watcher runs on the vault's own chain (a same-chain deployment).
        vm.chainId(DEST);
        vm.expectRevert(MoochWatcher.VaultHasNoCode.selector);
        fresh.setVault(eoa);
        assertEq(fresh.vault(), address(0), "a rejected address does not consume the one-time setting");
        fresh.setVault(address(pm)); // any contract is accepted: this checks code, not identity
        assertEq(fresh.vault(), address(pm));
        vm.expectRevert(MoochWatcher.VaultAlreadySet.selector);
        fresh.setVault(vaultAddr);
    }

    function test_pools_aHookedPoolIsRejectedAtConstructionAndByAddPool() public {
        PoolKey memory hooked = PoolKey(kXY.currency0, kXY.currency1, 10_000, 200, IHooks(address(0xBEEF)));
        PoolKey[] memory one = new PoolKey[](1);
        one[0] = hooked;
        vm.expectRevert(MoochWatcher.HookedPool.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), one, 650_000);
        vm.expectRevert(MoochWatcher.HookedPool.selector);
        w.addPool(hooked);
        // the same pool without a hook is accepted
        PoolKey memory plain = PoolKey(kXY.currency0, kXY.currency1, 10_000, 200, IHooks(address(0)));
        uint256 before_ = w.listedPools().length;
        uint256 subs = sys.subCount();
        w.addPool(plain);
        assertEq(w.listedPools().length, before_ + 1);
        assertEq(sys.subCount(), subs + 1, "one Swap subscription added, and none by the rejected attempts");
    }

    function test_setVault_ownerOnlyAndOnce() public {
        MoochWatcher fresh =
            new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), new PoolKey[](0), 650_000);
        vm.prank(other);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        fresh.setVault(vaultAddr);
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        fresh.setVault(address(0));
        fresh.setVault(vaultAddr);
        vm.expectRevert(MoochWatcher.VaultAlreadySet.selector);
        fresh.setVault(other);
    }

    function test_react_onlyCallableBySystem() public {
        Vm.Log[] memory logs = _swap(leader, kXY, address(X), 1e18);
        for (uint256 i = 0; i < logs.length; i++) {
            if (_subscribed(sys, ORIGIN, logs[i])) {
                vm.expectRevert(); // AbstractPayer.NotAuthorized
                w.react(_record(logs[i], ORIGIN, 1, i));
                return;
            }
        }
        revert("no subscribed log");
    }

    function _one(address a) internal pure returns (address[] memory r) {
        r = new address[](1);
        r[0] = a;
    }

    // ------------------------------------------------------------------ the realistic action mix

    /// @dev Swap, send, receive, LP add, LP remove, approve, swap. Exactly the two real swaps are detected, with the
    ///      receipt's direction and amounts, and the callback payload carries them. Run with -vv for the action table.
    function test_actionMix_detectsOnlyRealSwaps() public {
        console2.log("action                      | leader legs (out/in) | watcher conclusion");
        uint256 cbs;

        // 1. real swap X -> Y
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 2e18);
        uint256 tx1 = _nextTx();
        (address tOut, uint256 aOut, address tIn, uint256 aIn,,) = _legs(a);
        Vm.Log[] memory ev = _deliverRecorded(a, tx1, false);
        _assertSwapDetected(ev, tx1, tOut, tIn, aOut, aIn);
        assertEq(sys.cbCount(), ++cbs, "swap X->Y detected once");
        (, bytes32 h, address ld, address sold, address bought, uint256 amtSold, uint256 amtBought) = _lastCallback();
        assertEq(h, bytes32(tx1));
        assertEq(ld, leader);
        assertEq(sold, address(X));
        assertEq(bought, address(Y));
        assertEq(amtSold, 2e18, "amount sold equals the receipt");
        assertEq(amtBought, aIn, "amount bought equals the receipt");
        console2.log(
            string.concat(
                "swap X->Y                   | out ", _name(tOut), " in ", _name(tIn), "       | SWAP detected"
            )
        );

        // 2. real swap Y -> X
        Vm.Log[] memory b = _swap(leader, kXY, address(Y), 1e18);
        uint256 tx2 = _nextTx();
        (tOut, aOut, tIn, aIn,,) = _legs(b);
        _deliver(b, tx2);
        assertEq(sys.cbCount(), ++cbs, "swap Y->X detected once");
        (,,, sold, bought, amtSold, amtBought) = _lastCallback();
        assertEq(sold, address(Y));
        assertEq(bought, address(X));
        assertEq(amtSold, 1e18);
        assertEq(amtBought, aIn);
        console2.log(
            string.concat(
                "swap Y->X                   | out ", _name(tOut), " in ", _name(tIn), "       | SWAP detected"
            )
        );

        // 3. plain send of X to another address: one OUT leg
        Vm.Log[] memory c = _send(X, leader, other, 5e17);
        _deliver(c, _nextTx());
        assertEq(sys.cbCount(), cbs, "send is not a swap");
        console2.log("send X to another address   | out X                | none");

        // 4. receive Y from another address: one IN leg
        Vm.Log[] memory d = _send(Y, trader, leader, 5e17);
        _deliver(d, _nextTx());
        assertEq(sys.cbCount(), cbs, "receive is not a swap");
        console2.log("receive Y                   | in Y                 | none");

        // 5. LP add (both tokens): two OUT legs of different tokens
        Vm.Log[] memory e = _lp(kXY, 1e20);
        (,,,, uint256 outs, uint256 ins) = _legs(e);
        assertEq(outs, 2);
        assertEq(ins, 0);
        _deliver(e, _nextTx());
        assertEq(sys.cbCount(), cbs, "LP add is not a swap");
        console2.log("LP add (both tokens)        | out X, out Y         | none");

        // 6. LP remove (both tokens): two IN legs of different tokens
        Vm.Log[] memory f = _lp(kXY, -1e20);
        (,,,, outs, ins) = _legs(f);
        assertEq(outs, 0);
        assertEq(ins, 2);
        _deliver(f, _nextTx());
        assertEq(sys.cbCount(), cbs, "LP remove is not a swap");
        console2.log("LP remove (both tokens)     | in X, in Y           | none");

        // 7. approve: no Transfer event, nothing is even delivered
        Vm.Log[] memory g = _approve(X, leader);
        assertEq(_deliver(g, _nextTx()), 0, "approve is not delivered");
        console2.log("approve                     | no Transfer          | not delivered");

        // 8. another real swap after the noise: still detected
        Vm.Log[] memory i = _swap(leader, kXY, address(X), 3e18);
        _deliver(i, _nextTx());
        assertEq(sys.cbCount(), ++cbs, "swap after the noise detected");
        assertEq(cbs, 3);
        console2.log("swap X->Y (after noise)     | out X in Y           | SWAP detected");
    }

    function test_callbackRequest_carriesDestinationGasAndReactivePlaceholder() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        _deliver(a, _nextTx());
        MockSystem.Cb memory c = sys.cbAt(0);
        assertEq(c.chainId, DEST);
        assertEq(c.recipient, vaultAddr);
        assertEq(c.gasLimit, 650_000);
        assertEq(w.MIN_CALLBACK_GAS(), 650_000, "the vault gas test assumes this minimum");
        assertGe(c.gasLimit, w.MIN_CALLBACK_GAS());
        assertLe(c.gasLimit, w.MAX_CALLBACK_GAS());
        (address reactive,,,,,,) = _lastCallback();
        assertEq(reactive, address(0), "first argument is the placeholder the system overwrites");
    }

    // ------------------------------------------------------------------ ordering, duplicates, aggregation

    function test_detection_isIndependentOfDeliveryOrder() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        _deliver(a, _nextTx(), true); // reverse log order: IN leg before OUT leg, Swap log first
        assertEq(sys.cbCount(), 1, "reverse order");

        Vm.Log[] memory b = _swap(leader, kXY, address(Y), 1e18);
        _deliverSwapLogsFirst(b, _nextTx()); // pool log before both legs
        assertEq(sys.cbCount(), 2, "pool log first");
    }

    function test_duplicateDelivery_isIgnored() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 t = _nextTx();
        _deliver(a, t);
        _deliver(a, t); // the same logs delivered again
        assertEq(sys.cbCount(), 1, "one callback");
        (,,, address s, address bgt, uint256 amtSold,) = _lastCallback();
        assertEq(s, address(X));
        assertEq(bgt, address(Y));
        assertEq(amtSold, 1e18, "amounts were not double counted");
    }

    function test_twoSwapsNettedIntoOneTransaction_areAggregated() public {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](2);
        h[0] = _hop(kXY, address(X), 1e18);
        h[1] = _hop(kXY, address(X), 2e18);
        Vm.Log[] memory a = _run(leader, h, 0);
        (, uint256 aOut,, uint256 aIn,,) = _legs(a);
        _deliver(a, _nextTx());
        assertEq(sys.cbCount(), 1);
        (,,,,, uint256 amtSold, uint256 amtBought) = _lastCallback();
        assertEq(amtSold, 3e18);
        assertEq(amtSold, aOut);
        assertEq(amtBought, aIn);
    }

    // ------------------------------------------------------------------ false positives

    function test_multiHop_isNotConfirmedInV1() public {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](2);
        h[0] = _hop(kXZ, address(X), 1e18);
        h[1] = TestRouter.Hop(kZY, Currency.unwrap(kZY.currency0) == address(Z), 0);
        Vm.Log[] memory a = _run(leader, h, 0);
        (address tOut,, address tIn,, uint256 outs, uint256 ins) = _legs(a);
        assertEq(tOut, address(X));
        assertEq(tIn, address(Y));
        assertEq(outs + ins, 2, "the intermediate token never touches the leader");
        _deliver(a, _nextTx());
        assertEq(sys.cbCount(), 0, "no single pool trades X for Y, so it is not corroborated");
    }

    function test_unrelatedReceivePairedWithSale_isRejected() public {
        // The leader sells X in one place and, in the same transaction, receives Y from an unrelated sender.
        // A bystander's real swap on the X/Y pool is in the same transaction, but its amounts do not match the legs.
        Vm.Log[] memory sale = _send(X, leader, other, 1e18);
        Vm.Log[] memory incoming = _send(Y, trader, leader, 7e17);
        Vm.Log[] memory bystander = _swap(trader, kXY, address(X), 4e18);
        uint256 t = _nextTx();
        _deliver(sale, t);
        _deliver(incoming, t);
        _deliver(bystander, t);
        assertEq(sys.cbCount(), 0, "a coincidental pair is not a swap");
    }

    function test_unrelatedLegsWithNoPoolLog_areRejected() public {
        Vm.Log[] memory sale = _send(X, leader, other, 1e18);
        Vm.Log[] memory incoming = _send(Y, trader, leader, 7e17);
        uint256 t = _nextTx();
        _deliver(sale, t);
        _deliver(incoming, t);
        assertEq(sys.cbCount(), 0, "no corroborating Swap log");
    }

    /// @dev Negative control for corroboration: the legs of a REAL swap are not enough on their own, and the pool's own Swap
    ///      log is what confirms them.
    function test_legsOfARealSwapAreNotEnough_theSwapLogConfirmsThem() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 t = _nextTx();
        for (uint256 i = 0; i < a.length; i++) {
            bool isSwap = a[i].topics.length > 0 && a[i].topics[0] == SWAP_SIG;
            if (!isSwap && _subscribed(sys, ORIGIN, a[i])) {
                vm.prank(SYSTEM);
                w.react(_record(a[i], ORIGIN, t, i));
            }
        }
        assertEq(sys.cbCount(), 0, "both legs seen, no pool log yet: nothing is requested");
        for (uint256 i = 0; i < a.length; i++) {
            bool isSwap = a[i].topics.length > 0 && a[i].topics[0] == SWAP_SIG;
            if (isSwap && _subscribed(sys, ORIGIN, a[i])) {
                vm.prank(SYSTEM);
                w.react(_record(a[i], ORIGIN, t, i));
            }
        }
        assertEq(sys.cbCount(), 1, "the pool's Swap log completes the confirmation");
    }

    function test_extraDistinctToken_makesTheTransactionAmbiguous() public {
        // Two real swaps in one transaction that sell two different tokens (X for Y and Z for Y): two OUT tokens.
        TestRouter.Hop[] memory h = new TestRouter.Hop[](2);
        h[0] = _hop(kXY, address(X), 1e18);
        h[1] = _hop(kZY, address(Z), 1e15);
        Vm.Log[] memory both = _run(leader, h, 0);
        _deliver(both, _nextTx());
        assertEq(sys.cbCount(), 0, "two distinct OUT tokens: rejected rather than guessed");
    }

    function test_swapWhoseLogSenderIsTheVault_isIgnored() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        for (uint256 i = 0; i < a.length; i++) {
            if (a[i].topics.length > 0 && a[i].topics[0] == SWAP_SIG) {
                a[i].topics[2] = bytes32(uint256(uint160(vaultAddr)));
            }
        }
        _deliver(a, _nextTx());
        assertEq(sys.cbCount(), 0, "reflexivity guard: the vault's own swaps never count");
    }

    function test_logsOutsideTheSubscriptionAreIgnored() public {
        // A leader leg on the right token but the wrong chain, a non-followed token, and an NFT-style transfer.
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        for (uint256 i = 0; i < a.length; i++) {
            if (!_subscribed(sys, ORIGIN, a[i])) continue;
            vm.prank(SYSTEM);
            w.react(_record(a[i], ORIGIN + 1, 99, i)); // wrong chain
        }
        assertEq(sys.cbCount(), 0, "wrong chain");

        Vm.Log memory nft;
        nft.emitter = address(X);
        nft.topics = new bytes32[](4);
        nft.topics[0] = TRANSFER_SIG;
        nft.topics[1] = bytes32(uint256(uint160(leader)));
        nft.topics[2] = bytes32(uint256(uint160(other)));
        nft.topics[3] = bytes32(uint256(1));
        vm.prank(SYSTEM);
        w.react(_record(nft, ORIGIN, 100, 0)); // ERC721-style: no 32-byte data
        Vm.Log memory unfollowed = nft;
        unfollowed.emitter = address(Q);
        unfollowed.data = abi.encode(uint256(5));
        unfollowed.topics = new bytes32[](3);
        unfollowed.topics[0] = TRANSFER_SIG;
        unfollowed.topics[1] = bytes32(uint256(uint160(leader)));
        unfollowed.topics[2] = bytes32(uint256(uint160(other)));
        vm.prank(SYSTEM);
        w.react(_record(unfollowed, ORIGIN, 101, 0)); // a token the watcher does not follow
        (,, bool hasOut,,,,,,,) = _txState(100);
        assertFalse(hasOut);
        (,, hasOut,,,,,,,) = _txState(101);
        assertFalse(hasOut);
        assertEq(sys.cbCount(), 0);
    }

    function _txState(uint256 txHash)
        internal
        view
        returns (address, address, bool, bool, bool, bool, bool, uint128, uint128, bytes32)
    {
        return w.txState(txHash);
    }

    function test_noVault_noCallback() public {
        MoochWatcher fresh =
            new MoochWatcher(ORIGIN, DEST, leader, address(pm), _two(address(X), address(Y)), _pools1(kXY), 650_000);
        // Re-etch is not needed: the mock records for any subscriber. Deliver to the fresh watcher.
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 before = sys.cbCount();
        uint256 t = _nextTx();
        for (uint256 i = 0; i < a.length; i++) {
            if (a[i].topics.length > 0 && (a[i].topics[0] == TRANSFER_SIG || a[i].topics[0] == SWAP_SIG)) {
                vm.prank(SYSTEM);
                fresh.react(_record(a[i], ORIGIN, t, i));
            }
        }
        assertEq(sys.cbCount(), before, "no vault set, nothing requested");
    }

    function _two(address a, address b) internal pure returns (address[] memory r) {
        r = new address[](2);
        r[0] = a;
        r[1] = b;
    }

    function _pools1(PoolKey memory k) internal pure returns (PoolKey[] memory r) {
        r = new PoolKey[](1);
        r[0] = k;
    }

    // ------------------------------------------------------------------ skips

    function test_nativeLeg_isReportedAsSkippedNotMirrored() public {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kNat, true, 1e17); // native ETH in, Y out
        Vm.Log[] memory a = _run(leader, h, 1e17);
        (,, address tIn,, uint256 outs, uint256 ins) = _legs(a);
        assertEq(tIn, address(Y));
        assertEq(outs, 0, "the native leg has no ERC20 Transfer");
        assertEq(ins, 1);
        uint256 t = _nextTx();
        Vm.Log[] memory ev = _deliverRecorded(a, t, false);
        _assertSkipped(ev, t, MoochWatcher.SkipReason.NativeLeg, address(0));
        assertEq(_count(ev, SWAP_DETECTED_SIG), 0);
        assertEq(sys.cbCount(), 0);
    }

    function test_nativeLeg_reportedWhenPoolLogArrivesLast() public {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kNat, false, 1e17); // Y in, native ETH out
        Vm.Log[] memory a = _run(leader, h, 0);
        uint256 t = _nextTx();
        Vm.Log[] memory ev = _deliverRecorded(a, t, true); // reverse order: the leg is processed before the pool log
        _assertSkipped(ev, t, MoochWatcher.SkipReason.NativeLeg, address(0));
        assertEq(sys.cbCount(), 0);
    }

    function test_unwatchedToken_isReportedAsSkipped() public {
        Vm.Log[] memory a = _swap(leader, kXQ, address(X), 1e18); // X -> Q, and Q is not followed
        uint256 t = _nextTx();
        Vm.Log[] memory ev = _deliverRecorded(a, t, false);
        _assertSkipped(ev, t, MoochWatcher.SkipReason.UnwatchedToken, address(Q));
        assertEq(sys.cbCount(), 0, "not mirrored");
    }

    function test_skipIsReportedOnce() public {
        Vm.Log[] memory a = _swap(leader, kXQ, address(X), 1e18);
        uint256 t = _nextTx();
        _deliver(a, t);
        vm.recordLogs();
        _deliver(a, t);
        Vm.Log[] memory again = vm.getRecordedLogs();
        assertEq(again.length, 0, "a redelivery emits nothing");
    }

    // ------------------------------------------------------------------ provenance

    function test_callbackPayload_carriesTheDirectProvenance() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        _deliver(a, _nextTx());
        assertEq(sys.cbCount(), 1);
        assertEq(_lastProvenance(), PROVENANCE_DIRECT, "the watcher sets the strong, direct value");
        assertEq(PROVENANCE_DIRECT, 1, "0 is reserved for unspecified");
    }

    // ------------------------------------------------------------------ lifecycle: stored subscription parameters

    function test_lifecycle_viewsListWhatIsSubscribed() public view {
        address[] memory t = w.watchedTokens();
        bytes32[] memory p = w.listedPools();
        assertEq(t.length, 3);
        assertEq(p.length, 5);
        assertEq(t[0], address(X));
        assertEq(p[0], keccak256(abi.encode(kXY)));
    }

    function test_constructor_rejectsDuplicateTokensAndPools() public {
        address[] memory dup = new address[](2);
        dup[0] = address(X);
        dup[1] = address(X);
        vm.expectRevert(MoochWatcher.AlreadyWatched.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), dup, new PoolKey[](0), 650_000);
        PoolKey[] memory pdup = new PoolKey[](2);
        pdup[0] = kXY;
        pdup[1] = kXY;
        vm.expectRevert(MoochWatcher.PoolAlreadyListed.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), pdup, 650_000);
    }

    // ------------------------------------------------------------------ lifecycle: dynamic tokens and pools

    function test_addToken_subscribesAndStartsDelivering() public {
        // Q is not followed: the X to Q swap delivers its Swap log (kXQ is listed) and the X leg, but not the Q leg
        Vm.Log[] memory before_ = _swap(leader, kXQ, address(X), 1e18);
        assertEq(_deliver(before_, _nextTx()), 2, "Swap log and the X leg only");
        assertEq(sys.cbCount(), 0, "Q is not watched, so nothing is mirrored");
        uint256 subs = sys.subCount();
        w.addToken(address(Q));
        assertEq(sys.subCount(), subs + 2, "two subscriptions: leader out and leader in, against the PoolManager");
        MockSystem.Sub memory sOut = sys.subAt(subs);
        MockSystem.Sub memory sIn = sys.subAt(subs + 1);
        assertEq(sOut.contract_, address(Q));
        assertEq(sOut.topic1, uint256(uint160(leader)));
        assertEq(sOut.topic2, uint256(uint160(address(pm))));
        assertEq(sIn.contract_, address(Q));
        assertEq(sIn.topic1, uint256(uint160(address(pm))));
        assertEq(sIn.topic2, uint256(uint160(leader)));
        assertTrue(w.watched(address(Q)));
        assertEq(w.watchedTokens().length, 4);
        Vm.Log[] memory after_ = _swap(leader, kXQ, address(X), 1e18);
        assertEq(_deliver(after_, _nextTx()), 3, "now the Q leg is delivered too");
        assertEq(sys.cbCount(), 1, "and the swap is mirrored");
    }

    function test_removeToken_unsubscribesExactlyWhatWasSubscribed() public {
        uint256 subs = sys.subCount();
        w.removeToken(address(Z));
        assertEq(sys.subCount(), subs - 2);
        assertEq(sys.unsubCount(), 2);
        assertFalse(w.watched(address(Z)));
        assertEq(w.watchedTokens().length, 2);
        Vm.Log[] memory a = _swap(leader, kXZ, address(X), 1e18);
        assertEq(_deliver(a, _nextTx()), 2, "the Z leg is no longer delivered");
        assertEq(sys.cbCount(), 0);
        // the other tokens are untouched and a swap still works
        Vm.Log[] memory b = _swap(leader, kXY, address(X), 1e18);
        _deliver(b, _nextTx());
        assertEq(sys.cbCount(), 1);
    }

    function test_addPoolAndRemovePool_subscribeAndUnsubscribe() public {
        PoolKey memory k2 = _key(address(X), address(Y), 500, 10);
        pm.initialize(k2, SQRT_1_1);
        vm.prank(lp);
        router.modify(k2, -6000, 6000, int256(1e24));
        uint256 subs = sys.subCount();
        w.addPool(k2);
        assertEq(sys.subCount(), subs + 1);
        assertEq(w.listedPools().length, 6);
        // a swap through the new pool is corroborated
        Vm.Log[] memory a = _swap(leader, k2, address(X), 1e18);
        _deliver(a, _nextTx());
        assertEq(sys.cbCount(), 1, "detected through the dynamically added pool");
        w.removePool(k2);
        assertEq(sys.subCount(), subs);
        assertEq(w.listedPools().length, 5);
        Vm.Log[] memory b = _swap(leader, k2, address(X), 1e18);
        _deliver(b, _nextTx());
        assertEq(sys.cbCount(), 1, "after removal the pool's logs are not delivered, so no second callback");
    }

    function test_dynamicLists_validateAndAreOwnerOnly() public {
        vm.expectRevert(MoochWatcher.AlreadyWatched.selector);
        w.addToken(address(X));
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        w.addToken(address(0));
        vm.expectRevert(MoochWatcher.NotWatched.selector);
        w.removeToken(address(Q));
        vm.expectRevert(MoochWatcher.PoolAlreadyListed.selector);
        w.addPool(kXY);
        PoolKey memory unknown = _key(address(Y), address(Q), 3000, 60);
        vm.expectRevert(MoochWatcher.PoolNotListed.selector);
        w.removePool(unknown);

        vm.startPrank(other);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.addToken(address(Q));
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.removeToken(address(X));
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.addPool(unknown);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.removePool(kXY);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.pause();
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.unpause();
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.retire();
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.withdrawReserve(1);
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ lifecycle: pause and unpause

    function test_pause_stopsCallbacksReportsTheSkipAndNeverReplays() public {
        w.pause();
        assertTrue(w.paused());
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 t = _nextTx();
        Vm.Log[] memory ev = _deliverRecorded(a, t, false);
        _assertSkipped(ev, t, MoochWatcher.SkipReason.Paused, address(0));
        assertEq(_count(ev, SWAP_DETECTED_SIG), 0);
        assertEq(sys.cbCount(), 0, "no callback while paused");

        w.unpause();
        assertFalse(w.paused());
        _deliver(a, t); // the stale swap is not replayed (it was marked done)
        assertEq(sys.cbCount(), 0, "a swap confirmed while paused is never mirrored later");
        vm.roll(block.number + 1); // later origin blocks are above the pause floor
        Vm.Log[] memory b = _swap(leader, kXY, address(X), 1e18);
        _deliver(b, _nextTx());
        assertEq(sys.cbCount(), 1, "new swaps are mirrored again");
    }

    // ------------------------------------------------------------------ lifecycle: retire and reserve

    function test_retire_removesEverySubscriptionAndIsIrreversible() public {
        uint256 subs = sys.subCount();
        assertEq(subs, 11);
        w.retire();
        assertTrue(w.retired());
        assertTrue(w.paused());
        assertEq(sys.subCount(), 0, "every stored subscription is gone");
        assertEq(sys.unsubCount(), 11);
        assertEq(w.watchedTokens().length, 0);
        assertEq(w.listedPools().length, 0);
        assertFalse(w.watched(address(X)));
        // nothing can be delivered any more
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        assertEq(_deliver(a, _nextTx()), 0);

        vm.expectRevert(MoochWatcher.Retired.selector);
        w.retire();
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.unpause();
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.addToken(address(Q));
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.removeToken(address(X));
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.addPool(kXY);
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.removePool(kXY);
    }

    function test_retire_evenIfLogsStillArrive_noCallbackIsRequested() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        w.retire();
        // a log already in flight when the subscriptions were removed: delivered by hand
        uint256 t = _nextTx();
        for (uint256 i = 0; i < a.length; i++) {
            bool isTransferOrSwap =
                a[i].topics.length > 0 && (a[i].topics[0] == TRANSFER_SIG || a[i].topics[0] == SWAP_SIG);
            if (!isTransferOrSwap) continue;
            vm.prank(SYSTEM);
            w.react(_record(a[i], ORIGIN, t, i));
        }
        assertEq(sys.cbCount(), 0, "retired means no callbacks");
    }

    function test_withdrawReserve_returnsFundsToTheOwner() public {
        vm.deal(address(w), 5 ether);
        uint256 before_ = address(this).balance;
        w.withdrawReserve(2 ether);
        assertEq(address(this).balance, before_ + 2 ether);
        assertEq(address(w).balance, 3 ether);
        vm.expectRevert(MoochWatcher.InsufficientReserve.selector);
        w.withdrawReserve(3 ether + 1);
        w.retire();
        w.withdrawReserve(3 ether); // available after retiring, which is the point
        assertEq(address(w).balance, 0);
    }

    // ------------------------------------------------------------------ build 9: bounded accumulation table

    struct Parts {
        Vm.Log sw;
        Vm.Log out_;
        Vm.Log in_;
        uint256 swI;
        uint256 outI;
        uint256 inI;
    }

    /// @dev Split a recorded leader swap into the three logs the watcher needs, with their original log indices.
    function _parts(Vm.Log[] memory logs) internal view returns (Parts memory p) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (!_subscribed(sys, ORIGIN, logs[i])) continue;
            if (logs[i].topics[0] == SWAP_SIG) {
                p.sw = logs[i];
                p.swI = i;
            } else if (address(uint160(uint256(logs[i].topics[1]))) == leader) {
                p.out_ = logs[i];
                p.outI = i;
            } else {
                p.in_ = logs[i];
                p.inI = i;
            }
        }
    }

    /// @dev Deliver one log with a chosen log index and block hash (the harness's `_record` uses block hash 0).
    function _one(Vm.Log memory l, uint256 txHash, uint256 logIndex, uint256 blockHash) internal {
        IReactive.LogRecord memory r = _record(l, ORIGIN, txHash, logIndex);
        r.blockHash = blockHash;
        vm.prank(SYSTEM);
        w.react(r);
    }

    function _cbAmounts(uint256 i) internal view returns (uint256 sold, uint256 bought) {
        (,,,, sold, bought,) = _lastCallbackAt(i);
    }

    function _lastCallbackAt(uint256 i)
        internal
        view
        returns (address reactive, bytes32 txh, address ld, address ts, uint256 aSold, uint256 aBought, uint8 prov)
    {
        bytes memory a = _args(sys.cbAt(i).payload);
        address tb;
        (reactive, txh, ld, ts, tb, aSold, aBought, prov) =
            abi.decode(a, (address, bytes32, address, address, address, uint256, uint256, uint8));
    }

    function test_acc_aPlainDuplicateLegDoesNotDoubleTheAmount() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _one(p.out_, t, p.outI, 7);
        _one(p.out_, t, p.outI, 7); // the same log again
        _one(p.sw, t, p.swI, 7);
        _one(p.sw, t, p.swI, 7);
        _one(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 1e18);
    }

    function test_acc_theSameLogAtAnotherIndexInTheSameBlockIsAGenuineSecondLeg() public {
        // A second transfer is a second leg: it counts, the sums no longer match the pool, and nothing is mirrored.
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _one(p.out_, t, p.outI, 7);
        _one(p.out_, t, p.outI + 400, 7);
        _one(p.sw, t, p.swI, 7);
        _one(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 0);
    }

    function test_acc_aReorgReInclusionResetsInsteadOfDoubling() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        // first inclusion (block hash 7): the Swap log and the OUT leg arrive...
        _one(p.sw, t, p.swI, 7);
        _one(p.out_, t, p.outI, 7);
        // ...then the transaction is re-included in another block (hash 8), at different log indices
        _one(p.sw, t, p.swI + 500, 8);
        _one(p.out_, t, p.outI + 500, 8);
        assertEq(sys.cbCount(), 0, "a leg of the superseded block does not combine with the new one");
        _one(p.in_, t, p.inI + 500, 8);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 1e18, "single amount, not doubled");
    }

    function test_acc_partialStateOfTheSupersededBlockIsDiscarded() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _one(p.sw, t, p.swI, 7);
        _one(p.out_, t, p.outI, 7);
        _one(p.in_, t, p.inI + 500, 8); // only the IN leg arrives from the new block
        assertEq(sys.cbCount(), 0, "the Swap log and OUT leg of the old block are gone");
    }

    function _reactGas(Vm.Log memory l, uint256 txHash, uint256 logIndex, uint256 blockHash)
        internal
        returns (uint256)
    {
        IReactive.LogRecord memory r = _record(l, ORIGIN, txHash, logIndex);
        r.blockHash = blockHash;
        vm.prank(SYSTEM);
        uint256 g = gasleft();
        w.react(r);
        return g - gasleft();
    }

    function test_acc_aCompletedEntryIgnoresALateDuplicateCheaply() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        uint256 gSwap = _reactGas(p.sw, t, p.swI, 7);
        uint256 gOut = _reactGas(p.out_, t, p.outI, 7);
        _one(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 1);
        uint256 late = _reactGas(p.out_, t, p.outI, 7);
        emit log_named_uint("first Swap log, gas", gSwap);
        emit log_named_uint("first OUT leg, gas", gOut);
        emit log_named_uint("late duplicate on a completed entry, gas", late);
        assertLt(late, gOut, "ignoring a completed entry is cheaper than counting a leg");
        assertLt(late, 45_000);
        // even the same transaction with a different block hash and index does not reopen a completed entry
        assertEq(_reactGas(p.out_, t, p.outI + 900, 9) < gOut, true);
        assertEq(sys.cbCount(), 1);
    }

    function test_acc_aCollisionOverwritesTheOlderEntryAndTheSurvivorConfirms() public {
        uint256 slots = w.TABLE_SIZE();
        Parts memory a = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 tA = _nextTx();
        uint256 tB = tA + slots; // maps to the same slot
        assertEq(tA % slots, tB % slots);
        // A is partly built...
        _one(a.sw, tA, a.swI, 7);
        _one(a.out_, tA, a.outI, 7);
        // ...B arrives completely and takes the slot
        Parts memory b = _parts(_swap(leader, kXZ, address(X), 2e18));
        _one(b.sw, tB, b.swI, 9);
        _one(b.out_, tB, b.outI, 9);
        _one(b.in_, tB, b.inI, 9);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 2e18, "the surviving entry confirmed with its own amounts");
        // A's remaining leg finds the slot owned by someone else, claims it, and cannot complete without its lost parts
        _one(a.in_, tA, a.inI, 7);
        assertEq(sys.cbCount(), 1, "the evicted transaction does not confirm");
        (address tokenOut,, bool hasOut, bool hasIn,,,,,,) = w.txState(tA);
        assertFalse(hasOut);
        assertTrue(hasIn);
        assertEq(tokenOut, address(0));
        // and B's state is gone from the table, as it was overwritten in place
        (,, bool bOut,,,,,,,) = w.txState(tB);
        assertFalse(bOut);
    }

    function test_acc_everyArrivalOrderConfirmsOnceWithTheSameAmounts() public {
        uint8[3][6] memory perms = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]];
        for (uint256 k = 0; k < 6; k++) {
            Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
            uint256 t = _nextTx();
            for (uint256 i = 0; i < 3; i++) {
                uint8 which = perms[k][i];
                if (which == 0) _one(p.sw, t, p.swI, 7);
                else if (which == 1) _one(p.out_, t, p.outI, 7);
                else _one(p.in_, t, p.inI, 7);
            }
            assertEq(sys.cbCount(), k + 1, "exactly one confirmation per ordering");
            (uint256 sold,) = _cbAmounts(k);
            assertEq(sold, 1e18);
        }
    }

    function test_acc_logsOfDifferentTransactionsMayInterleave() public {
        Parts memory a = _parts(_swap(leader, kXY, address(X), 1e18));
        Parts memory b = _parts(_swap(leader, kXZ, address(X), 2e18));
        uint256 tA = _nextTx();
        uint256 tB = _nextTx();
        require(tA % w.TABLE_SIZE() != tB % w.TABLE_SIZE(), "test needs different slots");
        _one(a.out_, tA, a.outI, 7);
        _one(b.in_, tB, b.inI, 9);
        _one(a.sw, tA, a.swI, 7);
        _one(b.sw, tB, b.swI, 9);
        _one(b.out_, tB, b.outI, 9);
        _one(a.in_, tA, a.inI, 7);
        assertEq(sys.cbCount(), 2);
        (uint256 s0,) = _cbAmounts(0);
        (uint256 s1,) = _cbAmounts(1);
        assertEq(s0, 2e18, "B completed first");
        assertEq(s1, 1e18);
    }

    function test_acc_aLogAtOrBelowThePauseHighWaterMarkIsIgnoredAfterUnpause() public {
        // normal running writes nothing for the pause machinery
        _deliver(_swap(leader, kXY, address(X), 5e17), _nextTx());
        assertEq(w.pausedHighBlock(), 0);
        assertEq(w.pauseFloor(), 0);
        uint256 cbs = sys.cbCount();

        vm.roll(block.number + 10);
        w.pause();
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _one(p.sw, t, p.swI, 7);
        _one(p.out_, t, p.outI, 7);
        _one(p.in_, t, p.inI, 7); // confirmed while paused: dropped
        assertEq(sys.cbCount(), cbs);
        uint256 high = block.number;
        assertEq(w.pausedHighBlock(), high);
        w.unpause();
        assertEq(w.pauseFloor(), high);

        // the same swap re-delivered under a new transaction hash and block hash, but from a block at or below the floor
        Parts memory q = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t2 = _nextTx();
        _one(q.sw, t2, q.swI, 11);
        _one(q.out_, t2, q.outI, 11);
        _one(q.in_, t2, q.inI, 11);
        assertEq(sys.cbCount(), cbs, "ignored: the block is at or below the pause floor");

        // a block above the floor is processed normally
        vm.roll(block.number + 1);
        Parts memory r = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t3 = _nextTx();
        _one(r.sw, t3, r.swI, 12);
        _one(r.out_, t3, r.outI, 12);
        _one(r.in_, t3, r.inI, 12);
        assertEq(sys.cbCount(), cbs + 1);
    }

    function test_acc_floorOnlyRisesAndSurvivesASecondPause() public {
        vm.roll(block.number + 5);
        w.pause();
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx());
        w.unpause();
        uint256 floor1 = w.pauseFloor();
        assertGt(floor1, 0);
        w.pause();
        w.unpause(); // nothing seen while paused: the floor does not move
        assertEq(w.pauseFloor(), floor1);
    }

    // ---- crafted logs, to pin down edge cases a real router does not produce on demand

    function _tLog(address token, address from, address to, uint256 amount) internal pure returns (Vm.Log memory l) {
        l.emitter = token;
        l.topics = new bytes32[](3);
        l.topics[0] = TRANSFER_SIG;
        l.topics[1] = bytes32(uint256(uint160(from)));
        l.topics[2] = bytes32(uint256(uint160(to)));
        l.data = abi.encode(amount);
    }

    /// @dev A Swap log of `key` in which the swapper pays `paid` of `tokenIn` and receives `got` of the other token.
    function _sLog(PoolKey memory key, address tokenIn, uint256 paid, uint256 got)
        internal
        view
        returns (Vm.Log memory l)
    {
        l.emitter = address(pm);
        l.topics = new bytes32[](3);
        l.topics[0] = SWAP_SIG;
        l.topics[1] = keccak256(abi.encode(key));
        l.topics[2] = bytes32(uint256(uint160(address(router))));
        bool in0 = Currency.unwrap(key.currency0) == tokenIn;
        int128 a0 = in0 ? -int128(int256(paid)) : int128(int256(got));
        int128 a1 = in0 ? int128(int256(got)) : -int128(int256(paid));
        l.data = abi.encode(a0, a1, uint160(1), uint128(1), int24(0), uint24(3000));
    }

    function test_acc_aCompletedEntryIsNotReopenedByAReInclusionOfTheWholeTransaction() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _one(p.sw, t, p.swI, 7);
        _one(p.out_, t, p.outI, 7);
        _one(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 1);
        // the whole transaction again, in another block: a second callback would only be rejected by the vault as a duplicate
        _one(p.sw, t, p.swI + 300, 9);
        _one(p.out_, t, p.outI + 300, 9);
        _one(p.in_, t, p.inI + 300, 9);
        assertEq(sys.cbCount(), 1);
    }

    function test_acc_aReInclusionAtTheSameLogIndicesStartsFresh() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _one(p.sw, t, p.swI, 7);
        _one(p.out_, t, p.outI, 7);
        // re-included in another block at the very same positions: the old block's indices must not shadow the new ones
        _one(p.sw, t, p.swI, 8);
        _one(p.out_, t, p.outI, 8);
        _one(p.in_, t, p.inI, 8);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 1e18);
    }

    function test_acc_swapsOfTwoDifferentPairsInOneTransactionAreNotGuessed() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        Vm.Log memory other_ = _sLog(kXZ, address(X), 1e17, 9e16); // some other pair in the same transaction
        uint256 t = _nextTx();
        _one(p.sw, t, p.swI, 7);
        _one(other_, t, 900, 7);
        _one(p.out_, t, p.outI, 7);
        _one(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 0);
        (,,,, bool amb,,,,,) = w.txState(t);
        assertTrue(amb);
    }

    function test_acc_theFlowMustBeTheLeadersOrderedPairNotJustEqualAmounts() public {
        // The leader sold 5 X and received 7 Y, but the only pool flow is a 5 X for 7 Z swap: same amounts, different pair.
        uint256 t = _nextTx();
        _one(_tLog(address(X), leader, address(pm), 5), t, 1, 7);
        _one(_tLog(address(Y), address(pm), leader, 7), t, 2, 7);
        _one(_sLog(kXZ, address(X), 5, 7), t, 3, 7);
        assertEq(sys.cbCount(), 0);
        // the right pool flow confirms the same legs
        uint256 t2 = _nextTx();
        _one(_tLog(address(X), leader, address(pm), 5), t2, 1, 7);
        _one(_tLog(address(Y), address(pm), leader, 7), t2, 2, 7);
        _one(_sLog(kXY, address(X), 5, 7), t2, 3, 7);
        assertEq(sys.cbCount(), 1);
    }

    function test_acc_moreLegsThanTheEntryCanTrackIsAmbiguousNotTruncated() public {
        uint256 t = _nextTx();
        for (uint256 i = 0; i < 9; i++) {
            _one(_tLog(address(X), leader, address(pm), 1), t, 10 + i, 7); // nine 1-wei OUT legs: sum 9
        }
        _one(_tLog(address(Y), address(pm), leader, 4), t, 30, 7);
        _one(_sLog(kXY, address(X), 9, 4), t, 31, 7);
        assertEq(sys.cbCount(), 0, "the ninth leg could not be recorded, so the entry refuses to confirm");
        (,,,, bool amb,,,,,) = w.txState(t);
        assertTrue(amb);
    }

    // ------------------------------------------------------------------ build 10: PoolManager counterparty

    function test_pin_aRealSwapAgainstThePoolManagerStillConfirmsAndMirrors() public {
        Vm.Log[] memory logs = _swap(leader, kXY, address(X), 1e18);
        // every leader leg of the real swap is against the PoolManager, so the pinned subscriptions deliver it
        assertEq(_deliver(logs, _nextTx()), 3, "Swap log plus both legs are delivered");
        assertEq(sys.cbCount(), 1);
        (,,,, uint256 sold,,) = _lastCallbackAt(0);
        assertEq(sold, 1e18);
    }

    function test_pin_dustToTheLeaderFromAnArbitrarySenderIsNeverDelivered() public {
        // the network filter: a 1 wei transfer from anyone else to the leader matches no subscription
        Vm.Log[] memory dust = _send(X, trader, leader, 1);
        assertEq(_deliver(dust, _nextTx()), 0, "never delivered, so never billed");
        Vm.Log[] memory dustOut = _send(X, leader, other, 1);
        assertEq(
            _deliver(dustOut, _nextTx()), 0, "and a leader transfer to anyone but the PoolManager is not delivered"
        );
    }

    function test_pin_reactIgnoresATransferWithAnotherCounterpartyEvenIfItIsDelivered() public {
        // the defensive check: bypass the network filter and hand react() the logs directly
        uint256 t = _nextTx();
        _one(_tLog(address(Y), trader, leader, 7), t, 1, 7); // dust IN from a non-PoolManager sender
        _one(_tLog(address(X), leader, other, 5), t, 2, 7); // OUT to a non-PoolManager receiver
        (,, bool hasOut, bool hasIn,,,,,,) = w.txState(t);
        assertFalse(hasOut);
        assertFalse(hasIn);
        // the same transfers with the PoolManager as counterparty are counted
        _one(_tLog(address(Y), address(pm), leader, 7), t, 3, 7);
        _one(_tLog(address(X), leader, address(pm), 5), t, 4, 7);
        (,, hasOut, hasIn,,,,,,) = w.txState(t);
        assertTrue(hasOut);
        assertTrue(hasIn);
        // a transfer from the PoolManager to the leader is an IN leg only, and the leader to the PoolManager an OUT leg only
        uint256 t2 = _nextTx();
        _one(_tLog(address(X), address(pm), address(pm), 5), t2, 1, 7);
        _one(_tLog(address(X), leader, leader, 5), t2, 2, 7);
        (,, hasOut, hasIn,,,,,,) = w.txState(t2);
        assertFalse(hasOut);
        assertFalse(hasIn);
    }

    function test_pin_theCoInclusionPairingNeedsALegAgainstThePoolManager() public {
        // review finding 1: an unrelated payment out of the leader, a third party's real swap of exactly that amount, and a
        // payment to the leader of exactly its output, all in one transaction. With the pin none of those legs counts.
        uint256 t = _nextTx();
        Vm.Log[] memory pay = _send(X, leader, other, 1e18);
        uint256 yBefore = Y.balanceOf(trader);
        Vm.Log[] memory sw = _swap(trader, kXY, address(X), 1e18);
        uint256 got = Y.balanceOf(trader) - yBefore;
        Vm.Log[] memory gift = _send(Y, trader, leader, got);
        uint256 idx;
        for (uint256 i = 0; i < pay.length; i++) {
            if (_isTransfer(pay[i])) _one(pay[i], t, idx++, 7);
        }
        for (uint256 i = 0; i < sw.length; i++) {
            if (sw[i].topics[0] == SWAP_SIG) _one(sw[i], t, idx++, 7);
        }
        for (uint256 i = 0; i < gift.length; i++) {
            if (_isTransfer(gift[i])) _one(gift[i], t, idx++, 7);
        }
        assertEq(sys.cbCount(), 0, "no leg against the PoolManager, so no swap");
    }

    function _isTransfer(Vm.Log memory l) internal pure returns (bool) {
        return l.topics.length == 3 && l.topics[0] == TRANSFER_SIG;
    }
}
