// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";
import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";

import {MoochWatcher} from "../src/MoochWatcher.sol";
import {IMoochVault, PROVENANCE_LEGS} from "../src/interfaces/IMoochVault.sol";
import {AbstractPayer} from "reactive-lib-omni/base/AbstractPayer.sol";
import {MockERC20} from "./utils/MockERC20.sol";
import {MockSystem} from "./utils/MockSystem.sol";
import {TestRouter} from "./utils/TestRouter.sol";
import {V4Fixture} from "./utils/V4Fixture.sol";

/// @dev Drives the legs-only watcher with logs recorded from real transactions on a real Uniswap v4 PoolManager, and with
///      crafted logs for shapes a router does not produce on demand. Only logs that match the watcher's own constructor
///      subscriptions are delivered, as on the Reactive network, so the pool's Swap logs never reach it.
contract MoochWatcherTest is V4Fixture {
    uint256 internal constant ORIGIN = 1301;
    uint256 internal constant DEST = 84532;
    bytes32 internal constant TRANSFER_SIG = keccak256("Transfer(address,address,uint256)");
    bytes32 internal constant SWAP_SIG = keccak256("Swap(bytes32,address,int128,int128,uint160,uint128,int24,uint24)");
    bytes32 internal constant SWAP_DETECTED_SIG = keccak256("SwapDetected(uint256,address,address,uint256,uint256)");
    bytes32 internal constant SKIPPED_SIG = keccak256("Skipped(uint256,uint8)");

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
        w = new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, 650_000, address(this));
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
        mine = _mine(vm.getRecordedLogs());
    }

    function _mine(Vm.Log[] memory all) internal view returns (Vm.Log[] memory mine) {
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

    function _assertSkipped(Vm.Log[] memory ev, uint256 txh, MoochWatcher.SkipReason reason) internal pure {
        assertEq(_count(ev, SKIPPED_SIG), 1, "exactly one Skipped");
        for (uint256 i = 0; i < ev.length; i++) {
            if (ev[i].topics[0] != SKIPPED_SIG) continue;
            assertEq(uint256(ev[i].topics[1]), txh);
            assertEq(uint256(ev[i].topics[2]), uint256(reason));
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

    function _one(address a) internal pure returns (address[] memory r) {
        r = new address[](1);
        r[0] = a;
    }

    /// @dev Crafted leader leg against the PoolManager, for shapes a real router does not produce on demand.
    function _tLog(address token, address from, address to, uint256 amount) internal pure returns (Vm.Log memory l) {
        l.emitter = token;
        l.topics = new bytes32[](3);
        l.topics[0] = TRANSFER_SIG;
        l.topics[1] = bytes32(uint256(uint160(from)));
        l.topics[2] = bytes32(uint256(uint160(to)));
        l.data = abi.encode(amount);
    }

    function _outLeg(address token, uint256 amount) internal view returns (Vm.Log memory) {
        return _tLog(token, leader, address(pm), amount);
    }

    function _inLeg(address token, uint256 amount) internal view returns (Vm.Log memory) {
        return _tLog(token, address(pm), leader, amount);
    }

    /// @dev Deliver one log with a chosen log index and block hash (the harness's `_record` uses block hash 0).
    function _at(Vm.Log memory l, uint256 txHash, uint256 logIndex, uint256 blockHash) internal {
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

    /// @dev Split a recorded leader swap into its two legs with their original log indices.
    struct Parts {
        Vm.Log out_;
        Vm.Log in_;
        uint256 outI;
        uint256 inI;
    }

    function _parts(Vm.Log[] memory logs) internal view returns (Parts memory p) {
        for (uint256 i = 0; i < logs.length; i++) {
            if (!_subscribed(sys, ORIGIN, logs[i])) continue;
            if (address(uint160(uint256(logs[i].topics[1]))) == leader) {
                p.out_ = logs[i];
                p.outI = i;
            } else {
                p.in_ = logs[i];
                p.inI = i;
            }
        }
    }

    // ------------------------------------------------------------------ constructor and access control

    function test_constructor_subscribesOnlyToTheLeadersPinnedLegs() public view {
        // 3 tokens x (OUT + IN), and nothing else: no pool subscription of any kind
        assertEq(sys.subCount(), 6);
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
        for (uint256 i = 0; i < sys.subCount(); i++) {
            MockSystem.Sub memory s = sys.subAt(i);
            assertEq(s.topic0, uint256(TRANSFER_SIG), "every subscription is a Transfer subscription");
            assertTrue(s.contract_ != address(pm), "none is on the PoolManager");
            assertTrue(s.topic1 == uint256(uint160(leader)) || s.topic2 == uint256(uint160(leader)), "always pinned to the leader");
        }
        assertEq(w.TRANSFER_T(), uint256(TRANSFER_SIG));
    }

    function test_constructor_rejectsBadConfig() public {
        address[] memory tokens = new address[](1);
        tokens[0] = address(X);
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        new MoochWatcher(ORIGIN, DEST, address(0), address(pm), tokens, 650_000, address(this));
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(0), tokens, 650_000, address(this));
        vm.expectRevert(MoochWatcher.EmptyTokenList.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), new address[](0), 650_000, address(this));
        vm.expectRevert(MoochWatcher.GasLimitTooLow.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, 649_999, address(this));
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, 650_000, address(this)); // the minimum is accepted
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, 900_000, address(this)); // and so is the maximum
        vm.expectRevert(MoochWatcher.GasLimitTooHigh.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), tokens, 900_001, address(this));
    }

    function test_constructor_rejectsDuplicateTokens() public {
        address[] memory dup = new address[](2);
        dup[0] = address(X);
        dup[1] = address(X);
        vm.expectRevert(MoochWatcher.AlreadyWatched.selector);
        new MoochWatcher(ORIGIN, DEST, leader, address(pm), dup, 650_000, address(this));
    }

    function test_setVault_rejectsAnAddressWithNoCodeButKeepsTheOneTimeSemantics() public {
        MoochWatcher fresh = new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), 650_000, address(this));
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

    function test_setVault_ownerOnlyAndOnce() public {
        MoochWatcher fresh = new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), 650_000, address(this));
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

    // ------------------------------------------------------------------ positive cases: mirrored with the leader's true net amounts

    /// @dev Buy then sell, a send, a receive, LP add, LP remove, an approve, a swap. Exactly the two real swaps and the
    ///      swap after the noise are detected, with the receipt's direction and amounts. Run with -vv for the table.
    function test_actionMix_detectsOnlyRealSwaps() public {
        console2.log("action                      | leader legs (out/in) | watcher conclusion");
        uint256 cbs;

        // 1. a buy-shaped swap X -> Y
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
        console2.log(string.concat("swap X->Y                   | out ", _name(tOut), " in ", _name(tIn), "       | SWAP detected"));

        // 2. a sell-shaped swap Y -> X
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
        console2.log(string.concat("swap Y->X                   | out ", _name(tOut), " in ", _name(tIn), "       | SWAP detected"));

        // 3. plain send of X to another address: one OUT leg, not even delivered (the counterparty is not the PoolManager)
        assertEq(_deliver(_send(X, leader, other, 5e17), _nextTx()), 0);
        // 4. receive Y from another address
        assertEq(_deliver(_send(Y, trader, leader, 5e17), _nextTx()), 0);
        assertEq(sys.cbCount(), cbs, "send and receive are not swaps");

        // 5. LP add (both tokens): two OUT legs of different tokens: ambiguous, reported once, never mirrored
        Vm.Log[] memory e = _lp(kXY, 1e20);
        (,,,, uint256 outs, uint256 ins) = _legs(e);
        assertEq(outs, 2);
        assertEq(ins, 0);
        uint256 txE = _nextTx();
        _assertSkipped(_deliverRecorded(e, txE, false), txE, MoochWatcher.SkipReason.Ambiguous);
        assertEq(sys.cbCount(), cbs, "LP add is not a swap");

        // 6. LP remove (both tokens): two IN legs of different tokens
        Vm.Log[] memory f = _lp(kXY, -1e20);
        (,,,, outs, ins) = _legs(f);
        assertEq(outs, 0);
        assertEq(ins, 2);
        uint256 txF = _nextTx();
        _assertSkipped(_deliverRecorded(f, txF, false), txF, MoochWatcher.SkipReason.Ambiguous);
        assertEq(sys.cbCount(), cbs, "LP remove is not a swap");

        // 7. approve: no Transfer event, nothing is even delivered
        assertEq(_deliver(_approve(X, leader), _nextTx()), 0, "approve is not delivered");

        // 8. another real swap after the noise: still detected
        _deliver(_swap(leader, kXY, address(X), 3e18), _nextTx());
        assertEq(sys.cbCount(), ++cbs, "swap after the noise detected");
        assertEq(cbs, 3);
    }

    function test_multiHopSwap_isMirroredWithTheNetLegs() public {
        // X -> Z -> Y through two pools: the PoolManager nets Z to zero, so the leader's wallet shows one OUT (X) and one
        // IN (Y). Legs-only reports the net exchange of X for Y with the leader's true amounts.
        TestRouter.Hop[] memory h = new TestRouter.Hop[](2);
        h[0] = _hop(kXZ, address(X), 1e18);
        h[1] = TestRouter.Hop(kZY, Currency.unwrap(kZY.currency0) == address(Z), 0);
        Vm.Log[] memory a = _run(leader, h, 0);
        (address tOut, uint256 aOut, address tIn, uint256 aIn, uint256 outs, uint256 ins) = _legs(a);
        assertEq(tOut, address(X));
        assertEq(tIn, address(Y));
        assertEq(outs + ins, 2, "the intermediate token never touches the leader");
        uint256 t = _nextTx();
        _assertSwapDetected(_deliverRecorded(a, t, false), t, tOut, tIn, aOut, aIn);
        (,,, address s, address b, uint256 amtSold, uint256 amtBought) = _lastCallback();
        assertEq(s, address(X));
        assertEq(b, address(Y));
        assertEq(amtSold, aOut);
        assertEq(amtBought, aIn);
    }

    function test_feeBearingSwap_isMirroredWithWhatTheLeaderActuallyPaidAndReceived() public {
        // A router fee makes the leader's OUT leg a hair larger than the pool's own paid amount. There is no Swap log to
        // disagree with: the amounts are exactly the legs.
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 1_000_100_000_000_000_000), t, 1, 7);
        _at(_inLeg(address(Y), 996_000_000_000_000_000), t, 2, 7);
        assertEq(sys.cbCount(), 1);
        (,,, address s, address b, uint256 amtSold, uint256 amtBought) = _lastCallback();
        assertEq(s, address(X));
        assertEq(b, address(Y));
        assertEq(amtSold, 1_000_100_000_000_000_000);
        assertEq(amtBought, 996_000_000_000_000_000);
    }

    function test_callbackRequest_carriesDestinationGasProvenanceAndReactivePlaceholder() public {
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx());
        MockSystem.Cb memory c = sys.cbAt(0);
        assertEq(c.chainId, DEST);
        assertEq(c.recipient, vaultAddr);
        assertEq(c.gasLimit, 650_000);
        assertEq(w.MIN_CALLBACK_GAS(), 650_000, "the vault gas test assumes this minimum");
        assertGe(c.gasLimit, w.MIN_CALLBACK_GAS());
        assertLe(c.gasLimit, w.MAX_CALLBACK_GAS());
        (address reactive,,,,,,) = _lastCallback();
        assertEq(reactive, address(0), "first argument is the placeholder the system overwrites");
        assertEq(_lastProvenance(), PROVENANCE_LEGS, "the watcher sends the legs-only provenance");
        assertEq(PROVENANCE_LEGS, 2, "1 was the retired Swap-log value and 0 is reserved for unspecified");
    }

    function test_detection_isIndependentOfDeliveryOrder() public {
        // the PoolManager settles before it takes on some routers and after it on others: both orders confirm
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        _deliver(a, _nextTx(), true); // IN leg before OUT leg
        assertEq(sys.cbCount(), 1, "reverse order");
        Vm.Log[] memory b = _swap(leader, kXY, address(Y), 1e18);
        _deliver(b, _nextTx(), false);
        assertEq(sys.cbCount(), 2, "forward order");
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

    // ------------------------------------------------------------------ skip cases: anything that is not one unambiguous pair

    function test_twoSwapsOfTheSamePairInOneUnlock_areNettedIntoOnePair() public {
        // Two real swaps of the same pair in one unlock: the PoolManager nets them to one settle and one take, so the
        // leader's wallet shows one OUT and one IN, and the net is mirrored as one exchange (never as a sum of logs).
        TestRouter.Hop[] memory h = new TestRouter.Hop[](2);
        h[0] = _hop(kXY, address(X), 1e18);
        h[1] = _hop(kXY, address(X), 2e18);
        Vm.Log[] memory a = _run(leader, h, 0);
        (, uint256 aOut,, uint256 aIn, uint256 outs, uint256 ins) = _legs(a);
        assertEq(outs, 1, "netted to a single settle");
        assertEq(ins, 1, "and a single take");
        _deliver(a, _nextTx());
        assertEq(sys.cbCount(), 1);
        (,,,,, uint256 amtSold, uint256 amtBought) = _lastCallback();
        assertEq(amtSold, aOut);
        assertEq(amtBought, aIn);
        assertEq(amtSold, 3e18);
    }

    function test_moreThanOneLogOnASide_isAmbiguousEvenIfTheSumWouldBeClean() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 5), t, 1, 7);
        _at(_outLeg(address(X), 5), t, 2, 7); // a second OUT log of the same token at another index
        _at(_inLeg(address(Y), 7), t, 3, 7);
        assertEq(sys.cbCount(), 0, "two OUT logs: nothing is mirrored, not even their sum");
        (,,,, bool amb,,,,) = w.txState(t);
        assertTrue(amb);

        uint256 t2 = _nextTx();
        _at(_inLeg(address(Y), 3), t2, 1, 7);
        _at(_inLeg(address(Y), 4), t2, 2, 7);
        _at(_outLeg(address(X), 5), t2, 3, 7);
        assertEq(sys.cbCount(), 0, "two IN logs before the pair completes: nothing is mirrored");
    }

    function test_partialFillWithARefund_refundSeenBeforeThePairIsAmbiguous() public {
        // OUT X 10, IN X 2 (the refund of unused input), IN Y 7: the same token on both sides.
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 10), t, 1, 7);
        _at(_inLeg(address(X), 2), t, 2, 7);
        _at(_inLeg(address(Y), 7), t, 3, 7);
        assertEq(sys.cbCount(), 0, "the refund makes X appear on both sides: skipped");
        (,,,, bool amb,,,,) = w.txState(t);
        assertTrue(amb);
    }

    function test_partialFillWithARefund_refundAfterThePairHasCompletedIsAKnownResidual() public {
        // There is no end-of-transaction signal: the first complete pair confirms, and a refund arriving after it is
        // ignored. The mirror carries the first pair's amounts (the input is overstated by the refund). Pinned here so the
        // behaviour is a documented limit, not a surprise.
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 10), t, 1, 7);
        _at(_inLeg(address(Y), 7), t, 2, 7);
        assertEq(sys.cbCount(), 1);
        _at(_inLeg(address(X), 2), t, 3, 7);
        assertEq(sys.cbCount(), 1, "the late refund changes nothing");
        (uint256 sold, uint256 bought) = _cbAmounts(0);
        assertEq(sold, 10);
        assertEq(bought, 7);
    }

    function test_sameTokenOnBothSides_isNotAnExchange() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 5), t, 1, 7);
        _at(_inLeg(address(X), 3), t, 2, 7);
        assertEq(sys.cbCount(), 0);
        (,,,, bool amb,,,,) = w.txState(t);
        assertTrue(amb);
    }

    function test_twoDistinctTokensOnASide_isAmbiguous() public {
        // two independent real swaps in one transaction that sell different tokens (X for Y and Z for Y)
        TestRouter.Hop[] memory h = new TestRouter.Hop[](2);
        h[0] = _hop(kXY, address(X), 1e18);
        h[1] = _hop(kZY, address(Z), 1e15);
        Vm.Log[] memory both = _run(leader, h, 0);
        uint256 t = _nextTx();
        Vm.Log[] memory ev = _deliverRecorded(both, t, false);
        assertEq(sys.cbCount(), 0, "two distinct OUT tokens: rejected rather than guessed");
        _assertSkipped(ev, t, MoochWatcher.SkipReason.Ambiguous);
    }

    function test_nativeEthLeg_formsNoPairAndIsSilent() public {
        TestRouter.Hop[] memory h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kNat, true, 1e17); // native ETH in, Y out
        Vm.Log[] memory a = _run(leader, h, 1e17);
        (,, address tIn,, uint256 outs, uint256 ins) = _legs(a);
        assertEq(tIn, address(Y));
        assertEq(outs, 0, "the native leg has no ERC20 Transfer");
        assertEq(ins, 1);
        Vm.Log[] memory ev = _deliverRecorded(a, _nextTx(), false);
        assertEq(ev.length, 0, "one lone leg: no event, no callback");
        assertEq(sys.cbCount(), 0);

        Vm.Log[] memory b = _run(leader, _natSell(), 0); // Y in, native ETH out
        assertEq(_deliverRecorded(b, _nextTx(), true).length, 0);
        assertEq(sys.cbCount(), 0);
    }

    function _natSell() internal view returns (TestRouter.Hop[] memory h) {
        h = new TestRouter.Hop[](1);
        h[0] = TestRouter.Hop(kNat, false, 1e17);
    }

    function test_swapIntoAnUnfollowedToken_leavesOneLegAndIsSilent() public {
        Vm.Log[] memory a = _swap(leader, kXQ, address(X), 1e18); // X -> Q, and Q is not followed
        Vm.Log[] memory ev = _deliverRecorded(a, _nextTx(), false);
        assertEq(ev.length, 0);
        assertEq(sys.cbCount(), 0, "not mirrored");
    }

    function test_ambiguityIsReportedOnce() public {
        uint256 t = _nextTx();
        vm.recordLogs();
        _at(_outLeg(address(X), 5), t, 1, 7);
        _at(_outLeg(address(Z), 5), t, 2, 7); // a second token: ambiguous, reported here
        _at(_inLeg(address(Y), 7), t, 3, 7); // further legs add nothing
        _at(_outLeg(address(X), 1), t, 4, 7);
        Vm.Log[] memory ev = _mine(vm.getRecordedLogs());
        _assertSkipped(ev, t, MoochWatcher.SkipReason.Ambiguous);
        assertEq(sys.cbCount(), 0);
    }

    function test_unrelatedPaymentsAroundARealSwap_neverFormALeg() public {
        // an unrelated payment out of the leader, a third party's real swap, and a payment to the leader, in one
        // transaction: none of the leader's legs runs against the PoolManager, so nothing is delivered or counted
        uint256 t = _nextTx();
        Vm.Log[] memory pay = _send(X, leader, other, 1e18);
        uint256 yBefore = Y.balanceOf(trader);
        Vm.Log[] memory sw = _swap(trader, kXY, address(X), 1e18);
        uint256 got = Y.balanceOf(trader) - yBefore;
        Vm.Log[] memory gift = _send(Y, trader, leader, got);
        assertEq(_deliver(pay, t), 0);
        assertEq(_deliver(sw, t), 0, "a stranger's swap is never delivered: there is no pool subscription");
        assertEq(_deliver(gift, t), 0);
        assertEq(sys.cbCount(), 0);
    }

    function test_aStrangersGiftToTheLeader_isOnlyAnInLegAndFormsNoPair() public {
        // anyone can swap with the leader as the output recipient: that is an IN leg in the stranger's own transaction
        uint256 t = _nextTx();
        _at(_inLeg(address(Y), 7), t, 1, 7);
        assertEq(sys.cbCount(), 0, "a lone IN leg is never a swap");
    }

    function test_aPoolSwapLogHandedToReact_isIgnored() public {
        // there is no pool subscription, but even a Swap log forced into react() must do nothing
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 t = _nextTx();
        for (uint256 i = 0; i < a.length; i++) {
            if (a[i].topics.length > 0 && a[i].topics[0] == SWAP_SIG) {
                vm.prank(SYSTEM);
                w.react(_record(a[i], ORIGIN, t, i));
            }
        }
        (,, bool hasOut, bool hasIn,,,,,) = w.txState(t);
        assertFalse(hasOut);
        assertFalse(hasIn);
        assertEq(sys.cbCount(), 0);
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
        (,, bool hasOut,,,,,,) = w.txState(100);
        assertFalse(hasOut);
        (,, hasOut,,,,,,) = w.txState(101);
        assertFalse(hasOut);
        assertEq(sys.cbCount(), 0);
    }

    function test_noVault_noCallback() public {
        MoochWatcher fresh =
            new MoochWatcher(ORIGIN, DEST, leader, address(pm), _two(address(X), address(Y)), 650_000, address(this));
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 before = sys.cbCount();
        uint256 t = _nextTx();
        for (uint256 i = 0; i < a.length; i++) {
            if (a[i].topics.length > 0 && a[i].topics[0] == TRANSFER_SIG) {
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

    // ------------------------------------------------------------------ lifecycle

    function test_lifecycle_viewsListWhatIsSubscribed() public view {
        address[] memory t = w.watchedTokens();
        assertEq(t.length, 3);
        assertEq(t[0], address(X));
    }

    function test_addToken_subscribesAndStartsDelivering() public {
        // Q is not followed: the X to Q swap delivers only the X leg
        Vm.Log[] memory before_ = _swap(leader, kXQ, address(X), 1e18);
        assertEq(_deliver(before_, _nextTx()), 1, "the X leg only");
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
        assertEq(_deliver(after_, _nextTx()), 2, "now the Q leg is delivered too");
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
        assertEq(_deliver(a, _nextTx()), 1, "the Z leg is no longer delivered");
        assertEq(sys.cbCount(), 0);
        // the other tokens are untouched and a swap still works
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx());
        assertEq(sys.cbCount(), 1);
    }

    function test_dynamicLists_validateAndAreOwnerOnly() public {
        vm.expectRevert(MoochWatcher.AlreadyWatched.selector);
        w.addToken(address(X));
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        w.addToken(address(0));
        vm.expectRevert(MoochWatcher.NotWatched.selector);
        w.removeToken(address(Q));

        vm.startPrank(other);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.addToken(address(Q));
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.removeToken(address(X));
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

    function test_pause_stopsCallbacksReportsTheSkipAndNeverReplays() public {
        w.pause();
        assertTrue(w.paused());
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        uint256 t = _nextTx();
        Vm.Log[] memory ev = _deliverRecorded(a, t, false);
        _assertSkipped(ev, t, MoochWatcher.SkipReason.Paused);
        assertEq(_count(ev, SWAP_DETECTED_SIG), 0);
        assertEq(sys.cbCount(), 0, "no callback while paused");

        w.unpause();
        assertFalse(w.paused());
        _deliver(a, t); // the stale swap is not replayed (it was marked done)
        assertEq(sys.cbCount(), 0, "a swap confirmed while paused is never mirrored later");
        vm.roll(block.number + 1); // later origin blocks are above the pause floor
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx());
        assertEq(sys.cbCount(), 1, "new swaps are mirrored again");
    }

    function test_pause_aReInclusionOfADroppedSwapAboveTheFloorIsStillNeverMirrored() public {
        w.pause();
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        _at(p.in_, t, p.inI, 7); // confirmed while paused: dropped and marked done
        assertEq(sys.cbCount(), 0);
        w.unpause();
        // the same transaction re-included in a LATER block (above the pause floor) at new log indices and a new block hash:
        // a done entry is never reopened, so the dropped swap is not mirrored after the unpause
        vm.roll(block.number + 5);
        _at(p.out_, t, p.outI + 100, 9);
        _at(p.in_, t, p.inI + 100, 9);
        assertEq(sys.cbCount(), 0, "a swap dropped while paused stays dropped");
    }

    function test_confirmation_aTokenRemovedWhileAnEntryIsHalfBuiltCannotCompleteAPair() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(Z), 5), t, 1, 7); // the OUT leg of Z arrives while Z is followed
        w.removeToken(address(Z)); // the owner stops following Z
        _at(_inLeg(address(Y), 7), t, 2, 7); // the IN leg of Y completes the pair
        assertEq(sys.cbCount(), 0, "a pair involving a token no longer followed is not mirrored");
        // the IN token removed instead: the IN leg arrives first, the owner removes it, then the OUT leg completes the pair
        uint256 t3 = _nextTx();
        _at(_inLeg(address(Y), 7), t3, 1, 7);
        w.removeToken(address(Y));
        _at(_outLeg(address(X), 5), t3, 2, 7);
        assertEq(sys.cbCount(), 0, "the same when the removed token is the IN token");
        w.addToken(address(Y));
        // control: the same sequence with both tokens still followed does confirm
        uint256 t2 = _nextTx();
        _at(_outLeg(address(X), 5), t2, 1, 7);
        _at(_inLeg(address(Y), 7), t2, 2, 7);
        assertEq(sys.cbCount(), 1);
    }

    function test_retire_removesEverySubscriptionAndIsIrreversible() public {
        uint256 subs = sys.subCount();
        assertEq(subs, 6);
        w.retire();
        assertTrue(w.retired());
        assertTrue(w.paused());
        assertEq(sys.subCount(), 0, "every stored subscription is gone");
        assertEq(sys.unsubCount(), 6);
        assertEq(w.watchedTokens().length, 0);
        assertFalse(w.watched(address(X)));
        // nothing can be delivered any more
        assertEq(_deliver(_swap(leader, kXY, address(X), 1e18), _nextTx()), 0);

        vm.expectRevert(MoochWatcher.Retired.selector);
        w.retire();
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.unpause();
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.addToken(address(Q));
        vm.expectRevert(MoochWatcher.Retired.selector);
        w.removeToken(address(X));
    }

    function test_retire_evenIfLogsStillArrive_noCallbackIsRequested() public {
        Vm.Log[] memory a = _swap(leader, kXY, address(X), 1e18);
        w.retire();
        // a log already in flight when the subscriptions were removed: delivered by hand
        uint256 t = _nextTx();
        for (uint256 i = 0; i < a.length; i++) {
            if (a[i].topics.length == 0 || a[i].topics[0] != TRANSFER_SIG) continue;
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

    // ------------------------------------------------------------------ the bounded accumulation table and its dedup

    function test_acc_aPlainDuplicateLegDoesNotDoubleTheAmount() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        _at(p.out_, t, p.outI, 7); // the same log again: same index, ignored
        _at(p.in_, t, p.inI, 7);
        _at(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 1e18);
    }

    function test_acc_theSameLogAtAnotherIndexIsAGenuineSecondLeg() public {
        // A second transfer is a second leg: the transaction is ambiguous and nothing is mirrored.
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        _at(p.out_, t, p.outI + 400, 7);
        _at(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 0);
    }

    function test_acc_aReorgReInclusionResetsInsteadOfDoubling() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        // first inclusion (block hash 7): the OUT leg arrives...
        _at(p.out_, t, p.outI, 7);
        // ...then the transaction is re-included in another block (hash 8), at different log indices
        _at(p.out_, t, p.outI + 500, 8);
        assertEq(sys.cbCount(), 0, "a leg of the superseded block does not combine with the new one");
        (,,,, bool amb,,,,) = w.txState(t);
        assertFalse(amb, "and does not make the new inclusion ambiguous either");
        _at(p.in_, t, p.inI + 500, 8);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 1e18, "single amount, not doubled");
    }

    function test_acc_partialStateOfTheSupersededBlockIsDiscarded() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        _at(p.in_, t, p.inI + 500, 8); // only the IN leg arrives from the new block
        assertEq(sys.cbCount(), 0, "the OUT leg of the old block is gone");
    }

    function test_acc_anAmbiguousEntryIsClearedByAReorgReInclusion() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 5), t, 1, 7);
        _at(_outLeg(address(Z), 5), t, 2, 7); // ambiguous in block 7
        (,,,, bool amb,,,,) = w.txState(t);
        assertTrue(amb);
        // re-included in block 8 as a clean pair: a fresh start
        _at(_outLeg(address(X), 5), t, 1, 8);
        _at(_inLeg(address(Y), 7), t, 2, 8);
        assertEq(sys.cbCount(), 1, "the superseded block's ambiguity does not poison the new inclusion");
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
        uint256 gOut = _reactGas(p.out_, t, p.outI, 7);
        uint256 gIn = _reactGas(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 1);
        uint256 late = _reactGas(p.out_, t, p.outI, 7);
        emit log_named_uint("first OUT leg, gas", gOut);
        emit log_named_uint("completing IN leg and callback request, gas", gIn);
        emit log_named_uint("late duplicate on a completed entry, gas", late);
        assertLt(late, gOut, "ignoring a completed entry is cheaper than counting a leg");
        assertLt(late, 45_000);
        // even the same transaction with a different block hash and index does not reopen a completed entry
        assertEq(_reactGas(p.out_, t, p.outI + 900, 9) < gOut, true);
        assertEq(sys.cbCount(), 1);
    }

    function test_acc_aLateLegAfterConfirmationIsIgnored() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 5), t, 1, 7);
        _at(_inLeg(address(Y), 7), t, 2, 7);
        assertEq(sys.cbCount(), 1);
        _at(_outLeg(address(Z), 9), t, 3, 7); // a second pair's leg: ignored, not ambiguous, not a second callback
        _at(_inLeg(address(Q), 9), t, 4, 7);
        assertEq(sys.cbCount(), 1);
        (uint256 sold, uint256 bought) = _cbAmounts(0);
        assertEq(sold, 5);
        assertEq(bought, 7);
    }

    function test_acc_aCollisionOverwritesTheOlderEntryAndTheSurvivorConfirms() public {
        uint256 slots = w.TABLE_SIZE();
        Parts memory a = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 tA = _nextTx();
        uint256 tB = tA + slots; // maps to the same slot
        assertEq(tA % slots, tB % slots);
        // A is partly built...
        _at(a.out_, tA, a.outI, 7);
        // ...B arrives completely and takes the slot
        Parts memory b = _parts(_swap(leader, kXZ, address(X), 2e18));
        _at(b.out_, tB, b.outI, 9);
        _at(b.in_, tB, b.inI, 9);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 2e18, "the surviving entry confirmed with its own amounts");
        // A's remaining leg finds the slot owned by someone else, claims it, and cannot complete without its lost part
        _at(a.in_, tA, a.inI, 7);
        assertEq(sys.cbCount(), 1, "the evicted transaction does not confirm");
        (address tokenOut,, bool hasOut, bool hasIn,,,,,) = w.txState(tA);
        assertFalse(hasOut);
        assertTrue(hasIn);
        assertEq(tokenOut, address(0));
        // and B's state is gone from the table, as it was overwritten in place
        (,, bool bOut,,,,,,) = w.txState(tB);
        assertFalse(bOut);
    }

    function test_acc_bothArrivalOrdersConfirmOnceWithTheSameAmounts() public {
        for (uint256 k = 0; k < 2; k++) {
            Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
            uint256 t = _nextTx();
            if (k == 0) {
                _at(p.out_, t, p.outI, 7);
                _at(p.in_, t, p.inI, 7);
            } else {
                _at(p.in_, t, p.inI, 7);
                _at(p.out_, t, p.outI, 7);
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
        _at(a.out_, tA, a.outI, 7);
        _at(b.in_, tB, b.inI, 9);
        _at(b.out_, tB, b.outI, 9);
        _at(a.in_, tA, a.inI, 7);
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
        _at(p.out_, t, p.outI, 7);
        _at(p.in_, t, p.inI, 7); // confirmed while paused: dropped
        assertEq(sys.cbCount(), cbs);
        uint256 high = block.number;
        assertEq(w.pausedHighBlock(), high);
        w.unpause();
        assertEq(w.pauseFloor(), high);

        // the same swap re-delivered under a new transaction hash and block hash, but from a block at or below the floor
        Parts memory q = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t2 = _nextTx();
        _at(q.out_, t2, q.outI, 11);
        _at(q.in_, t2, q.inI, 11);
        assertEq(sys.cbCount(), cbs, "ignored: the block is at or below the pause floor");

        // a block above the floor is processed normally
        vm.roll(block.number + 1);
        Parts memory r = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t3 = _nextTx();
        _at(r.out_, t3, r.outI, 12);
        _at(r.in_, t3, r.inI, 12);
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

    function test_acc_aCompletedEntryIsNotReopenedByAReInclusionOfTheWholeTransaction() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        _at(p.in_, t, p.inI, 7);
        assertEq(sys.cbCount(), 1);
        // the whole transaction again, in another block: a second callback would only be rejected by the vault as a duplicate
        _at(p.out_, t, p.outI + 300, 9);
        _at(p.in_, t, p.inI + 300, 9);
        assertEq(sys.cbCount(), 1);
    }

    function test_acc_aReInclusionAtTheSameLogIndicesStartsFresh() public {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        // re-included in another block at the very same positions: the old block's indices must not shadow the new ones
        _at(p.out_, t, p.outI, 8);
        _at(p.in_, t, p.inI, 8);
        assertEq(sys.cbCount(), 1);
        (uint256 sold,) = _cbAmounts(0);
        assertEq(sold, 1e18);
    }

    function test_acc_moreLegsThanTheEntryCanTrackIsAmbiguousNotTruncated() public {
        uint256 t = _nextTx();
        for (uint256 i = 0; i < 9; i++) {
            _at(_outLeg(address(X), 1), t, 10 + i, 7); // nine 1-wei OUT legs
        }
        _at(_inLeg(address(Y), 4), t, 30, 7);
        assertEq(sys.cbCount(), 0, "many legs: the entry refuses to confirm");
        (,,,, bool amb,,,,) = w.txState(t);
        assertTrue(amb);
    }

    function test_acc_aLogIndexBeyondThirtyTwoBitsIsAmbiguous() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 5), t, uint256(type(uint32).max) + 1, 7);
        _at(_inLeg(address(Y), 7), t, 1, 7);
        assertEq(sys.cbCount(), 0);
        (,,,, bool amb,,,,) = w.txState(t);
        assertTrue(amb);
    }

    // ------------------------------------------------------------------ the PoolManager counterparty pin

    function test_pin_aRealSwapAgainstThePoolManagerStillConfirmsAndMirrors() public {
        Vm.Log[] memory logs = _swap(leader, kXY, address(X), 1e18);
        // every leader leg of the real swap is against the PoolManager, so the pinned subscriptions deliver it
        assertEq(_deliver(logs, _nextTx()), 2, "both legs are delivered and nothing else");
        assertEq(sys.cbCount(), 1);
        (,,,, uint256 sold,,) = _lastCallbackAt(0);
        assertEq(sold, 1e18);
    }

    function test_pin_dustToTheLeaderFromAnArbitrarySenderIsNeverDelivered() public {
        // the network filter: a 1 wei transfer from anyone else to the leader matches no subscription
        assertEq(_deliver(_send(X, trader, leader, 1), _nextTx()), 0, "never delivered, so never billed");
        assertEq(
            _deliver(_send(X, leader, other, 1), _nextTx()),
            0,
            "and a leader transfer to anyone but the PoolManager is not delivered"
        );
    }

    function test_pin_reactIgnoresATransferWithAnotherCounterpartyEvenIfItIsDelivered() public {
        // the defensive check: bypass the network filter and hand react() the logs directly
        uint256 t = _nextTx();
        _at(_tLog(address(Y), trader, leader, 7), t, 1, 7); // dust IN from a non-PoolManager sender
        _at(_tLog(address(X), leader, other, 5), t, 2, 7); // OUT to a non-PoolManager receiver
        (,, bool hasOut, bool hasIn,,,,,) = w.txState(t);
        assertFalse(hasOut);
        assertFalse(hasIn);
        // the same transfers with the PoolManager as counterparty are counted
        _at(_inLeg(address(Y), 7), t, 3, 7);
        _at(_outLeg(address(X), 5), t, 4, 7);
        (,, hasOut, hasIn,,,,,) = w.txState(t);
        assertTrue(hasOut);
        assertTrue(hasIn);
        // a transfer from the PoolManager to itself, and from the leader to itself, are neither leg
        uint256 t2 = _nextTx();
        _at(_tLog(address(X), address(pm), address(pm), 5), t2, 1, 7);
        _at(_tLog(address(X), leader, leader, 5), t2, 2, 7);
        (,, hasOut, hasIn,,,,,) = w.txState(t2);
        assertFalse(hasOut);
        assertFalse(hasIn);
    }

    function test_pin_zeroAndOversizedAmountsAreIgnored() public {
        uint256 t = _nextTx();
        _at(_outLeg(address(X), 0), t, 1, 7);
        _at(_inLeg(address(Y), uint256(type(uint128).max) + 1), t, 2, 7);
        (,, bool hasOut, bool hasIn,,,,,) = w.txState(t);
        assertFalse(hasOut);
        assertFalse(hasIn);
    }

    // ------------------------------------------------------------------ watcher pass: two-step ownership

    bytes32 internal constant RESERVE_LOW_SIG = keccak256("ReserveLow(uint8,uint256,uint256)");

    function _ownedBy(address who) internal returns (MoochWatcher x) {
        x = new MoochWatcher(ORIGIN, DEST, leader, address(pm), _one(address(X)), 650_000, who);
    }

    /// @dev Every owner-only entry point, tried by `who`: all must refuse.
    function _assertNoOwnerPowers(address who) internal {
        bytes[10] memory calls = [
            abi.encodeCall(w.setVault, (vaultAddr)),
            abi.encodeCall(w.addToken, (address(Q))),
            abi.encodeCall(w.removeToken, (address(X))),
            abi.encodeCall(w.pause, ()),
            abi.encodeCall(w.unpause, ()),
            abi.encodeCall(w.retire, ()),
            abi.encodeCall(w.withdrawReserve, (0)),
            abi.encodeCall(w.transferOwnership, (who)),
            abi.encodeCall(w.cancelOwnershipTransfer, ()),
            abi.encodeCall(w.setReserveThresholds, (1, 0))
        ];
        for (uint256 i = 0; i < calls.length; i++) {
            vm.prank(who);
            (bool ok, bytes memory ret) = address(w).call(calls[i]);
            assertFalse(ok, "an owner-only call succeeded for a non-owner");
            assertEq(bytes4(ret), MoochWatcher.NotOwner.selector);
        }
    }

    function test_owner_isTheExplicitArgumentNotTheDeployer() public {
        vm.expectEmit(false, false, false, false);
        emit MoochWatcher.OwnershipTransferred(address(0), other);
        MoochWatcher x = _ownedBy(other);
        assertEq(x.OWNER(), other);
        assertEq(x.pendingOwner(), address(0));
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        x.setVault(vaultAddr); // the deployer has no powers
        vm.prank(other);
        x.setVault(vaultAddr);
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        _ownedBy(address(0));
    }

    function test_owner_theGetterNameTheDeployScriptReadsIsKept() public view {
        (bool ok, bytes memory ret) = address(w).staticcall(abi.encodeWithSignature("OWNER()"));
        assertTrue(ok);
        assertEq(abi.decode(ret, (address)), address(this));
        assertEq(w.VERSION(), 2);
    }

    function test_owner_aProposalChangesNothingUntilAccepted() public {
        vm.expectEmit(address(w));
        emit MoochWatcher.OwnershipTransferStarted(address(this), other);
        w.transferOwnership(other);
        assertEq(w.OWNER(), address(this));
        assertEq(w.pendingOwner(), other);
        _assertNoOwnerPowers(other);
        w.pause(); // the current owner keeps every power while a proposal is pending
    }

    function test_owner_acceptMovesEveryPower_andTheReserveGoesToTheNewOwner() public {
        w.transferOwnership(other);
        vm.expectEmit(address(w));
        emit MoochWatcher.OwnershipTransferred(address(this), other);
        vm.prank(other);
        w.acceptOwnership();
        assertEq(w.OWNER(), other);
        assertEq(w.pendingOwner(), address(0));
        _assertNoOwnerPowers(address(this));
        vm.deal(address(w), 5 ether);
        vm.expectEmit(address(w));
        emit MoochWatcher.ReserveWithdrawn(other, 2 ether);
        vm.prank(other);
        w.withdrawReserve(2 ether);
        assertEq(other.balance, 2 ether);
        vm.prank(other);
        w.pause();
        vm.prank(other);
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership(); // only once
    }

    function test_owner_onlyThePendingAccountCanAccept() public {
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership(); // nothing pending, the owner included
        vm.prank(address(0xA11CE));
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership();
        w.transferOwnership(other);
        vm.prank(address(0xA11CE));
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership();
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership();
    }

    function test_owner_cancelWithdrawsTheProposal() public {
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.cancelOwnershipTransfer(); // nothing to cancel
        w.transferOwnership(other);
        vm.prank(other);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.cancelOwnershipTransfer();
        vm.expectEmit(address(w));
        emit MoochWatcher.OwnershipTransferCancelled(address(this), other);
        w.cancelOwnershipTransfer();
        assertEq(w.pendingOwner(), address(0));
        vm.prank(other);
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership();
        assertEq(w.OWNER(), address(this));
    }

    function test_owner_aNewProposalReplacesTheOldOne_andZeroIsRejected() public {
        vm.expectRevert(MoochWatcher.ZeroAddress.selector);
        w.transferOwnership(address(0));
        w.transferOwnership(other);
        w.transferOwnership(trader);
        vm.prank(other);
        vm.expectRevert(MoochWatcher.NotPendingOwner.selector);
        w.acceptOwnership();
        vm.prank(trader);
        w.acceptOwnership();
        assertEq(w.OWNER(), trader);
    }

    function test_owner_aRetiredWatcherCanStillChangeHandsAndReturnItsReserve() public {
        w.retire();
        w.transferOwnership(other);
        vm.startPrank(other);
        w.acceptOwnership();
        vm.deal(address(w), 1 ether);
        w.withdrawReserve(1 ether);
        vm.stopPrank();
        assertEq(other.balance, 1 ether);
    }

    function test_owner_detectionIsUnaffectedByAHandover() public {
        w.transferOwnership(other);
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx());
        vm.prank(other);
        w.acceptOwnership();
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx());
        assertEq(sys.cbCount(), 2);
    }

    // ------------------------------------------------------------------ watcher pass: reserve signal

    /// @dev The `ReserveLow` events in `all`: how many, and the last one's tier, balance and threshold.
    function _reserveEvents(Vm.Log[] memory all)
        internal
        view
        returns (uint256 n, uint256 level, uint256 bal, uint256 threshold)
    {
        for (uint256 i = 0; i < all.length; i++) {
            if (all[i].emitter == address(w) && all[i].topics[0] == RESERVE_LOW_SIG) {
                n++;
                level = uint256(all[i].topics[1]);
                (bal, threshold) = abi.decode(all[i].data, (uint256, uint256));
            }
        }
    }

    /// @dev One reaction with `bal` in the watcher (a log it ignores, so only the observation happens).
    function _reactWith(uint256 bal) internal returns (uint256 n, uint256 level) {
        vm.deal(address(w), bal);
        IReactive.LogRecord memory r;
        r.chainId = ORIGIN + 1;
        vm.recordLogs();
        vm.prank(SYSTEM);
        w.react(r);
        (n, level,,) = _reserveEvents(vm.getRecordedLogs());
    }

    function _thresholds(uint96 low, uint96 critical) internal returns (uint256 n, uint256 level) {
        vm.recordLogs();
        w.setReserveThresholds(low, critical);
        (n, level,,) = _reserveEvents(vm.getRecordedLogs());
    }

    function _signalled() internal view returns (uint256) {
        return uint256(w.reserveSignalled());
    }

    function _expect(uint256 bal, uint256 events, uint256 level) internal {
        (uint256 n, uint256 lv) = _reactWith(bal);
        assertEq(n, events, "events at this balance");
        if (events != 0) assertEq(lv, level, "tier signalled");
    }

    function test_reserve_isOffByDefault() public {
        assertEq(w.reserveLowThreshold(), 0);
        assertEq(w.reserveCriticalThreshold(), 0);
        _expect(0, 0, 0);
        assertEq(_signalled(), 0);
    }

    function test_reserve_thresholdsAreOwnerOnlyValidatedAndAnnounced() public {
        vm.prank(other);
        vm.expectRevert(MoochWatcher.NotOwner.selector);
        w.setReserveThresholds(10, 5);
        vm.expectRevert(MoochWatcher.InvalidThresholds.selector);
        w.setReserveThresholds(10, 11);
        vm.expectRevert(MoochWatcher.InvalidThresholds.selector);
        w.setReserveThresholds(0, 1); // a critical tier without a low one
        vm.deal(address(w), 100);
        vm.expectEmit(address(w));
        emit MoochWatcher.ReserveThresholdsSet(10, 5);
        w.setReserveThresholds(10, 5);
        assertEq(w.reserveLowThreshold(), 10);
        assertEq(w.reserveCriticalThreshold(), 5);
    }

    function test_reserve_oneEventPerDownwardCrossing_andATopUpReArms() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        _expect(100, 0, 0);
        _expect(49, 1, 1); // Low
        _expect(49, 0, 0);
        _expect(21, 0, 0); // still Low
        _expect(19, 1, 2); // Critical
        _expect(1, 0, 0);
        _expect(0, 0, 0);
        _expect(100, 0, 0); // topped up: silent
        assertEq(_signalled(), 0);
        _expect(49, 1, 1); // and both tiers are armed again
        _expect(19, 1, 2);
    }

    function test_reserve_theEventCarriesTheTierBalanceAndThatTiersThreshold() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        vm.deal(address(w), 30);
        IReactive.LogRecord memory r;
        vm.expectEmit(address(w));
        emit MoochWatcher.ReserveLow(MoochWatcher.ReserveLevel.Low, 30, 50);
        vm.prank(SYSTEM);
        w.react(r);
        vm.deal(address(w), 7);
        vm.expectEmit(address(w));
        emit MoochWatcher.ReserveLow(MoochWatcher.ReserveLevel.Critical, 7, 20);
        vm.prank(SYSTEM);
        w.react(r);
    }

    function test_reserve_fallingThroughBothTiersAtOnceIsOneCriticalEvent() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        _expect(5, 1, 2);
        _expect(5, 0, 0);
    }

    function test_reserve_aPartialTopUpFromCriticalReArmsOnlyTheCriticalTier() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        _expect(5, 1, 2);
        _expect(30, 0, 0); // back to Low: no event, the low tier was already passed
        assertEq(_signalled(), 1);
        _expect(40, 0, 0);
        _expect(5, 1, 2); // Critical again
    }

    function test_reserve_atAThresholdIsNotBelowIt() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        _expect(50, 0, 0);
        _expect(49, 1, 1);
        _expect(20, 0, 0);
        _expect(19, 1, 2);
        _expect(20, 0, 0);
        assertEq(_signalled(), 1, "at the critical threshold is Low");
        _expect(50, 0, 0);
        assertEq(_signalled(), 0, "at the low threshold is Ok");
    }

    function test_reserve_eitherTierAlone() public {
        vm.deal(address(w), 100);
        _thresholds(50, 0);
        _expect(0, 1, 1); // no critical tier
        _thresholds(0, 0);
        _expect(0, 0, 0);
        vm.deal(address(w), 100);
        _thresholds(50, 50);
        _expect(49, 1, 2); // equal thresholds: only critical
    }

    function test_reserve_settingThresholdsReArmsAndChecksAtOnce() public {
        vm.deal(address(w), 10);
        (uint256 n, uint256 level) = _thresholds(50, 20);
        assertEq(n, 1);
        assertEq(level, 2);
        (n,) = _thresholds(50, 20);
        assertEq(n, 1, "a new setting is a new crossing");
        (n,) = _thresholds(5, 1);
        assertEq(n, 0);
        assertEq(_signalled(), 0);
        _thresholds(50, 20);
        (n,) = _thresholds(0, 0);
        assertEq(n, 0);
        assertEq(_signalled(), 0, "off clears the stored tier");
    }

    function test_reserve_everyReactionObserves_pausedAndStaleIncluded() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        w.pause();
        _expect(30, 1, 1);
        vm.roll(block.number + 5);
        _deliver(_swap(leader, kXY, address(X), 1e18), _nextTx()); // raises the paused high block
        w.unpause();
        vm.deal(address(w), 5);
        // a reaction below the pause floor returns early, but has already observed
        IReactive.LogRecord memory r;
        r.chainId = ORIGIN;
        r.blockNumber = 1;
        vm.recordLogs();
        vm.prank(SYSTEM);
        w.react(r);
        (uint256 n, uint256 level,,) = _reserveEvents(vm.getRecordedLogs());
        assertEq(n, 1);
        assertEq(level, 2);
    }

    function test_reserve_theSignalNeverDisturbsDetection() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        _at(p.out_, t, p.outI, 7);
        vm.deal(address(w), 0); // crosses on the confirming reaction, with nothing left at all
        vm.recordLogs();
        _at(p.in_, t, p.inI, 7);
        Vm.Log[] memory all = vm.getRecordedLogs();
        (uint256 n,,,) = _reserveEvents(all);
        assertEq(n, 1);
        assertEq(_count(_mine(all), SWAP_DETECTED_SIG), 1);
        assertEq(sys.cbCount(), 1);
    }

    function test_reserve_aWithdrawalSignalsAndSeesAnUnobservedTopUp() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        vm.recordLogs();
        w.withdrawReserve(60);
        (uint256 n, uint256 level,,) = _reserveEvents(vm.getRecordedLogs());
        assertEq(n, 1);
        assertEq(level, 1);
        vm.deal(address(w), 100); // topped up, no reaction in between
        vm.recordLogs();
        w.withdrawReserve(60);
        (n,,,) = _reserveEvents(vm.getRecordedLogs());
        assertEq(n, 1, "re-armed before the transfer, then signalled again");
    }

    function test_reserve_aPlainTransferOf2300GasStillFundsTheWatcher() public {
        vm.deal(address(w), 0);
        _thresholds(50, 20);
        vm.deal(address(this), 100);
        payable(address(w)).transfer(100);
        assertEq(address(w).balance, 100);
        assertEq(_signalled(), 2, "seen at the next observation, not by receive");
        _expect(100, 0, 0);
        assertEq(_signalled(), 0);
    }

    // ------------------------------------------------------------------ watcher pass: coverDebt

    function test_coverDebt_anyoneCanClearItAndExactlyTheDebtGoesToTheSystem() public {
        vm.deal(address(w), 1 ether);
        sys.setDebt(address(w), 3e17);
        uint256 sysBefore = SYSTEM.balance;
        vm.prank(other);
        w.coverDebt();
        assertEq(sys.debt(address(w)), 0);
        assertEq(address(w).balance, 7e17);
        assertEq(SYSTEM.balance - sysBefore, 3e17);
        assertEq(other.balance, 0);
    }

    function test_coverDebt_aStrangerCanFundAndClearInOneCall_theExcessStaysForTheOwner() public {
        vm.deal(address(w), 0);
        sys.setDebt(address(w), 5);
        vm.deal(other, 100);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.InsufficientFunds.selector, 5, 4));
        vm.prank(other);
        w.coverDebt{value: 4}();
        assertEq(other.balance, 100, "a call that cannot cover the debt reverts whole");
        vm.prank(other);
        w.coverDebt{value: 8}();
        assertEq(sys.debt(address(w)), 0);
        assertEq(address(w).balance, 3);
        w.withdrawReserve(3);
    }

    function test_coverDebt_shortBalanceReverts_thenAPlainTransferUnsticksIt() public {
        vm.deal(address(w), 1);
        sys.setDebt(address(w), 2);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.InsufficientFunds.selector, 2, 1));
        w.coverDebt();
        vm.deal(address(w), 2);
        vm.prank(other);
        w.coverDebt();
        assertEq(sys.debt(address(w)), 0);
    }

    function test_coverDebt_withNoDebtMovesNothing_andWorksPausedOrRetired() public {
        vm.deal(address(w), 1 ether);
        uint256 sysBefore = SYSTEM.balance;
        w.pause();
        vm.prank(other);
        w.coverDebt();
        w.retire();
        vm.prank(other);
        w.coverDebt();
        assertEq(address(w).balance, 1 ether);
        assertEq(SYSTEM.balance, sysBefore);
        sys.setDebt(address(w), 4);
        vm.prank(other);
        w.coverDebt();
        assertEq(sys.debt(address(w)), 0, "a retired watcher can still settle");
    }

    function test_coverDebt_observesTheTopUpItCarriesAndSignalsWhatItSpends() public {
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        sys.setDebt(address(w), 90);
        vm.recordLogs();
        w.coverDebt();
        (uint256 n, uint256 level,,) = _reserveEvents(vm.getRecordedLogs());
        assertEq(n, 1);
        assertEq(level, 2);
        // value that only passes through to the system contract is not a top-up: still the same dip, no second event
        sys.setDebt(address(w), 90);
        vm.deal(address(this), 100);
        vm.recordLogs();
        w.coverDebt{value: 90}(); // 10 before, 10 after
        (n,,,) = _reserveEvents(vm.getRecordedLogs());
        assertEq(n, 0, "one alert per dip");
        assertEq(_signalled(), 2);
        // an earlier plain top-up that nothing has observed is still seen before the debt is paid
        vm.deal(address(w), 100);
        sys.setDebt(address(w), 90);
        vm.recordLogs();
        w.coverDebt();
        (n, level,,) = _reserveEvents(vm.getRecordedLogs());
        assertEq(n, 1, "re-armed by the unobserved top-up, then crossed again by the payment");
        assertEq(level, 2);
    }

    // ------------------------------------------------------------------ watcher pass: gas

    function _coldReact(Vm.Log memory l, uint256 t, uint256 i) internal returns (uint256 used) {
        IReactive.LogRecord memory r = _record(l, ORIGIN, t, i);
        r.blockHash = 7;
        vm.cool(address(w));
        vm.cool(SYSTEM);
        vm.prank(SYSTEM);
        uint256 g = gasleft();
        w.react(r);
        used = g - gasleft();
    }

    /// @dev Both legs of one swap, cold, with the signal off, on and quiet, or crossing on the given leg.
    function _coldPair(uint256 crossOn) internal returns (uint256 first, uint256 completing) {
        Parts memory p = _parts(_swap(leader, kXY, address(X), 1e18));
        uint256 t = _nextTx();
        if (crossOn == 1) vm.deal(address(w), 1);
        first = _coldReact(p.out_, t, p.outI);
        if (crossOn == 2) vm.deal(address(w), 1);
        completing = _coldReact(p.in_, t, p.inI);
    }

    function test_gas_reactWithTheReserveSignal() public {
        uint256 snap = vm.snapshotState();
        (uint256 offFirst, uint256 offLast) = _coldPair(0);
        vm.revertToState(snap);
        vm.deal(address(w), 100);
        _thresholds(50, 20);
        snap = vm.snapshotState();
        (uint256 onFirst, uint256 onLast) = _coldPair(0);
        vm.revertToState(snap);
        snap = vm.snapshotState();
        (uint256 crossFirst,) = _coldPair(1);
        vm.revertToState(snap);
        (, uint256 crossLast) = _coldPair(2);
        console2.log("react cold, first leg: off / on / crossing", offFirst, onFirst, crossFirst);
        console2.log("react cold, completing leg: off / on / crossing", offLast, onLast, crossLast);
        assertLt(crossFirst, offFirst + 15_000);
        assertLt(crossLast, offLast + 15_000);
        assertLt(crossLast, 900_000);
    }
}
