import { ethers } from "ethers";

/**
 * Payment Mandate — the signed authorization at the heart of the HSP flow.
 *
 * HSP (HashKey Settlement Platform) turns a payer's authorization into a
 * Mandate: a signed object binding payer, payee, token, amount and expiry.
 * We mirror that object here as an EIP-712 typed structure so the exact same
 * mandate can be (a) verified by the HSP Gateway client, and (b) anchored to
 * the on-chain mandate created in SettleBoard (same fields, same values).
 */

export const MANDATE_TYPES = {
  PaymentMandate: [
    { name: "mandateId", type: "uint256" },
    { name: "serviceId", type: "uint256" },
    { name: "payer", type: "address" },
    { name: "payee", type: "address" },
    { name: "token", type: "address" },
    { name: "amount", type: "uint256" },
    { name: "expiry", type: "uint64" },
  ],
};

export function mandateDomain(chainId, settleBoardAddress) {
  return {
    name: "SettleBoard",
    version: "1",
    chainId,
    verifyingContract: settleBoardAddress,
  };
}

/** Build the mandate object from a service's published payment terms. */
export function buildMandate({ mandateId, service, payer, expiry }) {
  return {
    mandateId: BigInt(mandateId),
    serviceId: BigInt(service.id),
    payer,
    payee: service.agent,
    token: service.token,
    amount: BigInt(service.price),
    expiry: BigInt(expiry),
  };
}

export async function signMandate(wallet, domain, mandate) {
  return wallet.signTypedData(domain, MANDATE_TYPES, mandate);
}

export function verifyMandate(domain, mandate, signature) {
  const recovered = ethers.verifyTypedData(domain, MANDATE_TYPES, mandate, signature);
  return recovered.toLowerCase() === mandate.payer.toLowerCase();
}
