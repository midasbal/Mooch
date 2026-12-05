// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";

interface IOwnable2Step {
    function owner() external view returns (address);
    function pendingOwner() external view returns (address);
    function transferOwnership(address) external;
}

interface IWatcherOwner {
    function OWNER() external view returns (address);
    function pendingOwner() external view returns (address);
    function transferOwnership(address) external;
}

/// @notice The manual transactions that set up a TEST pair for rehearsing the app's owner actions: fund the tester's wallet,
///         then offer it ownership of the test vault and the test watcher. It never accepts anything: the tester does that
///         from the app. The deploys, the binding, `check()`, the thresholds and the funding of the pair itself are the
///         existing scripts (`MoochDeploy.s.sol`, `MoochRedeployOps.s.sol`), run against the test pair's VAULT and WATCHER.
///
/// @dev The key is read from `PRIVATE_KEY` in the environment and never goes on a command line. `OPS_DEPLOYER` names the
///      address it must belong to, `TESTER` the wallet that is funded and offered ownership. Never run with verbosity flags.
///      Usage: `forge script script/MoochTestPairOps.s.sol --sig "<fn>()" --rpc-url <chain of that step> --broadcast`.
contract MoochTestPairOps is Script {
    uint256 constant BASE = 84532;
    uint256 constant LASNA = 5318007;
    address constant DEMO_VAULT = 0xABa540C39e2F78eA4CA2c7dBa5A475099FDb4dc8;
    address constant DEMO_WATCHER = 0x688565A4B5ED88b1999305Bdd3B47a290767575c;

    uint256 public constant TESTER_ETH = 0.01 ether;
    uint256 public constant TESTER_LREACT = 1 ether;

    function _signer() internal view returns (uint256 pk, address who) {
        pk = vm.envUint("PRIVATE_KEY");
        who = vm.addr(pk);
        require(who == vm.envAddress("OPS_DEPLOYER"), "REFUSED: the key in the environment is not OPS_DEPLOYER's");
    }

    function _on(uint256 chain) internal view {
        require(block.chainid == chain, "REFUSED: this RPC is not the chain this step belongs on");
    }

    function _tester(address who) internal view returns (address t) {
        t = vm.envAddress("TESTER");
        require(t != address(0) && t != who, "REFUSED: TESTER must be another account");
        require(t.code.length == 0, "REFUSED: TESTER is a contract");
    }

    function fundTesterEth() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        address t = _tester(who);
        require(t.balance == 0, "REFUSED: the tester already holds ETH here: not funding twice");
        vm.startBroadcast(pk);
        (bool ok,) = t.call{value: TESTER_ETH}("");
        vm.stopBroadcast();
        require(ok && t.balance == TESTER_ETH, "ETH not received");
    }

    function fundTesterLreact() external {
        _on(LASNA);
        (uint256 pk, address who) = _signer();
        address t = _tester(who);
        require(t.balance == 0, "REFUSED: the tester already holds lREACT here: not funding twice");
        vm.startBroadcast(pk);
        (bool ok,) = t.call{value: TESTER_LREACT}("");
        vm.stopBroadcast();
        require(ok && t.balance == TESTER_LREACT, "lREACT not received");
    }

    function offerVaultOwnership() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        address t = _tester(who);
        address v = vm.envAddress("VAULT");
        require(v != DEMO_VAULT, "REFUSED: that is the demo vault");
        IOwnable2Step vault = IOwnable2Step(v);
        require(vault.owner() == who && vault.pendingOwner() == address(0), "REFUSED: not the owner, or a transfer is already pending");
        vm.startBroadcast(pk);
        vault.transferOwnership(t);
        vm.stopBroadcast();
        require(vault.owner() == who && vault.pendingOwner() == t, "offer not recorded");
    }

    function offerWatcherOwnership() external {
        _on(LASNA);
        (uint256 pk, address who) = _signer();
        address t = _tester(who);
        address w = vm.envAddress("WATCHER");
        require(w != DEMO_WATCHER, "REFUSED: that is the demo watcher");
        IWatcherOwner watcher = IWatcherOwner(w);
        require(watcher.OWNER() == who && watcher.pendingOwner() == address(0), "REFUSED: not the owner, or a transfer is already pending");
        vm.startBroadcast(pk);
        watcher.transferOwnership(t);
        vm.stopBroadcast();
        require(watcher.OWNER() == who && watcher.pendingOwner() == t, "offer not recorded");
    }
}
