// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

/// @notice The subset of ERC20 that Mooch reads.
interface IERC20Min {
    function balanceOf(address account) external view returns (uint256);
    function decimals() external view returns (uint8);
}
