// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {SqrtPriceMath} from "v4-core/libraries/SqrtPriceMath.sol";

interface IERC20Ops {
    function balanceOf(address) external view returns (uint256);
    function allowance(address, address) external view returns (uint256);
    function approve(address, uint256) external returns (bool);
    function transfer(address, uint256) external returns (bool);
}

interface IPermit2Ops {
    function approve(address token, address spender, uint160 amount, uint48 expiration) external;
    function allowance(address, address, address) external view returns (uint160, uint48, uint48);
}

interface IPositionManagerOps {
    function multicall(bytes[] calldata) external payable returns (bytes[] memory);
    function initializePool(PoolKey calldata, uint160) external payable returns (int24);
    function modifyLiquidities(bytes calldata, uint256) external payable;
    function nextTokenId() external view returns (uint256);
    function ownerOf(uint256) external view returns (address);
    function getPositionLiquidity(uint256) external view returns (uint128);
}

interface IOldWatcher {
    function OWNER() external view returns (address);
    function retired() external view returns (bool);
    function retire() external;
    function withdrawReserve(uint256) external;
}

interface IOldVault {
    function owner() external view returns (address);
    function enabled() external view returns (bool);
    function setEnabled(bool) external;
    function withdraw(address, uint256) external;
    function inventory(address, address) external view returns (uint256);
    function totalCostBasis(address) external view returns (uint256);
    function leaderPosition(address) external view returns (uint256);
}

interface ICallbackProxy {
    function debts(address) external view returns (uint256);
}

interface INewVault {
    function owner() external view returns (address);
    function enabled() external view returns (bool);
    function _CALLBACK_SENDER() external view returns (address);
    function ethLowThreshold() external view returns (uint128);
    function setEthLowThreshold(uint128) external;
}

interface INewWatcher {
    function OWNER() external view returns (address);
    function reserveLowThreshold() external view returns (uint96);
    function reserveCriticalThreshold() external view returns (uint96);
    function setReserveThresholds(uint96, uint96) external;
}

/// @dev A router whose position anyone can remove: its `uint256` amount is cast to `int256` unchecked.
interface IExposedRouter {
    function addLiquidity(PoolKey calldata, int24, int24, uint256) external returns (int256);
}

