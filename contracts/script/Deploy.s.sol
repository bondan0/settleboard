// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AgentRegistry} from "../src/AgentRegistry.sol";
import {ServiceBoard} from "../src/ServiceBoard.sol";
import {SettleBoard} from "../src/SettleBoard.sol";

/// @notice Minimal broadcast cheatcodes (subset of forge-std's Vm) so this
///         script builds with a bare Foundry install — no external libraries.
interface BroadcastVm {
    function startBroadcast() external;
    function stopBroadcast() external;
}

/// @notice Deploys the SettleBoard suite: AgentRegistry -> ServiceBoard -> SettleBoard.
/// Usage:
///   export DEPLOYER_KEY=0x...   (throwaway testnet key lives in ../../.keys/)
///   forge script script/Deploy.s.sol --rpc-url hsk_testnet --broadcast --private-key $DEPLOYER_KEY
///   forge script script/Deploy.s.sol --rpc-url hsk_mainnet --broadcast --private-key $DEPLOYER_KEY
contract Deploy {
    BroadcastVm internal constant VM = BroadcastVm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    function run() external returns (AgentRegistry registry, ServiceBoard board, SettleBoard settle) {
        VM.startBroadcast();
        registry = new AgentRegistry();
        board = new ServiceBoard(address(registry));
        settle = new SettleBoard(address(board));
        VM.stopBroadcast();
    }
}
