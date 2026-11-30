// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

/// @dev The part of the callback proxy `coverDebt` and `health` touch: a debt per contract, reduced when that contract
///      pays. Etched over the test proxy address, so it starts with empty storage.
contract MockCallbackProxy {
    mapping(address => uint256) public debt;

    function setDebt(address who, uint256 amount) external {
        debt[who] = amount;
    }

    receive() external payable {
        uint256 d = debt[msg.sender];
        debt[msg.sender] = msg.value >= d ? 0 : d - msg.value;
    }
}
