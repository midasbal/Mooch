// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.29;

import {ISystemContract} from "reactive-lib-omni/interfaces/ISystemContract.sol";

/// @dev Stand-in for the Reactive system contract. Tests etch its runtime code at the canonical address
///      0x8888888888888888888888888888888888888888 and then read back what a reactive contract subscribed to and requested.
contract MockSystem is ISystemContract {
    struct Sub {
        uint256 chainId;
        address contract_;
        uint256 topic0;
        uint256 topic1;
        uint256 topic2;
        uint256 topic3;
    }

    struct Cb {
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        bytes payload;
    }

    Sub[] internal _subs;
    Cb[] internal _cbs;

    function subscribe(uint256 chainId_, address contract_, uint256 t0, uint256 t1, uint256 t2, uint256 t3) external {
        _subs.push(Sub(chainId_, contract_, t0, t1, t2, t3));
    }

    uint256 public unsubCount;

    /// @dev Removes the matching active subscription, so tests can check exactly which subscriptions remain.
    function unsubscribe(uint256 chainId_, address contract_, uint256 t0, uint256 t1, uint256 t2, uint256 t3) external {
        for (uint256 i = 0; i < _subs.length; i++) {
            Sub memory x = _subs[i];
            if (
                x.chainId == chainId_ && x.contract_ == contract_ && x.topic0 == t0 && x.topic1 == t1 && x.topic2 == t2
                    && x.topic3 == t3
            ) {
                _subs[i] = _subs[_subs.length - 1];
                _subs.pop();
                unsubCount++;
                return;
            }
        }
        revert("no such subscription");
    }

    function requestCallback(CallbackVersion, bytes memory) external pure {
        revert("unused");
    }

    function requestCallbackV_1_0(CallbackConfiguration_V_1_0 memory c) external {
        _cbs.push(Cb(c.chainId, c.recipient, c.gasLimit, c.payload));
    }

    /// @dev Zero unless a test sets it. A payment from the indebted contract reduces it, as the system's does.
    mapping(address => uint256) public debt;

    function setDebt(address who, uint256 amount) external {
        debt[who] = amount;
    }

    receive() external payable {
        uint256 d = debt[msg.sender];
        if (d != 0) debt[msg.sender] = msg.value >= d ? 0 : d - msg.value;
    }

    function subCount() external view returns (uint256) {
        return _subs.length;
    }

    function subAt(uint256 i) external view returns (Sub memory) {
        return _subs[i];
    }

    function cbCount() external view returns (uint256) {
        return _cbs.length;
    }

    function cbAt(uint256 i) external view returns (Cb memory) {
        return _cbs[i];
    }
}
