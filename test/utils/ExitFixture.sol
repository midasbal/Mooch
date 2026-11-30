// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Vm} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochVault} from "../../src/MoochVault.sol";
import {PROVENANCE_LEGS} from "../../src/interfaces/IMoochVault.sol";
import {MockERC20} from "./MockERC20.sol";
import {MoochVaultAnyPool} from "./MoochVaultAnyPool.sol";
import {MockCallbackProxy} from "./MockCallbackProxy.sol";
import {TestRouter} from "./TestRouter.sol";
import {PriceTool} from "./PriceTool.sol";
import {V4Fixture} from "./V4Fixture.sol";

/// @dev A vault on one WETH/TOK pool of any depth and either token ordering, with a second token TOKB on a deep pool.
///      Every delivery is a legs-detected payload, so both bands apply. The pool starts at price 1, where the active
///      virtual reserve of each token equals the liquidity.
abstract contract ExitFixture is V4Fixture {
    using StateLibrary for IPoolManager;

    bytes32 internal constant MIRRORED = keccak256("Mirrored(bytes32,bool,address,address,uint256,uint256,bool,uint8)");
    bytes32 internal constant SKIPPED = keccak256("Skipped(bytes32,uint8,address,address,uint8)");
    bytes32 internal constant RESIDUAL = keccak256("ExitResidual(bytes32,address,address,uint256)");
    uint256 internal constant NONE = type(uint256).max;

    struct Out {
        bool traded;
        bool isBuy;
        uint256 amountIn;
        uint256 amountOut;
        uint256 reason; // NONE when traded
        uint256 residualEvents;
        uint256 residual; // the last residual amount reported
    }

    /// @dev False (the default): the test-only vault without containment rules, so ordinary pools can be used. True: the
    ///      real vault, with its second pool at a spacing it accepts. Set it before `_setup`.
    bool internal realVault;

    IPoolManager internal pm;
    TestRouter internal router;
    PriceTool internal tool;
    MockERC20 internal weth;
    MockERC20 internal tok;
    MockERC20 internal tokB;
    MoochVault internal vault;
    PoolKey internal k;
    PoolKey internal kB;
    uint256 internal liq;

    address internal proxy = makeAddr("proxy");
    address internal watcherAddr = makeAddr("watcher");
    address internal owner = makeAddr("owner");
    address internal leader = makeAddr("leader");
    address internal mm = makeAddr("mm");
    address internal rWeth = makeAddr("rWeth");
    address internal rTok = makeAddr("rTok");
    address internal rTokB = makeAddr("rTokB");
    uint256 internal nonce;

    function _limits(uint256 cap) internal pure returns (MoochVault.Limits memory) {
        // buy tolerance 3 percent, exit tolerance 5 percent (the deploy default), nothing else
        return MoochVault.Limits(300, 0, 0, 0, 500, 0, cap, 0, 0, 0, 0, 0);
    }

    function _setup(uint256 liquidity, bool tokenIsToken0) internal {
        _setupWithFee(liquidity, tokenIsToken0, 3000);
    }

    function _setupWithFee(uint256 liquidity, bool tokenIsToken0, uint24 fee) internal {
        _setupSpacing(liquidity, tokenIsToken0, fee, fee == 10_000 ? int24(200) : int24(60));
    }

    function _setupSpacing(uint256 liquidity, bool tokenIsToken0, uint24 fee, int24 spacing) internal {
        liq = liquidity;
        pm = _deployPoolManager();
        router = new TestRouter(pm);
        tool = new PriceTool(pm);
        weth = _token("WETH", 18);
        do {
            tok = _token("TOK", 18);
        } while ((address(tok) < address(weth)) != tokenIsToken0);
        tokB = _token("TOKB", 18);
        _fund(weth, mm, address(router), 1e33);
        _fund(tok, mm, address(router), 1e33);
        _fund(tokB, mm, address(router), 1e33);
        k = _key(address(weth), address(tok), fee, spacing);
        int24 spacingB = realVault ? int24(1000) : int24(60);
        kB = _key(address(weth), address(tokB), 3000, spacingB);
        pm.initialize(k, SQRT_1_1);
        int24 wide = (6000 / spacing) * spacing;
        vm.prank(mm);
        router.modify(k, -wide, wide, int256(liquidity));
        _seed(pm, router, kB, mm, 1e26, 0);
        vm.etch(proxy, address(new MockCallbackProxy()).code);
        vault = _newVault(_limits(liquidity / 200));
        vm.startPrank(owner);
        vault.configureToken(rTok, address(tok), 18, rWeth, fee, spacing);
        vault.configureToken(rTokB, address(tokB), 18, rWeth, 3000, spacingB);
        vault.setEnabled(true);
        vm.stopPrank();
        weth.mint(address(vault), 1e30);
    }

    function _newVault(MoochVault.Limits memory l) internal returns (MoochVault) {
        IPayable p = IPayable(payable(proxy));
        if (realVault) return new MoochVault(p, watcherAddr, pm, owner, leader, address(weth), rWeth, 18, l);
        return new MoochVaultAnyPool(p, watcherAddr, pm, owner, leader, address(weth), rWeth, 18, l);
    }

    // ------------------------------------------------------------------ the pool

    function _sqrtNow() internal view returns (uint160 s) {
        (s,,,) = pm.getSlot0(k.toId());
    }

    /// @dev This pool's spot value of `amount` of `tokenIn`, computed independently of the vault.
    function _spot(address tokenIn, uint256 amount) internal view returns (uint256) {
        uint256 s = _sqrtNow();
        bool in0 = tokenIn < (tokenIn == address(weth) ? address(tok) : address(weth));
        if (in0) return FullMath.mulDiv(FullMath.mulDiv(amount, s, 1 << 96), s, 1 << 96);
        return FullMath.mulDiv(FullMath.mulDiv(amount, 1 << 96, s), 1 << 96, s);
    }

    /// @dev An arbitrageur puts the price back to exactly 1.
    function _restore() internal {
        tool.moveTo(k, SQRT_1_1);
    }

    // ------------------------------------------------------------------ deliveries

    function _send(address sold, address bought, uint256 a, uint256 b) internal returns (Out memory o) {
        vm.recordLogs();
        vm.prank(proxy);
        vault.mirror(watcherAddr, keccak256(abi.encode(++nonce)), leader, sold, bought, a, b, PROVENANCE_LEGS);
        o = _read(vm.getRecordedLogs());
    }

    function _read(Vm.Log[] memory logs) internal view returns (Out memory o) {
        uint256 outcomes;
        o.reason = NONE;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].emitter != address(vault)) continue;
            if (logs[i].topics[0] == MIRRORED) {
                outcomes++;
                o.traded = true;
                (o.isBuy,, o.amountIn, o.amountOut,,) =
                    abi.decode(logs[i].data, (bool, address, uint256, uint256, bool, uint8));
            } else if (logs[i].topics[0] == SKIPPED) {
                outcomes++;
                o.reason = uint256(logs[i].topics[2]);
            } else if (logs[i].topics[0] == RESIDUAL) {
                o.residualEvents++;
                (, o.residual) = abi.decode(logs[i].data, (address, uint256));
            }
        }
        require(outcomes == 1, "one outcome per delivery");
    }

    /// @dev A leader buy of TOK at this pool's spot less half a percent.
    function _buyAt(uint256 spend) internal returns (Out memory) {
        return _send(rWeth, rTok, spend, (_spot(address(weth), spend) * 995) / 1000);
    }

    /// @dev A leader sale of `amount` TOK, priced at this pool's spot less half a percent.
    function _sellAt(uint256 amount) internal returns (Out memory) {
        return _send(rTok, rWeth, amount, (_spot(address(tok), amount) * 995) / 1000);
    }

    /// @dev Build a holding of about `bps` of the pool's active reserve, in buys of 0.5 percent each, arbitraged back.
    function _hold(uint256 bps) internal {
        uint256 want = (liq * bps) / 10_000;
        while (_inv() < (want * 999) / 1000) {
            uint256 step = want - _inv();
            if (step > liq / 200) step = liq / 200;
            // the buy receives a little less than it spends (fee and impact)
            Out memory o = _buyAt((step * 1006) / 1000 + 1);
            require(o.traded, "a building buy trades");
            _restore();
        }
    }

    function _inv() internal view returns (uint256) {
        return vault.inventory(address(weth), address(tok));
    }

    function _pos() internal view returns (uint256) {
        return vault.leaderPosition(rTok);
    }

    function _backlog() internal view returns (uint256) {
        return vault.exitBacklog(address(weth), address(tok));
    }

    /// @dev One exit, checking the two facts that must hold whatever happens: the inventory and the token balance fall by
    ///      exactly the amount reported sold, and a sale never averages below the exit floor.
    function _exitChecked(uint256 leaderAmount) internal returns (Out memory o) {
        uint256 inv = _inv();
        uint256 bal = tok.balanceOf(address(vault));
        uint256 wethBal = weth.balanceOf(address(vault));
        uint256 unit = _spot(address(tok), 1e18);
        o = _sellAt(leaderAmount);
        uint256 sold = o.traded ? o.amountIn : 0;
        assertEq(inv - _inv(), sold, "inventory falls by exactly the amount sold");
        assertEq(bal - tok.balanceOf(address(vault)), sold, "and so does the balance: the rest never left");
        assertEq(weth.balanceOf(address(vault)) - wethBal, o.amountOut, "the proceeds");
        if (o.traded) {
            assertGt(sold, 0);
            assertGe(o.amountOut + 2, (FullMath.mulDiv(sold, unit, 1e18) * 9500) / 10_000, "average at or above floor");
        }
        assertLe(_backlog(), _inv(), "the backlog is part of the inventory");
    }

    /// @dev The most one sale can take at the default 5 percent tolerance in one range at price 1: the amount whose average
    ///      price meets the floor plus the 1 bp margin, grossed up for the 0.3 percent fee.
    function _oneSaleCapacity() internal view returns (uint256) {
        uint256 kk = (uint256(0.9501e18) * 1_000_000) / 997_000;
        uint256 net = FullMath.mulDiv(liq, 1e18 - kk, kk);
        return (net * 1_000_000) / 997_000;
    }

    /// @dev Liquidity that is thin at the spot with a wall just inside the first price limit: the average of a fill up to
    ///      that limit would miss the floor, so the vault falls back to the limit where every unit clears it.
    function _unevenPool(bool tokenIsToken0) internal {
        _setup(1e19, tokenIsToken0);
        _hold(3_000);
        // the wall sits between 6 and 9 percent below the vault's selling price
        (int24 lo, int24 hi) = tokenIsToken0 ? (int24(-900), int24(-600)) : (int24(600), int24(900));
        vm.prank(mm);
        router.modify(k, lo, hi, 1e22);
    }

    // ------------------------------------------------------------------ gas, with exactly the gas the vault receives

    function _coldCallback(address sold, address bought, uint256 a, uint256 b)
        internal
        returns (uint256 used, Out memory o)
    {
        bytes32 h = keccak256(abi.encode("gas", ++nonce));
        vm.cool(address(vault));
        vm.cool(address(pm));
        vm.cool(address(weth));
        vm.cool(address(tok));
        vm.recordLogs();
        vm.prank(proxy);
        uint256 g = gasleft();
        vault.mirror{gas: 520_000}(watcherAddr, h, leader, sold, bought, a, b, PROVENANCE_LEGS);
        used = g - gasleft();
        o = _read(vm.getRecordedLogs());
    }

    /// @dev Every exit-side feature at once: first ever sale, partial fill, first backlog write, residual report, the
    ///      low-ETH signal firing, and a second base to walk for the report.
    function _worstSetting() internal returns (uint256 amount, uint256 gets) {
        vm.startPrank(owner);
        vault.configureBase(makeAddr("rUsd"), address(_token("USD", 18)), 18, _limits(1e18));
        MoochVault.Limits memory l = _limits(liq / 200);
        l.exitLeaderFloorBps = 1_000;
        vault.setLimits(rWeth, l);
        vm.stopPrank();
        vm.deal(address(vault), 2);
        vm.prank(owner);
        vault.setEthLowThreshold(2);
        vm.prank(proxy);
        vault.pay(1);
        amount = _pos();
        gets = (_spot(address(tok), amount) * 995) / 1000;
    }
}
