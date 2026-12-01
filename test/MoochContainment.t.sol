// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {console2} from "forge-std/console2.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";

import {MoochVault} from "../src/MoochVault.sol";
import {GasPathFixture} from "./utils/GasPathFixture.sol";

/// @dev The containment for finding F1 is the pool: tick spacing 1,000, and own liquidity at least 40 times the holding
///      cap (enough at these tests' fees; not above about 2.7 percent). Under it a sale of the whole holding must walk less
///      than one tick spacing, so it meets at most one initialized boundary, whatever third parties add, and takes one
///      attempt. Whether that attempt fits the callback's gas depends on the token; with these mocks it does.
contract MoochContainmentTest is GasPathFixture {
    using StateLibrary for IPoolManager;

    uint256 internal constant L = 1e20;
    int24 internal constant S = 1000;

    /// @dev These run on the REAL vault. The one test that goes beyond its rules says so and switches to the override.
    function setUp() public {
        realVault = true;
    }

    /// @dev Own liquidity L over [-30000, 30000], and a holding of one fortieth of the base reserve at the buy price 1.
    function _contained(bool t0, uint24 fee, uint16 exitSlippageBps) internal {
        _setupSpacing(L, t0, fee, S);
        vm.startPrank(mm);
        router.modify(k, -30_000, 30_000, int256(L));
        router.modify(k, -6000, 6000, -int256(L));
        vm.stopPrank();
        _fundGriefer();
        _hold(250);
        MoochVault.Limits memory l = _limits(L / 200);
        l.exitSlippageBps = exitSlippageBps;
        vm.prank(owner);
        vault.setLimits(rWeth, l);
    }

    /// @dev A third party's dust on every spacing from -14,000 to 14,000: every boundary there is initialized.
    function _everyBoundary() internal {
        for (int24 i = -14; i < 14; i++) {
            _third(i * S, (i + 1) * S, 1000);
        }
    }

    function _tick() internal view returns (int24 t) {
        (, t,,) = pm.getSlot0(k.toId());
    }

    /// @dev Move the price so the TOKEN has risen by `rise` ticks (negative: fallen) since the vault bought.
    function _priceOfTokenAt(bool t0, int24 rise) internal {
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(t0 ? rise : -rise));
    }

    function _fullExit() internal returns (uint256 used, Out memory o, int256 walked) {
        int24 before_ = _tick();
        vm.expectCall(address(vault), abi.encodeWithSelector(vault.executeSwap.selector), uint64(1));
        bool ok;
        (ok, used, o) = _sell520(_pos());
        assertTrue(ok, "no whole revert");
        assertTrue(o.traded, "sells within 520,000");
        walked = int256(before_) - int256(_tick());
        if (walked < 0) walked = -walked;
        assertLe(walked, S - 1, "shorter than one tick spacing: at most one boundary");
    }

    function _wholeHolding(bool t0, int24 rise) internal {
        _contained(t0, 3000, 500);
        _everyBoundary();
        _priceOfTokenAt(t0, rise);
        uint256 held = _inv();
        (uint256 used, Out memory o, int256 walked) = _fullExit();
        assertEq(o.amountIn, held, "the whole holding in one sale");
        console2.log("gas used / ticks walked", used, uint256(walked));
    }

    // 90 ticks short of the next boundary in the exit's direction, so the walk crosses it
    function test_containment_theWholeHoldingSellsInOneSale_token0() public {
        _wholeHolding(true, 90);
    }

    function test_containment_theWholeHoldingSellsInOneSale_token1() public {
        _wholeHolding(false, 90);
    }

    function test_containment_stillOneSaleAfterTheTokenPriceDoubles_token0() public {
        _wholeHolding(true, 6_931);
    }

    function test_containment_stillOneSaleAfterTheTokenPriceDoubles_token1() public {
        _wholeHolding(false, 6_931);
    }

    /// @dev BEYOND THE DEPLOYED VAULT'S RULES (test override): the amount sold also bounds the walk on its own, where the
    ///      price floor would allow more than one spacing: a 10 percent exit tolerance (a floor walk of about 2,000 ticks)
    ///      and a 0.05 percent pool (about 1,013 ticks at 5 percent). The real vault refuses both settings.
    function test_containment_beyondTheRules_theAmountAloneBoundsTheWalk() public {
        realVault = false;
        _contained(true, 3000, 1000);
        _everyBoundary();
        _priceOfTokenAt(true, 90);
        uint256 held = _inv();
        (, Out memory o,) = _fullExit();
        assertEq(o.amountIn, held);
        _contained(true, 500, 500);
        _everyBoundary();
        _priceOfTokenAt(true, 90);
        held = _inv();
        (, o,) = _fullExit();
        assertEq(o.amountIn, held);
    }

    /// @dev The gas bound itself does not rest on the depth. At tick spacing 1,000 and the deployed exit tolerance, the
    ///      exit's price limit is less than one spacing from the spot, so no attempt can cross more than one initialized
    ///      tick, whatever the liquidity or the price. So even with a holding far too large for the pool, with any part of
    ///      the own liquidity gone and anything added by others, the exit never runs out of the callback's gas (it may
    ///      sell in part, or take two attempts, or find nothing to sell to).
    function testFuzz_containment_atTheDeployedToleranceNoLiquidityMakesAnExitRunOutOfGas(
        uint256 seed,
        bool t0,
        uint256 holdingBps,
        uint256 ownLeftBps,
        int24 spot
    ) public {
        holdingBps = bound(holdingBps, 100, 2_000);
        ownLeftBps = bound(ownLeftBps, 0, 10_000);
        spot = int24(bound(spot, -5_000, 5_000));
        _setupSpacing(L, t0, 3000, S);
        vm.startPrank(mm);
        router.modify(k, -30_000, 30_000, int256(L));
        router.modify(k, -6000, 6000, -int256(L));
        vm.stopPrank();
        _fundGriefer();
        _hold(holdingBps);
        _everyBoundary();
        for (uint256 i = 0; i < seed % 8; i++) {
            uint256 x = uint256(keccak256(abi.encode(seed, i)));
            int24 lo = (int24(int256(x % 16)) - 8) * S;
            int24 hi = lo + int24(int256(1 + (x >> 32) % 3)) * S;
            _third(lo, hi, int256(1 + (x >> 64) % (L * 5)));
        }
        uint256 gone = (L * (10_000 - ownLeftBps)) / 10_000;
        if (gone != 0) {
            vm.prank(mm);
            router.modify(k, -30_000, 30_000, -int256(gone));
        }
        tool.moveTo(k, TickMath.getSqrtPriceAtTick(spot));
        int24 before_ = _tick();
        (bool ok,, Out memory o) = _sell520(_pos());
        assertTrue(ok, "no whole revert");
        assertTrue(o.reason != uint256(MoochVault.SkipReason.CapacityExceeded), "never out of gas");
        int256 walked = int256(before_) - int256(_tick());
        if (walked < 0) walked = -walked;
        assertLe(walked, S - 1);
    }

    /// @dev Random third-party liquidity of any size on any boundaries, any spot, the token's price from 25 percent down to
    ///      doubled, both orderings, at the widest exit tolerance the vault accepts.
    function testFuzz_containment_thirdPartyLiquidityNeverStopsAFullExit(uint256 seed, bool t0, int24 rise) public {
        rise = int24(bound(rise, -2_876, 6_931));
        _contained(t0, 3000, 500);
        _everyBoundary();
        for (uint256 i = 0; i < seed % 8; i++) {
            uint256 x = uint256(keccak256(abi.encode(seed, i)));
            int24 lo = (int24(int256(x % 24)) - 12) * S;
            int24 hi = lo + int24(int256(1 + (x >> 32) % 3)) * S;
            _third(lo, hi, int256(1 + (x >> 64) % (L * 5)));
        }
        _priceOfTokenAt(t0, rise);
        uint256 held = _inv();
        (, Out memory o,) = _fullExit();
        assertEq(o.amountIn, held);
    }
}
