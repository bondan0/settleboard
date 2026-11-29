import { ethers } from "ethers";
import { verifyMandate } from "./mandate.js";

/**
 * HSP Gateway clients.
 *
 * The HSP (HashKey Settlement Platform) Gateway is the execution rail of the
 * payment track: it verifies a signed Payment Mandate and executes the
 * on-chain payment, returning a payment reference that SettleBoard anchors
 * into the settlement receipt.
 *
 * Two implementations of the same interface:
 *  - MockHspGateway: in-memory, verifies real EIP-712 mandate signatures and
 *    returns deterministic payment references. Used for local demos and CI.
 *  - HspGatewayClient: HTTP client for the real hackathon gateway. The base
 *    URL and API key come from the environment (HSP_GATEWAY_URL / HSP_API_KEY).
 *    Endpoint paths follow the documented flow (mandates -> sign -> execute ->
 *    status); bind/confirm them against the official HSP hackathon docs
 *    (HashFans top menu / hsp-hackathon.hashkeymerchant.com/docs) — see
 *    TODO-HSP-DOCS markers. Never hardcode credentials.
 */

export class MockHspGateway {
  constructor(domain) {
    this.domain = domain;
    this.payments = new Map();
    this.counter = 0;
  }

  async createMandate(mandate, signature) {
    if (!verifyMandate(this.domain, mandate, signature)) {
      throw new Error("MockHspGateway: mandate signature does not match payer");
    }
    const id = `mock-mandate-${this.counter++}`;
    this.payments.set(id, { mandate, status: "authorized", paymentRef: null });
    return { id, status: "authorized" };
  }

  async executePayment(id) {
    const p = this.payments.get(id);
    if (!p) throw new Error(`MockHspGateway: unknown mandate ${id}`);
    // Deterministic stand-in for the gateway's on-chain payment hash.
    p.paymentRef = ethers.keccak256(
      ethers.toUtf8Bytes(`hsp:${id}:${p.mandate.payer}:${p.mandate.payee}:${p.mandate.amount}`)
    );
    p.status = "executed";
    return { id, status: p.status, paymentRef: p.paymentRef };
  }

  async getPaymentStatus(id) {
    const p = this.payments.get(id);
    if (!p) throw new Error(`MockHspGateway: unknown mandate ${id}`);
    return { id, status: p.status, paymentRef: p.paymentRef };
  }
}

export class HspGatewayClient {
  constructor({ baseUrl, apiKey } = {}) {
    this.baseUrl = baseUrl || process.env.HSP_GATEWAY_URL || "";
    this.apiKey = apiKey || process.env.HSP_API_KEY || "";
  }

  async #post(path, body) {
    if (!this.baseUrl) {
      throw new Error(
        "HspGatewayClient: HSP_GATEWAY_URL is not set — bind the hackathon gateway URL from the official HSP docs first (TODO-HSP-DOCS)."
      );
    }
    const res = await fetch(`${this.baseUrl}${path}`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        ...(this.apiKey ? { authorization: `Bearer ${this.apiKey}` } : {}),
      },
      body: JSON.stringify(body),
    });
    if (!res.ok) throw new Error(`HSP gateway ${path} -> HTTP ${res.status}`);
    return res.json();
  }

  // TODO-HSP-DOCS: confirm exact paths/payloads against the official docs.
  async createMandate(mandate, signature) {
    return this.#post("/mandates", {
      mandate: {
        mandateId: mandate.mandateId.toString(),
        serviceId: mandate.serviceId.toString(),
        payer: mandate.payer,
        payee: mandate.payee,
        token: mandate.token,
        amount: mandate.amount.toString(),
        expiry: mandate.expiry.toString(),
      },
      signature,
    });
  }

  async executePayment(id) {
    return this.#post(`/mandates/${id}/execute`, {});
  }

  async getPaymentStatus(id) {
    return this.#post(`/mandates/${id}/status`, {});
  }
}
