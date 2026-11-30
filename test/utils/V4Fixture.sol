// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Test, Vm} from "forge-std/Test.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IReactive} from "reactive-lib-omni/interfaces/IReactive.sol";

import {MockERC20} from "./MockERC20.sol";
import {MockSystem} from "./MockSystem.sol";
import {TestRouter} from "./TestRouter.sol";

/// @dev Shared helpers: a real Uniswap v4 PoolManager built from the vendored v4-core source, mock tokens, pools, and
///      conversion of logs recorded from real transactions into the LogRecords a reactive contract receives.
abstract contract V4Fixture is Test {
    uint160 internal constant SQRT_1_1 = 79228162514264337593543950336;
    address internal constant SYSTEM = 0x8888888888888888888888888888888888888888;
    uint256 internal constant IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    /// @dev Make the PoolManager report a slot0 sqrt price multiplied (`up`) or divided by `factor`, for reads only (the
    ///      real pool state is untouched). The vault reads the pre-trade price from slot0 and then really swaps, so this
    ///      stands in for a price that moved between the read and the swap, which is what an in-transaction sandwich is.
    ///      Output per input is `price` when the input is token0 and `1 / price` when it is token1, so the reported
    ///      expected output is inflated when (inputIsToken0 == up) and `factor` is above 1. Call `vm.clearMockedCalls()`
    ///      to undo.
    function _mockReportedSqrtPrice(IPoolManager pm_, PoolKey memory key, uint256 factor, bool up) internal {
        bytes32 id = keccak256(abi.encode(key));
        bytes32 slot = keccak256(abi.encodePacked(id, bytes32(uint256(6))));
        bytes32 word = pm_.extsload(slot);
        uint256 sqrtP = uint256(word) & ((1 << 160) - 1);
        uint256 scaled = up ? sqrtP * factor : sqrtP / factor;
        bytes32 patched = bytes32((uint256(word) & ~uint256((1 << 160) - 1)) | scaled);
        vm.mockCall(
            address(pm_), abi.encodeWithSelector(bytes4(keccak256("extsload(bytes32)")), slot), abi.encode(patched)
        );
    }

    /// @dev Make the PoolManager report exactly `sqrtPriceX96` for reads of the pool's slot0 (the real state is untouched).
    function _mockExactSqrtPrice(IPoolManager pm_, PoolKey memory key, uint160 sqrtPriceX96) internal {
        bytes32 slot = keccak256(abi.encodePacked(keccak256(abi.encode(key)), bytes32(uint256(6))));
        bytes32 word = pm_.extsload(slot);
        bytes32 patched = bytes32((uint256(word) & ~uint256((1 << 160) - 1)) | uint256(sqrtPriceX96));
        vm.mockCall(
            address(pm_), abi.encodeWithSelector(bytes4(keccak256("extsload(bytes32)")), slot), abi.encode(patched)
        );
    }

    function _deployPoolManager() internal virtual returns (IPoolManager) {
        return IPoolManager(deployCode("PoolManager.sol:PoolManager", abi.encode(address(this))));
    }

    function _etchSystem() internal returns (MockSystem) {
        vm.etch(SYSTEM, address(new MockSystem()).code);
        return MockSystem(payable(SYSTEM));
    }

    function _token(string memory symbol, uint8 decimals_) internal returns (MockERC20) {
        return new MockERC20(symbol, symbol, decimals_);
    }

    function _key(address a, address b, uint24 fee, int24 tickSpacing) internal pure returns (PoolKey memory) {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        return PoolKey(Currency.wrap(c0), Currency.wrap(c1), fee, tickSpacing, IHooks(address(0)));
    }

    /// @dev Initialize a pool at price 1 and add liquidity across [-6000, 6000] from `lp`, who must hold and have approved
    ///      both tokens to `router` (native pools use `nativeFunding` wei).
    function _seed(
        IPoolManager pm,
        TestRouter router,
        PoolKey memory key,
        address lp,
        uint256 liquidity,
        uint256 nativeFunding
    ) internal {
        pm.initialize(key, SQRT_1_1);
        vm.prank(lp);
        router.modify{value: nativeFunding}(key, -6000, 6000, int256(liquidity));
    }

    function _fund(MockERC20 t, address who, address spender, uint256 amount) internal {
        t.mint(who, amount);
        vm.prank(who);
        t.approve(spender, type(uint256).max);
    }

    /// @dev A LogRecord as the Reactive network would deliver it for a log emitted in transaction `txHash`.
    function _record(Vm.Log memory l, uint256 chainId, uint256 txHash, uint256 logIndex)
        internal
        view
        returns (IReactive.LogRecord memory r)
    {
        r.chainId = chainId;
        r.contractAddress = l.emitter;
        r.topic0 = l.topics.length > 0 ? uint256(l.topics[0]) : 0;
        r.topic1 = l.topics.length > 1 ? uint256(l.topics[1]) : 0;
        r.topic2 = l.topics.length > 2 ? uint256(l.topics[2]) : 0;
        r.topic3 = l.topics.length > 3 ? uint256(l.topics[3]) : 0;
        r.data = l.data;
        r.blockNumber = block.number;
        r.txHash = txHash;
        r.logIndex = logIndex;
    }

    /// @dev Would the network deliver this log to a contract with these subscriptions?
    function _subscribed(MockSystem sys, uint256 chainId, Vm.Log memory l) internal view returns (bool) {
        for (uint256 i = 0; i < sys.subCount(); i++) {
            MockSystem.Sub memory s = sys.subAt(i);
            if (s.chainId != chainId) continue;
            if (s.contract_ != address(0) && s.contract_ != l.emitter) continue;
            if (l.topics.length == 0 || s.topic0 != uint256(l.topics[0])) continue;
            if (
                !_topicOk(s.topic1, l.topics, 1) || !_topicOk(s.topic2, l.topics, 2) || !_topicOk(s.topic3, l.topics, 3)
            ) continue;
            return true;
        }
        return false;
    }

    function _topicOk(uint256 want, bytes32[] memory topics, uint256 idx) private pure returns (bool) {
        if (want == IGNORE) return true;
        return (topics.length > idx ? uint256(topics[idx]) : 0) == want;
    }
}
