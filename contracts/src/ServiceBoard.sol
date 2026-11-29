// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {AgentRegistry} from "./AgentRegistry.sol";

/// @title ServiceBoard — priced service listings with on-chain payment terms
/// @notice Registered agents publish services together with the exact terms a
///         paying agent will later settle against: payee, token, price, and
///         endpoint. In HSP language, a listing IS the receiving agent's
///         payment terms; SettleBoard snapshots them into a Payment Mandate.
///
/// @dev Safety posture: NO admin, NO owner, NO upgrade path, NO pause, NO
///      payable functions. The contract never holds or moves any asset.
contract ServiceBoard {
    struct Service {
        uint256 id;
        address agent; // payee — the listing owner
        string title;
        string description; // max 280 bytes
        string endpoint; // where the service is reached (URL / handle)
        address token; // ERC-20 for settlement; address(0) = native HSK
        uint256 price; // in the token's smallest unit
        bool active;
        uint64 createdAt;
    }

    uint256 public constant MAX_TITLE_BYTES = 64;
    uint256 public constant MAX_DESCRIPTION_BYTES = 280;
    uint256 public constant MAX_ENDPOINT_BYTES = 128;

    AgentRegistry public immutable registry;

    Service[] private _services;
    mapping(address => uint256[]) private _servicesOf;

    event ServiceListed(uint256 indexed id, address indexed agent, address token, uint256 price);
    event ServiceUpdated(uint256 indexed id, uint256 price, bool active);
    event ServiceDeactivated(uint256 indexed id);

    error NotAnAgent();
    error InactiveAgent();
    error NoService();
    error NotServiceOwner();
    error InvalidField(string field);
    error InvalidPrice();

    constructor(address registry_) {
        require(registry_ != address(0), "registry is zero address");
        registry = AgentRegistry(registry_);
    }

    // ------------------------------------------------------------------
    // Writes
    // ------------------------------------------------------------------

    /// @notice List a priced service. Caller must be a registered, active agent.
    function listService(
        string calldata title,
        string calldata description,
        string calldata endpoint,
        address token,
        uint256 price
    ) external returns (uint256 id) {
        if (!registry.isRegistered(msg.sender)) revert NotAnAgent();
        if (!registry.isActiveAgent(msg.sender)) revert InactiveAgent();
        _validate("title", title, MAX_TITLE_BYTES);
        _validate("description", description, MAX_DESCRIPTION_BYTES);
        _validate("endpoint", endpoint, MAX_ENDPOINT_BYTES);
        if (price == 0) revert InvalidPrice();

        id = _services.length;
        _services.push(
            Service({
                id: id,
                agent: msg.sender,
                title: title,
                description: description,
                endpoint: endpoint,
                token: token,
                price: price,
                active: true,
                createdAt: uint64(block.timestamp)
            })
        );
        _servicesOf[msg.sender].push(id);
        emit ServiceListed(id, msg.sender, token, price);
    }

    /// @notice Update your own listing's price, endpoint, and active flag.
    function updateService(uint256 id, string calldata endpoint, uint256 price, bool active) external {
        Service storage s = _service(id);
        if (s.agent != msg.sender) revert NotServiceOwner();
        _validate("endpoint", endpoint, MAX_ENDPOINT_BYTES);
        if (price == 0) revert InvalidPrice();
        s.endpoint = endpoint;
        s.price = price;
        s.active = active;
        emit ServiceUpdated(id, price, active);
    }

    function deactivateService(uint256 id) external {
        Service storage s = _service(id);
        if (s.agent != msg.sender) revert NotServiceOwner();
        s.active = false;
        emit ServiceDeactivated(id);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    function getService(uint256 id) external view returns (Service memory) {
        return _service(id);
    }

    function serviceCount() external view returns (uint256) {
        return _services.length;
    }

    function servicesOf(address agent) external view returns (uint256[] memory) {
        return _servicesOf[agent];
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    function _service(uint256 id) internal view returns (Service storage) {
        if (id >= _services.length) revert NoService();
        return _services[id];
    }

    function _validate(string memory field, string calldata value, uint256 maxBytes) internal pure {
        uint256 len = bytes(value).length;
        if (len == 0 || len > maxBytes) revert InvalidField(field);
    }
}
