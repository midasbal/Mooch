// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {MoochVault} from "../src/MoochVault.sol";
import {MoochProofOps} from "./MoochProofOps.s.sol";

/// @notice The transactions of the soak (script/soak.py in the notes): everything the live proofs used
///         (`MoochProofOps`), plus a foreign swap in the other direction and the vault's ETH warning. ONE transaction per
///         function; the keys are read from the environment, never passed on a command line.
contract MoochSoakOps is MoochProofOps {
    /// @notice A swap on the leader pool by an account that is not the leader, selling the token.
    function foreignSell() external {
        _swap(_deployerKey(), false);
    }

    /// @notice Set the vault's ETH warning to `THRESHOLD` wei.
    function setVaultEthWarning() external {
        _on(BASE);
        uint256 pk = _deployerKey();
        uint128 threshold = uint128(vm.envUint("THRESHOLD"));
        require(threshold > 0, "REFUSED: that would switch the warning off");
        vm.startBroadcast(pk);
        MoochVault(VAULT).setEthLowThreshold(threshold);
        vm.stopBroadcast();
        require(MoochVault(VAULT).ethLowThreshold() == threshold, "threshold not set");
    }
}
