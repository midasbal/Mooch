// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {console2} from "forge-std/console2.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {IPayable} from "reactive-lib-omni/interfaces/IPayable.sol";

import {MoochVault} from "../../src/MoochVault.sol";
import {TestRouter} from "../utils/TestRouter.sol";
import {V4Fixture} from "../utils/V4Fixture.sol";
import {MoochVaultHandler, TrackedERC20} from "./MoochVaultHandler.sol";
import {MockCallbackProxy} from "../utils/MockCallbackProxy.sol";
import {PriceTool} from "../utils/PriceTool.sol";
import {SwapProbe} from "../utils/SwapProbe.sol";

/// @dev Bounded stateful invariants for the vault against a real v4 PoolManager: two bases, two mirrored tokens, three
///      pools (one of them thin, so fills fail, go partial and move the price). `MoochVaultHandler` also checks each
///      step as it happens (where tokens went, the leader position model, replays, unauthorized calls) and records the
///      first breach, which this contract reports. One invariant function, so every property gets the whole budget.
contract MoochVaultInvariantTest is V4Fixture {
    IPoolManager internal pm;
    TestRouter internal router;
    MoochVault internal vault;
    MoochVaultHandler internal handler;
    TrackedERC20[4] internal toks; // WETH, USD (bases), A, B
    address[4] internal remotes;

    function setUp() public {
        pm = _deployPoolManager();
        router = new TestRouter(pm);
        MoochVaultHandler.Env memory env;
        env.pm = pm;
        env.router = router;
        env.proxy = makeAddr("proxy");
        vm.etch(env.proxy, address(new MockCallbackProxy()).code); // a proxy that keeps a debt, for `coverDebt`
        env.watcher = makeAddr("watcher");
        env.owner = makeAddr("owner");
        env.leader = makeAddr("leader");
        env.marketMaker = makeAddr("marketMaker");
        env.tool = new PriceTool(pm);
        env.probe = new SwapProbe(pm);

        string[4] memory names = ["WETH", "USD", "A", "B"];
        for (uint256 i = 0; i < 4; i++) {
            toks[i] = new TrackedERC20(names[i]);
            _fund(toks[i], env.marketMaker, address(router), 1e32);
            remotes[i] = makeAddr(string.concat("remote", names[i]));
            env.toks[i] = toks[i];
            env.remotes[i] = remotes[i];
        }
        env.pools[0] = _key(address(toks[0]), address(toks[2]), 3000, 1000);
        env.pools[1] = _key(address(toks[1]), address(toks[2]), 3000, 1000);
        env.pools[2] = _key(address(toks[0]), address(toks[3]), 3000, 1000);
        _seed(pm, router, env.pools[0], env.marketMaker, 1e23, 0);
        _seed(pm, router, env.pools[1], env.marketMaker, 1e23, 0);
        _seed(pm, router, env.pools[2], env.marketMaker, 2e19, 0); // thin

        MoochVault.Limits memory lim = MoochVault.Limits(300, 0, 0, 0, 500, 0, 1e18, 0, 0, 0, 0, 0);
        vault = new MoochVault(
            IPayable(payable(env.proxy)), env.watcher, pm, env.owner, env.leader, address(toks[0]), remotes[0], 18, lim
        );
        vm.startPrank(env.owner);
        vault.configureBase(remotes[1], address(toks[1]), 18, lim);
        vault.configureToken(remotes[2], address(toks[2]), 18, remotes[0], 3000, 1000);
        vault.configureToken(remotes[2], address(toks[2]), 18, remotes[1], 3000, 1000);
        vault.configureToken(remotes[3], address(toks[3]), 18, remotes[0], 3000, 1000);
        vault.setEnabled(true);
        vm.stopPrank();

        toks[0].mint(address(vault), 20e18);
        toks[1].mint(address(vault), 20e18);
        vm.deal(address(vault), 1 ether);
        for (uint256 i = 0; i < 4; i++) {
            toks[i].watch(address(vault));
        }
        env.vault = vault;
        handler = new MoochVaultHandler(env);

        targetContract(address(handler));
        bytes4[] memory sel = new bytes4[](21);
        sel[0] = handler.leaderBuy.selector;
        sel[1] = handler.leaderBuyAgain.selector;
        sel[2] = handler.leaderExit.selector;
        sel[3] = handler.leaderExitAgain.selector;
        sel[4] = handler.replay.selector;
        sel[5] = handler.unauthorized.selector;
        sel[6] = handler.ownerWithdraw.selector;
        sel[7] = handler.changeLimits.selector;
        sel[8] = handler.setEnabled.selector;
        sel[9] = handler.resumeBuys.selector;
        sel[10] = handler.toggleRoute.selector;
        sel[11] = handler.moveMarket.selector;
        sel[12] = handler.fund.selector;
        sel[13] = handler.callbackPayment.selector;
        sel[14] = handler.passTime.selector;
        sel[15] = handler.toggleFreeze.selector;
        sel[16] = handler.setExitOnly.selector;
        sel[17] = handler.setEthLowThreshold.selector;
        sel[18] = handler.coverDebt.selector;
        sel[19] = handler.resetPosition.selector;
        sel[20] = handler.toggleLiquidity.selector;
        targetSelector(FuzzSelector(address(handler), sel));
    }

    /// forge-config: default.invariant.runs = 640
    /// forge-config: default.invariant.depth = 500
    /// forge-config: default.invariant.fail-on-revert = true
    function invariant_vaultSafety() public view {
        // Per-step checks: token destinations (owner on withdraw, PoolManager inside a swap), ETH destinations (owner,
        // or the callback proxy as gas payment), the leader position model, replays, unauthorized calls, liveness.
        assertEq(handler.violation(), "", "step check");
        // a buy the handler itself classified as out of band never advanced the tracked position, whatever skip path
        // the vault took (frozen, exit-only, latched, capped, unfunded or none)
        assertEq(handler.outOfBandAdvances(), 0, "an out-of-band buy advanced the tracked position");

        for (uint256 t = 2; t < 4; t++) {
            // inventory never exceeds what the vault holds, summed over both bases
            uint256 held = vault.inventory(address(toks[0]), address(toks[t]))
                + vault.inventory(address(toks[1]), address(toks[t]));
            assertLe(held, toks[t].balanceOf(address(vault)), "inventory exceeds balance");
            for (uint256 b = 0; b < 2; b++) {
                assertLe(
                    vault.exitBacklog(address(toks[b]), address(toks[t])),
                    vault.inventory(address(toks[b]), address(toks[t])),
                    "backlog exceeds the holding it is part of"
                );
            }
        }
        for (uint256 b = 0; b < 2; b++) {
            uint256 sumCost;
            uint256 sumInv;
            for (uint256 t = 0; t < 4; t++) {
                uint256 inv = vault.inventory(address(toks[b]), address(toks[t]));
                uint256 cost = vault.costBasis(address(toks[b]), address(toks[t]));
                if (t < 2) assertEq(inv, 0, "a base asset appears as inventory");
                if (inv == 0) assertEq(cost, 0, "cost basis left without inventory");
                sumCost += cost;
                sumInv += inv;
            }
            uint256 total = vault.totalCostBasis(address(toks[b]));
            assertEq(total, sumCost, "total cost basis is not the sum of the parts");
            if (sumInv == 0) assertEq(total, 0, "exposure left without inventory");
            assertEq(vault.buyControls(remotes[b]).currentExposure, total, "reported exposure differs");
        }
        // the vault never grants an allowance, so nothing can pull its tokens
        for (uint256 i = 0; i < 4; i++) {
            assertEq(toks[i].allowance(address(vault), address(pm)), 0, "allowance to the pool");
            assertEq(toks[i].allowance(address(vault), address(router)), 0, "allowance to a router");
        }
    }

    /// @dev What one run reached, shown with -vv for the last run. Not asserted: a single random run need not reach all.
    function afterInvariant() public view {
        console2.log("calls", handler.nCalls());
        console2.log("mirrored buys / exits", handler.nBuys(), handler.nExits());
        console2.log("band-rejected buys / blocked exits", handler.nBandBuys(), handler.nBandExits());
        console2.log("replays / of a mirrored tx", handler.nReplays(), handler.nReplaysOfMirrored());
        console2.log("unauthorized attempts", handler.nUnauthorized());
        console2.log("out-of-band buys / in-band tracked", handler.nOutOfBand(), handler.nInBandTracked());
        console2.log("exit attempts / partial / sold nothing", handler.nExitsAttempted(), handler.nPartialExits());
        console2.log("exits out of gas / of those, with a carry to drop", handler.nCapacityExits(), handler.nCarryDropped());
        console2.log("buys too thin to judge", handler.nUnjudgeable());
        console2.log(
            "token withdraws / that clamped inventory",
            handler.nOwnerWithdrawTokens(),
            handler.nWithdrawClampedInventory()
        );
    }
}
