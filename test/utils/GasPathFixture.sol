// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {PROVENANCE_LEGS} from "../../src/interfaces/IMoochVault.sol";
import {ExitFixture} from "./ExitFixture.sol";

/// @dev `ExitFixture` plus what is needed to test an exit's GAS: deliveries with an exact allowance from cold storage, and a
///      third party who places liquidity boundaries along the path a sale walks.
abstract contract GasPathFixture is ExitFixture {
    address internal griefer = makeAddr("griefer");

    function _fundGriefer() internal {
        _fund(weth, griefer, address(router), 1e30);
        _fund(tok, griefer, address(router), 1e30);
    }

    /// @dev A third party adds (or removes) liquidity in [lo, hi].
    function _third(int24 lo, int24 hi, int256 delta) internal {
        vm.prank(griefer);
        router.modify(k, lo, hi, delta);
    }

    /// @dev `n` positions of `each` liquidity on the side an exit swaps into, one tick spacing wide, starting one spacing
    ///      away from tick 0. Returns what the third party had to deposit, in wei of both tokens together.
    function _ladder(bool tokenIsToken0, int24 spacing, uint256 n, uint256 each) internal returns (uint256 deposited) {
        uint256 w = weth.balanceOf(griefer);
        uint256 t = tok.balanceOf(griefer);
        for (uint256 i = 0; i < n; i++) {
            int24 a = int24(int256(i + 1)) * spacing;
            if (tokenIsToken0) _third(-a - spacing, -a, int256(each));
            else _third(a, a + spacing, int256(each));
        }
        deposited = (w - weth.balanceOf(griefer)) + (t - tok.balanceOf(griefer));
    }

    /// @dev One delivery with exactly `gasGiven`, from cold storage. `ok` is false if the whole callback reverted. The
    ///      memory used is given back, so thousands of deliveries fit in one test: the returned struct stays valid only
    ///      until the next allocation.
    function _deliver(address sold, address bought, uint256 a, uint256 b, uint256 gasGiven)
        internal
        returns (bool ok, uint256 used, Out memory o)
    {
        bytes32 h = keccak256(abi.encode("path", ++nonce));
        vm.cool(address(vault));
        vm.cool(address(pm));
        vm.cool(address(weth));
        vm.cool(address(tok));
        vm.recordLogs();
        vm.prank(proxy);
        uint256 g = gasleft();
        (ok,) = address(vault).call{gas: gasGiven}(
            abi.encodeCall(vault.mirror, (watcherAddr, h, leader, sold, bought, a, b, PROVENANCE_LEGS))
        );
        used = g - gasleft();
        if (ok) o = _read(vm.getRecordedLogs());
        else vm.getRecordedLogs();
    }

    /// @dev A leader sale at spot less half a percent, delivered with the 520,000 the vault receives.
    function _sell520(uint256 amount) internal returns (bool ok, uint256 used, Out memory o) {
        return _deliver(rTok, rWeth, amount, (_spot(address(tok), amount) * 995) / 1000, 520_000);
    }
}
