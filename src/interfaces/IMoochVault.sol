// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

// Provenance: how a swap was recognised, carried in the callback so a vault can later treat weaker evidence more strictly.
// Versioned: new values are only ever appended, and 0 means "unspecified" and is never sent by a watcher. The callback
// carries a plain uint8 rather than an enum so an older vault never reverts when a newer watcher sends a value it does
// not know.
uint8 constant PROVENANCE_DIRECT = 1; // retired: legs confirmed by the pool's own Swap log. No watcher sends it any more; kept so old events decode
uint8 constant PROVENANCE_LEGS = 2; // exactly one OUT leg and one IN leg of different tokens, both directly against the PoolManager, no Swap log

/// @title IMoochVault
/// @notice The callback surface a MoochWatcher drives. Shared so the watcher's payload and the vault's entrypoint cannot drift apart.
interface IMoochVault {
    /// @notice Mirror a swap the leader made on the origin chain.
    /// @param reactive Callback sender. The first argument is a placeholder (address(0)) that the Reactive system overwrites with the reactive contract's address.
    /// @param leaderTx Hash of the leader's origin-chain transaction. Used as the idempotency key.
    /// @param leader The leader wallet that made the swap.
    /// @param tokenSold Origin-chain token the leader sold.
    /// @param tokenBought Origin-chain token the leader bought.
    /// @param amountSold Amount the leader sold, in origin token units.
    /// @param amountBought Amount the leader received, in origin token units. Together with `amountSold` this is the leader's fill price.
    /// @param provenance How the swap was detected (see `PROVENANCE_LEGS`). The vault records it in its events.
    function mirror(
        address reactive,
        bytes32 leaderTx,
        address leader,
        address tokenSold,
        address tokenBought,
        uint256 amountSold,
        uint256 amountBought,
        uint8 provenance
    ) external;
}
