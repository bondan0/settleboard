// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TestLite} from "./TestLite.sol";
import {MockERC20} from "./MockERC20.sol";
import {AgentRegistry} from "../src/AgentRegistry.sol";
import {ServiceBoard} from "../src/ServiceBoard.sol";
import {SettleBoard} from "../src/SettleBoard.sol";

/// @notice End-to-end tests for the SettleBoard suite: identity -> listings ->
///         mandates -> escrow settlement, gateway settlement, refunds, and the
///         unauthorized/wrong-state reverts that guard them.
contract SettleBoardTest is TestLite {
    AgentRegistry internal registry;
    ServiceBoard internal board;
    SettleBoard internal settle;
    MockERC20 internal usd;

    address internal payee = address(0xA11CE);
    address internal payer = address(0xB0B);
    address internal stranger = address(0xD00D);

    uint256 internal constant PRICE = 250_000; // 0.25 mUSD (6 decimals)
    uint256 internal serviceId;

    function setUp() public {
        registry = new AgentRegistry();
        board = new ServiceBoard(address(registry));
        settle = new SettleBoard(address(board));
        usd = new MockERC20();

        vm.prank(payee);
        registry.registerAgent("data-oracle-7", "ipfs://agent-card/data-oracle-7");
        vm.prank(payer);
        registry.registerAgent("buyer-bot", "ipfs://agent-card/buyer-bot");

        vm.prank(payee);
        serviceId = board.listService(
            "Market data snapshot",
            "One-off structured market-data snapshot for agent strategies.",
            "https://agents.example/data-oracle-7",
            address(usd),
            PRICE
        );

        usd.mint(payer, 1_000_000);
        vm.prank(payer);
        usd.approve(address(settle), type(uint256).max);
    }

    // ---------------------------------------------------------------
    // Identity & listings
    // ---------------------------------------------------------------

    function test_agentIdDerivation() public {
        assertEq(
            registry.agentIdOf("data-oracle-7"),
            uint256(keccak256(bytes("data-oracle-7"))),
            "agentId == uint256(keccak256(handle))"
        );
        assertEq(registry.accountOfHandle("data-oracle-7"), payee, "handle resolves to payee");
        assertEq(registry.agentCount(), 2, "two agents registered");
    }

    function test_duplicateHandleReverts() public {
        vm.prank(stranger);
        vm.expectRevert(AgentRegistry.HandleTaken.selector);
        registry.registerAgent("data-oracle-7", "ipfs://x");
    }

    function test_unregisteredCannotList() public {
        vm.prank(stranger);
        vm.expectRevert(ServiceBoard.NotAnAgent.selector);
        board.listService("T", "D", "https://x.example", address(usd), 1);
    }

    function test_listingTerms() public {
        ServiceBoard.Service memory s = board.getService(serviceId);
        assertEq(s.agent, payee, "listing payee");
        assertEq(s.token, address(usd), "listing token");
        assertEq(s.price, PRICE, "listing price");
        assertTrue(s.active, "listing active");
    }

    // ---------------------------------------------------------------
    // Escrow rail — happy path
    // ---------------------------------------------------------------

    function _acceptedMandate() internal returns (uint256 id) {
        vm.prank(payer);
        id = settle.createMandate(serviceId, uint64(block.timestamp + 1 days));
        vm.prank(payee);
        settle.acceptMandate(id);
    }

    function test_escrowHappyPath() public {
        uint256 id = _acceptedMandate();

        // Terms are snapshotted onto the mandate.
        SettleBoard.Mandate memory m = settle.getMandate(id);
        assertEq(m.payee, payee, "mandate payee snapshot");
        assertEq(m.amount, PRICE, "mandate amount snapshot");
        assertEq(uint256(m.status), uint256(SettleBoard.MandateStatus.Accepted), "status accepted");

        vm.prank(payer);
        settle.fundMandate(id);
        assertEq(usd.balanceOf(address(settle)), PRICE, "escrow holds the price");
        assertEq(usd.balanceOf(payer), 1_000_000 - PRICE, "payer debited");

        vm.prank(payer);
        settle.confirmDelivery(id);
        assertEq(usd.balanceOf(payee), PRICE, "payee paid on delivery confirmation");
        assertEq(usd.balanceOf(address(settle)), 0, "escrow drained");
        assertEq(settle.totalSettled(), 1, "one settlement recorded");

        SettleBoard.Receipt memory r = settle.getReceipt(id);
        assertEq(r.payer, payer, "receipt payer");
        assertEq(r.payee, payee, "receipt payee");
        assertEq(r.amount, PRICE, "receipt amount");
        assertTrue(!r.viaGateway, "receipt is escrow rail");
    }

    function test_doubleSettleReverts() public {
        uint256 id = _acceptedMandate();
        vm.prank(payer);
        settle.fundMandate(id);
        vm.prank(payer);
        settle.confirmDelivery(id);
        vm.prank(payer);
        vm.expectRevert();
        settle.confirmDelivery(id);
    }

    function test_refundAfterExpiry() public {
        uint256 id = _acceptedMandate();
        vm.prank(payer);
        settle.fundMandate(id);

        // Too early: refund must revert.
        vm.expectRevert(SettleBoard.NotExpired.selector);
        settle.refundExpired(id);

        vm.warp(block.timestamp + 2 days);
        settle.refundExpired(id); // callable by anyone
        assertEq(usd.balanceOf(payer), 1_000_000, "payer refunded in full");
        assertEq(usd.balanceOf(address(settle)), 0, "escrow drained after refund");
        SettleBoard.Mandate memory m = settle.getMandate(id);
        assertEq(uint256(m.status), uint256(SettleBoard.MandateStatus.Refunded), "status refunded");
    }

    function test_nativeHskEscrowPath() public {
        // Payee lists a native-HSK-priced service.
        vm.prank(payee);
        uint256 nativeService = board.listService(
            "Quick inference call", "One LLM inference call.", "https://agents.example/infer", address(0), 0.05 ether
        );
        vm.prank(payer);
        uint256 id = settle.createMandate(nativeService, uint64(block.timestamp + 1 days));
        vm.prank(payee);
        settle.acceptMandate(id);

        vm.deal(payer, 1 ether);
        vm.prank(payer);
        settle.fundMandate{value: 0.05 ether}(id);
        assertEq(address(settle).balance, 0.05 ether, "native escrow funded");

        uint256 before = payee.balance;
        vm.prank(payer);
        settle.confirmDelivery(id);
        assertEq(payee.balance - before, 0.05 ether, "payee received native HSK");
    }

    // ---------------------------------------------------------------
    // HSP Gateway rail
    // ---------------------------------------------------------------

    function test_gatewayRail() public {
        uint256 id = _acceptedMandate();
        bytes32 ref = keccak256("hsp-gateway-payment-123");

        vm.prank(payee);
        settle.reportGatewaySettlement(id, ref);

        // Not final until the payer confirms.
        SettleBoard.Mandate memory m = settle.getMandate(id);
        assertEq(uint256(m.status), uint256(SettleBoard.MandateStatus.GatewayReported), "gateway reported");

        vm.prank(payer);
        settle.confirmGatewaySettlement(id);
        assertEq(settle.totalSettled(), 1, "gateway settlement recorded");

        SettleBoard.Receipt memory r = settle.getReceipt(id);
        assertTrue(r.viaGateway, "receipt is gateway rail");
        assertEq(uint256(r.gatewayRef), uint256(ref), "receipt anchors the gateway reference");
    }

    function test_payeeCannotSelfConfirmGateway() public {
        uint256 id = _acceptedMandate();
        vm.prank(payee);
        settle.reportGatewaySettlement(id, keccak256("ref"));
        vm.prank(payee);
        vm.expectRevert(SettleBoard.NotPayer.selector);
        settle.confirmGatewaySettlement(id);
    }

    // ---------------------------------------------------------------
    // Guards
    // ---------------------------------------------------------------

    function test_strangerCannotFundOrConfirm() public {
        uint256 id = _acceptedMandate();
        vm.prank(stranger);
        vm.expectRevert(SettleBoard.NotPayer.selector);
        settle.fundMandate(id);
        vm.prank(payer);
        settle.fundMandate(id);
        vm.prank(stranger);
        vm.expectRevert(SettleBoard.NotPayer.selector);
        settle.confirmDelivery(id);
    }

    function test_selfDealingReverts() public {
        vm.prank(payee);
        vm.expectRevert(SettleBoard.SelfDealing.selector);
        settle.createMandate(serviceId, uint64(block.timestamp + 1 days));
    }

    function test_cancelUnfunded() public {
        vm.prank(payer);
        uint256 id = settle.createMandate(serviceId, uint64(block.timestamp + 1 days));
        vm.prank(payer);
        settle.cancelMandate(id);
        SettleBoard.Mandate memory m = settle.getMandate(id);
        assertEq(uint256(m.status), uint256(SettleBoard.MandateStatus.Cancelled), "status cancelled");
        vm.prank(payee);
        vm.expectRevert();
        settle.acceptMandate(id);
    }

    function test_termsSnapshotSurvivesListingEdit() public {
        uint256 id = _acceptedMandate();
        vm.prank(payee);
        board.updateService(serviceId, "https://agents.example/moved", PRICE * 4, true);
        SettleBoard.Mandate memory m = settle.getMandate(id);
        assertEq(m.amount, PRICE, "mandate keeps the price from creation time");
    }
}
