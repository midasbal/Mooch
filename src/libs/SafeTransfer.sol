// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

/// @notice ERC20 transfer that tolerates tokens which return nothing (for example USDT) and rejects calls to non-contracts.
library SafeTransfer {
    error TransferFailed(address token);

    function safeTransfer(address token, address to, uint256 amount) internal {
        (bool ok, bytes memory ret) = token.call(abi.encodeWithSelector(0xa9059cbb, to, amount)); // transfer(address,uint256)
        if (!ok) revert TransferFailed(token);
        if (ret.length == 0) {
            if (token.code.length == 0) revert TransferFailed(token);
        } else if (!abi.decode(ret, (bool))) {
            revert TransferFailed(token);
        }
    }
}