/// @notice The manual transactions of the 2026-12 testnet redeploy (PLAN-redeploy.md), ONE transaction per function, each
///         with a check before (nothing is sent if it fails) and a check of the simulated result. The deploys, the binding
///         and `check()` are in `MoochDeploy.s.sol`.
///
/// @dev The key is read from `PRIVATE_KEY` in the environment and never goes on a command line. `OPS_DEPLOYER` names the
///      address it must belong to. Never run with verbosity flags: traces can show cheatcode inputs.
///      Usage: `forge script script/MoochRedeployOps.s.sol --sig "<fn>()" --rpc-url <chain of that step> --broadcast`.
contract MoochRedeployOps is Script {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    uint256 constant BASE = 84532;
    uint256 constant UNICHAIN = 1301;
    uint256 constant LASNA = 5318007;

    // the old pair, being retired
    address constant OLD_WATCHER = 0x223ab1deF23D14f4AF30A56D5fD808d069A38c03;
    address constant OLD_VAULT = 0xF46Ff6F5C74F37aE7FD10f2E739F9d4dD61395eD;

    address constant SUB = 0x7Fa0E1eE620A88dE5b52c7D8c0f1C022D2D5b213; // Unichain base
    address constant SUA = 0xe5dCdD46D3AbB8e79405eB356e62926fdb6a94B2; // Unichain token
    address constant SBB = 0x5E0D986Ea61693b394f16D2344F0d23bA25b697d; // Base base
    address constant SBA = 0x7c0b807dCfA364b26AA9ADa1EAd6F048b2A1da03; // Base token

    address constant UNI_PM = 0x00B036B58a818B1BC34d502D3fE730Db729e62AC;
    address constant BASE_PM = 0x05E73354cFDd6745C338b50BcFDfA3Aa6fA03408;
    address constant UNI_POSM = 0xf969Aee60879C54bAAed9F3eD26147Db216Fd664;
    address constant BASE_POSM = 0x4B2C77d209D3405F41a037Ec6c77F7F5b8e2ca80;
    address constant PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;
    address constant CALLBACK_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    address constant EXPOSED_ROUTER = 0xf587f73dd937EA4C0f1A1baB7Cc804dA52464c7A; // the leader's router, on Unichain
    int24 constant ROUTER_LO = -6000;
    int24 constant ROUTER_HI = 6000;

    uint128 public constant POOL_LIQUIDITY = 4e18;
    uint128 public constant VAULT_ETH_WARNING = 0.0002 ether;
    uint96 public constant RESERVE_LOW = 0.5 ether;
    uint96 public constant RESERVE_CRITICAL = 0.2 ether;
    uint256 public constant VAULT_BASE_FUNDING = 1 ether; // 1 SBB
    uint256 public constant VAULT_ETH_FUNDING = 0.003 ether;

    // ------------------------------------------------------------------ helpers

    function _signer() internal view returns (uint256 pk, address who) {
        pk = vm.envUint("PRIVATE_KEY");
        who = vm.addr(pk);
        require(who == vm.envAddress("OPS_DEPLOYER"), "REFUSED: the key in the environment is not OPS_DEPLOYER's");
    }

    function _on(uint256 chain) internal view {
        require(block.chainid == chain, "REFUSED: this RPC is not the chain this step belongs on");
    }

    struct Venue {
        PoolKey key;
        IPoolManager pm;
        address posm;
        int24 lo;
        int24 hi;
    }

    /// @dev The pool this chain's pool steps work on. On both chains the base is currency0.
    function _venue() internal view returns (Venue memory v) {
        if (block.chainid == UNICHAIN) {
            v.key = PoolKey(Currency.wrap(SUB), Currency.wrap(SUA), 3000, 60, IHooks(address(0)));
            (v.pm, v.posm, v.lo, v.hi) = (IPoolManager(UNI_PM), UNI_POSM, -887_220, 887_220);
        } else if (block.chainid == BASE) {
            v.key = PoolKey(Currency.wrap(SBB), Currency.wrap(SBA), 3000, 1000, IHooks(address(0)));
            (v.pm, v.posm, v.lo, v.hi) = (IPoolManager(BASE_PM), BASE_POSM, -887_000, 887_000);
        } else {
            revert("REFUSED: no pool step on this chain");
        }
    }

    /// @dev The price the position is made at: the leader pool's own on Unichain; on Base, `ORIGIN_SQRT`, read from the
    ///      leader pool just before.
    function _price(Venue memory v) internal view returns (uint160 p) {
        if (block.chainid == UNICHAIN) {
            (p,,,) = v.pm.getSlot0(v.key.toId());
        } else {
            p = uint160(vm.envUint("ORIGIN_SQRT"));
        }
        require(p != 0, "REFUSED: no price");
    }

    /// @dev What the position takes, plus 1 percent.
    function _maxAmounts(Venue memory v, uint160 p) internal pure returns (uint256 max0, uint256 max1) {
        uint256 a0 = SqrtPriceMath.getAmount0Delta(p, TickMath.getSqrtPriceAtTick(v.hi), POOL_LIQUIDITY, true);
        uint256 a1 = SqrtPriceMath.getAmount1Delta(TickMath.getSqrtPriceAtTick(v.lo), p, POOL_LIQUIDITY, true);
        return (a0 * 101 / 100 + 1, a1 * 101 / 100 + 1);
    }

    function _mintData(Venue memory v, uint256 max0, uint256 max1, address to) internal view returns (bytes memory) {
        bytes[] memory params = new bytes[](2);
        params[0] =
            abi.encode(v.key, v.lo, v.hi, uint256(POOL_LIQUIDITY), uint128(max0), uint128(max1), to, bytes(""));
        params[1] = abi.encode(v.key.currency0, v.key.currency1);
        // MINT_POSITION (0x02), then SETTLE_PAIR (0x0d)
        return abi.encodeCall(
            IPositionManagerOps.modifyLiquidities,
            (abi.encode(abi.encodePacked(uint8(0x02), uint8(0x0d)), params), block.timestamp + 3600)
        );
    }

    // ------------------------------------------------------------------ retire the old pair

    function retireOldWatcher() external {
        _on(LASNA);
        (uint256 pk, address who) = _signer();
        IOldWatcher w = IOldWatcher(OLD_WATCHER);
        require(w.OWNER() == who, "REFUSED: not the old watcher's owner");
        require(!w.retired(), "REFUSED: already retired");
        vm.startBroadcast(pk);
        w.retire();
        vm.stopBroadcast();
        require(w.retired(), "did not retire");
    }

    function withdrawOldReserve() external {
        _on(LASNA);
        (uint256 pk, address who) = _signer();
        IOldWatcher w = IOldWatcher(OLD_WATCHER);
        require(w.OWNER() == who && w.retired(), "REFUSED: not the owner, or not retired yet");
        uint256 amount = OLD_WATCHER.balance;
        require(amount > 0, "REFUSED: nothing to withdraw");
        vm.startBroadcast(pk);
        w.withdrawReserve(amount);
        vm.stopBroadcast();
        require(OLD_WATCHER.balance == 0, "reserve left behind");
        console2.log("withdrawn from the old watcher (wei)", amount);
    }

    function freezeOldVault() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        IOldVault v = IOldVault(OLD_VAULT);
        require(v.owner() == who && v.enabled(), "REFUSED: not the owner, or already disabled");
        require(
            v.inventory(SBB, SBA) == 0 && v.totalCostBasis(SBB) == 0 && v.leaderPosition(SUA) == 0,
            "REFUSED: the old vault is not flat"
        );
        vm.startBroadcast(pk);
        v.setEnabled(false);
        vm.stopBroadcast();
        require(!v.enabled(), "still enabled");
    }

    function withdrawOldVaultBase() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        IOldVault v = IOldVault(OLD_VAULT);
        require(v.owner() == who && !v.enabled(), "REFUSED: not the owner, or not disabled yet");
        uint256 amount = IERC20Ops(SBB).balanceOf(OLD_VAULT);
        require(amount > 0, "REFUSED: nothing to withdraw");
        vm.startBroadcast(pk);
        v.withdraw(SBB, amount);
        vm.stopBroadcast();
        require(IERC20Ops(SBB).balanceOf(OLD_VAULT) == 0, "base left behind");
        console2.log("withdrawn from the old vault, SBB (wei)", amount);
    }

    function withdrawOldVaultEth() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        IOldVault v = IOldVault(OLD_VAULT);
        require(v.owner() == who && !v.enabled(), "REFUSED: not the owner, or not disabled yet");
        require(ICallbackProxy(CALLBACK_PROXY).debts(OLD_VAULT) == 0, "REFUSED: the old vault is in debt");
        uint256 amount = OLD_VAULT.balance;
        require(amount > 0, "REFUSED: nothing to withdraw");
        vm.startBroadcast(pk);
        v.withdraw(address(0), amount);
        vm.stopBroadcast();
        require(OLD_VAULT.balance == 0, "ETH left behind");
        console2.log("withdrawn from the old vault, ETH (wei)", amount);
    }

    // ------------------------------------------------------------------ token approvals (Unichain and Base)

    function approveBaseToken() external {
        _approve(true);
    }

    function approveTradedToken() external {
        _approve(false);
    }

    function _approve(bool first) internal {
        Venue memory v = _venue();
        (uint256 pk, address who) = _signer();
        (uint256 max0, uint256 max1) = _maxAmounts(v, _price(v));
        address token = Currency.unwrap(first ? v.key.currency0 : v.key.currency1);
        uint256 amount = first ? max0 : max1;
        require(IERC20Ops(token).balanceOf(who) >= amount, "REFUSED: not enough of the token");
        vm.startBroadcast(pk);
        IERC20Ops(token).approve(PERMIT2, amount);
        vm.stopBroadcast();
        require(IERC20Ops(token).allowance(who, PERMIT2) == amount, "allowance not set");
    }

    function permitBaseToken() external {
        _permit(true);
    }

    function permitTradedToken() external {
        _permit(false);
    }

    function _permit(bool first) internal {
        Venue memory v = _venue();
        (uint256 pk, address who) = _signer();
        (uint256 max0, uint256 max1) = _maxAmounts(v, _price(v));
        address token = Currency.unwrap(first ? v.key.currency0 : v.key.currency1);
        uint256 amount = first ? max0 : max1;
        require(IERC20Ops(token).allowance(who, PERMIT2) >= amount, "REFUSED: approve Permit2 first");
        vm.startBroadcast(pk);
        IPermit2Ops(PERMIT2).approve(token, v.posm, uint160(amount), uint48(block.timestamp + 1 days));
        vm.stopBroadcast();
        (uint160 allowed,,) = IPermit2Ops(PERMIT2).allowance(who, token, v.posm);
        require(allowed == amount, "Permit2 allowance not set");
    }

    // ------------------------------------------------------------------ the leader pool (Unichain)

    /// @notice Add a position only the deployer can remove, deepening the leader pool by `POOL_LIQUIDITY`.
    function mintLeaderPosition() external {
        _on(UNICHAIN);
        Venue memory v = _venue();
        (uint256 pk, address who) = _signer();
        uint160 p = _price(v);
        uint128 before_ = v.pm.getLiquidity(v.key.toId());
        require(before_ < POOL_LIQUIDITY, "REFUSED: the pool already holds this much: not minting twice");
        (uint256 max0, uint256 max1) = _maxAmounts(v, p);
        uint256 id = IPositionManagerOps(v.posm).nextTokenId();
        bytes memory data = _mintData(v, max0, max1, who);
        vm.startBroadcast(pk);
        (bool ok,) = v.posm.call(data);
        vm.stopBroadcast();
        require(ok, "mint failed");
        (uint160 after_,,,) = v.pm.getSlot0(v.key.toId());
        require(after_ == p, "the price moved");
        require(v.pm.getLiquidity(v.key.toId()) == before_ + POOL_LIQUIDITY, "unexpected pool liquidity");
        require(IPositionManagerOps(v.posm).ownerOf(id) == who, "unexpected position owner");
        console2.log("leader pool position id in this simulation", id);
    }

    /// @notice Remove the router-held position, which anyone could remove, to the deployer. Only after
    ///         `mintLeaderPosition`: `LEADER_NFT` names that position, and the pool is never left empty.
    function removeRouterPosition() external {
        _on(UNICHAIN);
        Venue memory v = _venue();
        (uint256 pk, address who) = _signer();
        uint256 id = vm.envUint("LEADER_NFT");
        require(
            IPositionManagerOps(v.posm).ownerOf(id) == who
                && IPositionManagerOps(v.posm).getPositionLiquidity(id) == POOL_LIQUIDITY,
            "REFUSED: LEADER_NFT is not the deployer's new position"
        );
        (uint128 held,,) =
            v.pm.getPositionInfo(v.key.toId(), EXPOSED_ROUTER, ROUTER_LO, ROUTER_HI, bytes32(0));
        require(held > 0, "REFUSED: the router holds nothing here");
        require(v.pm.getLiquidity(v.key.toId()) == POOL_LIQUIDITY + held, "REFUSED: unexpected pool liquidity");
        (uint160 p,,,) = v.pm.getSlot0(v.key.toId());
        uint256 wrapped;
        unchecked {
            wrapped = uint256(-int256(uint256(held))); // the router reads this as `-held`
        }
        uint256 b0 = IERC20Ops(SUB).balanceOf(who);
        uint256 b1 = IERC20Ops(SUA).balanceOf(who);
        vm.startBroadcast(pk);
        IExposedRouter(EXPOSED_ROUTER).addLiquidity(v.key, ROUTER_LO, ROUTER_HI, wrapped);
        vm.stopBroadcast();
        (uint160 after_,,,) = v.pm.getSlot0(v.key.toId());
        require(after_ == p, "the price moved");
        require(v.pm.getLiquidity(v.key.toId()) == POOL_LIQUIDITY, "unexpected pool liquidity");
        require(IERC20Ops(SUB).balanceOf(who) > b0 && IERC20Ops(SUA).balanceOf(who) > b1, "nothing came back");
    }

    // ------------------------------------------------------------------ the new Base pool

    /// @notice Initialize the new pool at `ORIGIN_SQRT` and mint the deployer's position, in one transaction.
    function createBasePool() external {
        _on(BASE);
        Venue memory v = _venue();
        (uint256 pk, address who) = _signer();
        uint160 p = _price(v);
        (uint160 existing,,,) = v.pm.getSlot0(v.key.toId());
        require(existing == 0, "REFUSED: the pool already exists: check its price before doing anything");
        (uint256 max0, uint256 max1) = _maxAmounts(v, p);
        uint256 id = IPositionManagerOps(v.posm).nextTokenId();
        bytes[] memory calls = new bytes[](2);
        calls[0] = abi.encodeCall(IPositionManagerOps.initializePool, (v.key, p));
        calls[1] = _mintData(v, max0, max1, who);
        vm.startBroadcast(pk);
        IPositionManagerOps(v.posm).multicall(calls);
        vm.stopBroadcast();
        (uint160 after_,,,) = v.pm.getSlot0(v.key.toId());
        require(after_ == p, "the pool is not at the requested price");
        require(v.pm.getLiquidity(v.key.toId()) == POOL_LIQUIDITY, "unexpected pool liquidity");
        require(IPositionManagerOps(v.posm).ownerOf(id) == who, "unexpected position owner");
        console2.log("Base pool position id in this simulation", id);
    }

    // ------------------------------------------------------------------ thresholds and funding of the new pair

    function _newVault(address who) internal view returns (INewVault v) {
        v = INewVault(vm.envAddress("VAULT"));
        require(v.owner() == who, "REFUSED: not the new vault's owner");
        require(v._CALLBACK_SENDER() == vm.envAddress("WATCHER"), "REFUSED: VAULT does not accept WATCHER");
        require(!v.enabled(), "REFUSED: the vault is already enabled");
    }

    /// @dev The vault holds no ETH yet, so this emits one `EthLow`; the first delivery after funding re-arms the signal.
    function setVaultEthWarning() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        INewVault v = _newVault(who);
        require(v.ethLowThreshold() == 0, "REFUSED: already set");
        vm.startBroadcast(pk);
        v.setEthLowThreshold(VAULT_ETH_WARNING);
        vm.stopBroadcast();
        require(v.ethLowThreshold() == VAULT_ETH_WARNING, "threshold not set");
    }

    function setReserveWarnings() external {
        _on(LASNA);
        (uint256 pk, address who) = _signer();
        INewWatcher w = INewWatcher(vm.envAddress("WATCHER"));
        require(w.OWNER() == who, "REFUSED: not the new watcher's owner");
        require(w.reserveLowThreshold() == 0, "REFUSED: already set");
        vm.startBroadcast(pk);
        w.setReserveThresholds(RESERVE_LOW, RESERVE_CRITICAL);
        vm.stopBroadcast();
        require(
            w.reserveLowThreshold() == RESERVE_LOW && w.reserveCriticalThreshold() == RESERVE_CRITICAL,
            "thresholds not set"
        );
    }

    function fundVaultBase() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        address v = address(_newVault(who));
        require(IERC20Ops(SBB).balanceOf(v) == 0, "REFUSED: the vault already holds base: not funding twice");
        vm.startBroadcast(pk);
        IERC20Ops(SBB).transfer(v, VAULT_BASE_FUNDING);
        vm.stopBroadcast();
        require(IERC20Ops(SBB).balanceOf(v) == VAULT_BASE_FUNDING, "base not received");
    }

    function fundVaultEth() external {
        _on(BASE);
        (uint256 pk, address who) = _signer();
        address v = address(_newVault(who));
        require(v.balance == 0, "REFUSED: the vault already holds ETH: not funding twice");
        vm.startBroadcast(pk);
        (bool ok,) = v.call{value: VAULT_ETH_FUNDING}("");
        vm.stopBroadcast();
        require(ok && v.balance == VAULT_ETH_FUNDING, "ETH not received");
    }
}
