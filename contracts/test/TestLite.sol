// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Minimal cheatcode interface (subset of forge-std's Vm) so the test
///         suite builds with a bare Foundry install — no external libraries.
interface Vm {
    function prank(address msgSender) external;
    function warp(uint256 newTimestamp) external;
    function deal(address account, uint256 newBalance) external;
    function expectRevert(bytes4 revertData) external;
    function expectRevert() external;
}

/// @notice Tiny assertion harness. A failed assertion reverts, which fails
///         the Foundry test — same net effect as forge-std's asserts.
abstract contract TestLite {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function assertTrue(bool cond, string memory what) internal pure {
        if (!cond) revert(string.concat("assertTrue failed: ", what));
    }

    function assertEq(uint256 a, uint256 b, string memory what) internal pure {
        if (a != b) {
            revert(string.concat("assertEq failed: ", what, " (", _toString(a), " != ", _toString(b), ")"));
        }
    }

    function assertEq(address a, address b, string memory what) internal pure {
        if (a != b) revert(string.concat("assertEq(address) failed: ", what));
    }

    function assertEq(string memory a, string memory b, string memory what) internal pure {
        if (keccak256(bytes(a)) != keccak256(bytes(b))) {
            revert(string.concat("assertEq(string) failed: ", what, " ('", a, "' != '", b, "')"));
        }
    }

    function _toString(uint256 v) internal pure returns (string memory) {
        if (v == 0) return "0";
        uint256 digits;
        uint256 t = v;
        while (t > 0) {
            digits++;
            t /= 10;
        }
        bytes memory buf = new bytes(digits);
        while (v > 0) {
            buf[--digits] = bytes1(uint8(48 + (v % 10)));
            v /= 10;
        }
        return string(buf);
    }
}
