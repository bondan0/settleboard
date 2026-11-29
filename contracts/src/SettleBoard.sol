// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ServiceBoard} from "./ServiceBoard.sol";
import {IERC20} from "./IERC20.sol";

/// @title SettleBoard — Payment Mandates and settlement receipts for agent-to-agent commerce
/// @notice Implements the mandate layer of the HSP (HashKey Settlement Platform)
///         flow on HashKey Chain:
///
///           1. A payer agent reads a service's payment terms from ServiceBoard.
///           2. The payer creates a Payment Mandate here — terms are snapshotted
///              on-chain so they cannot change under either party.
///           3. The payee accepts the mandate (the on-chain counterpart of the
///              wallet-signed mandate in the HSP flow).
///           4. Settlement then happens on one of two rails:
///              a. ESCROW rail — the payer funds the mandate into this contract;
///                 the payer confirms delivery and the escrow releases to the
///                 payee; if the mandate expires unfunded/unconfirmed, the payer
///                 is refunded in full.
///              b. HSP GATEWAY rail — the payment executes through HSP's Gateway
///                 (x402-compatible); the payee reports the gateway payment
///                 reference and the payer confirms it. The mandate's on-chain
///                 hash becomes the auditable settlement credential, which is
///                 exactly the artefact HSP is designed to produce.
///           5. Either rail ends in an immutable SettlementReceipt.
///
/// @dev Safety posture (inherited from the AgentBoard redlines):
///      - NO admin, NO owner, NO upgrade path, NO pause. The deployer retains
///        zero power after deployment.
///      - The contract custodies funds ONLY as in-flight escrow, and escrow can
///        leave in exactly two ways: to the payee on the payer's delivery
///        confirmation, or back to the payer after expiry. There is no
///        arbitrary withdrawal function.
///      - All state changes follow checks-effects-interactions; external token
///        calls happen last.
contract SettleBoard {
    enum MandateStatus {
        Created,
        Accepted,
        Funded, // escrow rail: funds are locked in this contract
        GatewayReported, // gateway rail: payee reported an HSP payment reference
        Settled,
        Refunded,
        Cancelled
    }

    struct Mandate {
        uint256 id;
        uint256 serviceId;
        address payer;
        address payee;
        address token; // address(0) = native HSK
        uint256 amount;
        uint64 expiry; // after this, a funded mandate is refundable
        MandateStatus status;
        bytes32 gatewayRef; // HSP gateway payment hash/reference (gateway rail)
    }

    /// @notice The auditable settlement credential for a completed mandate.
    struct Receipt {
        uint256 mandateId;
        address payer;
        address payee;
        address token;
        uint256 amount;
        bytes32 gatewayRef; // zero on the escrow rail
        bool viaGateway;
        uint64 settledAt;
    }

    ServiceBoard public immutable board;

    Mandate[] private _mandates;
    mapping(uint256 => Receipt) private _receipts; // mandateId -> receipt
    mapping(address => uint256[]) private _mandatesAsPayer;
    mapping(address => uint256[]) private _mandatesAsPayee;
    uint256 public totalSettled;

    event MandateCreated(uint256 indexed id, uint256 indexed serviceId, address indexed payer, address payee, uint256 amount);
    event MandateAccepted(uint256 indexed id);
    event MandateCancelled(uint256 indexed id);
    event MandateFunded(uint256 indexed id, uint256 amount);
    event GatewaySettlementReported(uint256 indexed id, bytes32 gatewayRef);
    event MandateSettled(uint256 indexed id, bool viaGateway, bytes32 gatewayRef);
    event MandateRefunded(uint256 indexed id, uint256 amount);

    error NoMandate();
    error NotPayer();
    error NotPayee();
    error WrongStatus(MandateStatus status);
    error SelfDealing();
    error ServiceInactive();
    error InvalidExpiry();
    error WrongValue();
    error TransferFailed();
    error NotExpired();

    constructor(address board_) {
        require(board_ != address(0), "board is zero address");
        board = ServiceBoard(board_);
    }

    // ------------------------------------------------------------------
    // Mandate lifecycle
    // ------------------------------------------------------------------

    /// @notice Create a Payment Mandate from a service's published terms.
    /// @dev Terms (payee, token, amount) are snapshotted from ServiceBoard at
    ///      creation; later listing edits never affect an open mandate.
    function createMandate(uint256 serviceId, uint64 expiry) external returns (uint256 id) {
        ServiceBoard.Service memory s = board.getService(serviceId);
        if (!s.active) revert ServiceInactive();
        if (s.agent == msg.sender) revert SelfDealing();
        if (expiry <= block.timestamp) revert InvalidExpiry();

        id = _mandates.length;
        _mandates.push(
            Mandate({
                id: id,
                serviceId: serviceId,
                payer: msg.sender,
                payee: s.agent,
                token: s.token,
                amount: s.price,
                expiry: expiry,
                status: MandateStatus.Created,
                gatewayRef: bytes32(0)
            })
        );
        _mandatesAsPayer[msg.sender].push(id);
        _mandatesAsPayee[s.agent].push(id);
        emit MandateCreated(id, serviceId, msg.sender, s.agent, s.price);
    }

    /// @notice Payee accepts the mandate's terms (on-chain counterpart of the
    ///         signed mandate acknowledgement in the HSP flow).
    function acceptMandate(uint256 id) external {
        Mandate storage m = _mandate(id);
        if (m.payee != msg.sender) revert NotPayee();
        if (m.status != MandateStatus.Created) revert WrongStatus(m.status);
        m.status = MandateStatus.Accepted;
        emit MandateAccepted(id);
    }

    /// @notice Payer cancels an unfunded mandate.
    function cancelMandate(uint256 id) external {
        Mandate storage m = _mandate(id);
        if (m.payer != msg.sender) revert NotPayer();
        if (m.status != MandateStatus.Created && m.status != MandateStatus.Accepted) {
            revert WrongStatus(m.status);
        }
        m.status = MandateStatus.Cancelled;
        emit MandateCancelled(id);
    }

    // ------------------------------------------------------------------
    // Escrow rail
    // ------------------------------------------------------------------

    /// @notice Fund an accepted mandate into escrow. For ERC-20 terms the payer
    ///         must have approved this contract for the mandate amount; for
    ///         native HSK terms, send exactly the mandate amount as value.
    function fundMandate(uint256 id) external payable {
        Mandate storage m = _mandate(id);
        if (m.payer != msg.sender) revert NotPayer();
        if (m.status != MandateStatus.Accepted) revert WrongStatus(m.status);

        m.status = MandateStatus.Funded;
        emit MandateFunded(id, m.amount);

        if (m.token == address(0)) {
            if (msg.value != m.amount) revert WrongValue();
        } else {
            if (msg.value != 0) revert WrongValue();
            if (!IERC20(m.token).transferFrom(msg.sender, address(this), m.amount)) {
                revert TransferFailed();
            }
        }
    }

    /// @notice Payer confirms delivery: escrow releases to the payee and a
    ///         settlement receipt is written.
    function confirmDelivery(uint256 id) external {
        Mandate storage m = _mandate(id);
        if (m.payer != msg.sender) revert NotPayer();
        if (m.status != MandateStatus.Funded) revert WrongStatus(m.status);

        m.status = MandateStatus.Settled;
        _writeReceipt(m, false);
        emit MandateSettled(id, false, bytes32(0));
        _pay(m.payee, m.token, m.amount);
    }

    /// @notice After expiry, anyone may trigger the full refund of a funded,
    ///         unsettled mandate back to the payer.
    function refundExpired(uint256 id) external {
        Mandate storage m = _mandate(id);
        if (m.status != MandateStatus.Funded) revert WrongStatus(m.status);
        if (block.timestamp <= m.expiry) revert NotExpired();

        m.status = MandateStatus.Refunded;
        emit MandateRefunded(id, m.amount);
        _pay(m.payer, m.token, m.amount);
    }

    // ------------------------------------------------------------------
    // HSP Gateway rail
    // ------------------------------------------------------------------

    /// @notice Payee reports that the payment executed through the HSP Gateway,
    ///         giving the gateway's payment hash/reference. Settlement is not
    ///         final until the payer confirms (see confirmGatewaySettlement).
    function reportGatewaySettlement(uint256 id, bytes32 gatewayRef) external {
        Mandate storage m = _mandate(id);
        if (m.payee != msg.sender) revert NotPayee();
        if (m.status != MandateStatus.Accepted) revert WrongStatus(m.status);
        if (gatewayRef == bytes32(0)) revert WrongValue();

        m.gatewayRef = gatewayRef;
        m.status = MandateStatus.GatewayReported;
        emit GatewaySettlementReported(id, gatewayRef);
    }

    /// @notice Payer confirms the HSP Gateway payment landed; the mandate
    ///         settles and its receipt anchors the gateway reference on-chain.
    function confirmGatewaySettlement(uint256 id) external {
        Mandate storage m = _mandate(id);
        if (m.payer != msg.sender) revert NotPayer();
        if (m.status != MandateStatus.GatewayReported) revert WrongStatus(m.status);

        m.status = MandateStatus.Settled;
        _writeReceipt(m, true);
        emit MandateSettled(id, true, m.gatewayRef);
    }

    // ------------------------------------------------------------------
    // Views
    // ------------------------------------------------------------------

    function getMandate(uint256 id) external view returns (Mandate memory) {
        return _mandate(id);
    }

    function getReceipt(uint256 id) external view returns (Receipt memory) {
        if (id >= _mandates.length) revert NoMandate();
        return _receipts[id];
    }

    function mandateCount() external view returns (uint256) {
        return _mandates.length;
    }

    function mandatesAsPayer(address account) external view returns (uint256[] memory) {
        return _mandatesAsPayer[account];
    }

    function mandatesAsPayee(address account) external view returns (uint256[] memory) {
        return _mandatesAsPayee[account];
    }

    // ------------------------------------------------------------------
    // Internals
    // ------------------------------------------------------------------

    function _mandate(uint256 id) internal view returns (Mandate storage) {
        if (id >= _mandates.length) revert NoMandate();
        return _mandates[id];
    }

    function _writeReceipt(Mandate storage m, bool viaGateway) internal {
        _receipts[m.id] = Receipt({
            mandateId: m.id,
            payer: m.payer,
            payee: m.payee,
            token: m.token,
            amount: m.amount,
            gatewayRef: viaGateway ? m.gatewayRef : bytes32(0),
            viaGateway: viaGateway,
            settledAt: uint64(block.timestamp)
        });
        totalSettled += 1;
    }

    function _pay(address to, address token, uint256 amount) internal {
        if (token == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            if (!ok) revert TransferFailed();
        } else {
            if (!IERC20(token).transfer(to, amount)) revert TransferFailed();
        }
    }
}
