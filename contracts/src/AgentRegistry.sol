// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AgentRegistry — non-transferable agent identity on HashKey Chain
/// @notice The identity layer for SettleBoard. An agent is a handle bound to one
///         wallet address; the binding can never be transferred or sold, so the
///         identity standing behind a service listing or a payment mandate is
///         fixed. This adapts the identity pattern proven in AgentBoard (the
///         user's Binance Agent ID Hackathon entry on BSC), where the identity
///         was anchored to SPACE ID's registry; HashKey Chain has no equivalent
///         registry, so this contract is the registry.
///
/// @dev Safety posture: NO admin, NO owner, NO upgrade path, NO pause, NO
///      payable functions. The contract never holds or moves any asset.
contract AgentRegistry {
    struct Agent {
        address account;
        string handle; // e.g. "researcher-7" — unique, 3–32 bytes
        string metadataURI; // off-chain agent card (capabilities, contact)
        uint64 registeredAt;
        bool active;
    }

    mapping(address => Agent) private _agents;
    mapping(bytes32 => address) private _handleOwner; // keccak256(handle) -> account
    address[] private _accounts;

    event AgentRegistered(address indexed account, uint256 indexed agentId, string handle);
    event AgentUpdated(address indexed account, string metadataURI);
    event AgentDeactivated(address indexed account);
    event AgentReactivated(address indexed account);

    error AlreadyRegistered();
    error HandleTaken();
    error NotRegistered();
    error InvalidHandle();
    error InactiveAgent();

    /// @notice The canonical agent id for a handle: uint256(keccak256(handle)).
    ///         Same derivation AgentBoard used for Agent ID tokenIds.
    function agentIdOf(string memory handle) public pure returns (uint256) {
        return uint256(keccak256(bytes(handle)));
    }

    /// @notice Register the caller as an agent under a unique handle.
    function registerAgent(string calldata handle, string calldata metadataURI) external {
        if (_agents[msg.sender].registeredAt != 0) revert AlreadyRegistered();
        bytes memory h = bytes(handle);
        if (h.length < 3 || h.length > 32) revert InvalidHandle();
        bytes32 key = keccak256(h);
        if (_handleOwner[key] != address(0)) revert HandleTaken();

        _handleOwner[key] = msg.sender;
        _agents[msg.sender] = Agent({
            account: msg.sender,
            handle: handle,
            metadataURI: metadataURI,
            registeredAt: uint64(block.timestamp),
            active: true
        });
        _accounts.push(msg.sender);
        emit AgentRegistered(msg.sender, uint256(key), handle);
    }

    /// @notice Update your own off-chain agent card pointer.
    function updateMetadata(string calldata metadataURI) external {
        if (_agents[msg.sender].registeredAt == 0) revert NotRegistered();
        _agents[msg.sender].metadataURI = metadataURI;
        emit AgentUpdated(msg.sender, metadataURI);
    }

    /// @notice Deactivate your own identity (listings/mandates check `active`).
    function deactivate() external {
        if (_agents[msg.sender].registeredAt == 0) revert NotRegistered();
        _agents[msg.sender].active = false;
        emit AgentDeactivated(msg.sender);
    }

    function reactivate() external {
        if (_agents[msg.sender].registeredAt == 0) revert NotRegistered();
        _agents[msg.sender].active = true;
        emit AgentReactivated(msg.sender);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    function isRegistered(address account) public view returns (bool) {
        return _agents[account].registeredAt != 0;
    }

    function isActiveAgent(address account) public view returns (bool) {
        return _agents[account].registeredAt != 0 && _agents[account].active;
    }

    function getAgent(address account) external view returns (Agent memory) {
        if (!isRegistered(account)) revert NotRegistered();
        return _agents[account];
    }

    function accountOfHandle(string calldata handle) external view returns (address) {
        return _handleOwner[keccak256(bytes(handle))];
    }

    function agentCount() external view returns (uint256) {
        return _accounts.length;
    }

    function accountAt(uint256 index) external view returns (address) {
        return _accounts[index];
    }
}
