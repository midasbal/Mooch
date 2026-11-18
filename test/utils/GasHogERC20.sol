// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {MockERC20} from "./MockERC20.sol";

/// @dev An ERC20 whose `transfer` burns a fixed amount of gas first, standing in for the heavy tokens (compliance hooks,
///      vote checkpoints) found on the real testnet whose transfers alone cost hundreds of thousands of gas.
contract GasHogERC20 is MockERC20 {
    uint256 public burn;

    constructor(string memory n, string memory s, uint8 d, uint256 burn_) MockERC20(n, s, d) {
        burn = burn_;
    }

    function setBurn(uint256 b) external {
        burn = b;
    }

    function transfer(address to, uint256 amount) external override returns (bool) {
        uint256 start = gasleft();
        while (start - gasleft() < burn) {}
        _move(msg.sender, to, amount);
        return true;
    }
}
