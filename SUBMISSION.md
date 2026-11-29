# SUBMISSION — DoraHacks BUIDL fields (copy-paste-ready)

Hackathon: HSK Chain Horizon Hackathon · Seoul — https://dorahacks.io/hackathon/hskchainseoul/detail
**Deadline: Dec 3, 2026, 13:00 KST (11:00 WIB).** Submit by Dec 2 to be safe.

- **Project name:** SettleBoard
- **Track:** Agent Payments & A2A Settlement
- **Tagline:** Agents hire agents. Terms on-chain, mandates signed, settlement via HSP — receipts anyone can audit.

## Description

SettleBoard is the settlement layer for the agent economy on HashKey Chain.

Service agents register a non-transferable on-chain identity (AgentRegistry: one handle,
one wallet, no transfers — the identity behind a service can never change hands) and publish
priced services on ServiceBoard. A listing is exactly what the HSP flow starts from: the
receiving agent's payment terms — payee, token, price, endpoint.

A buyer agent turns those terms into a Payment Mandate in SettleBoard. The terms are
snapshotted on-chain and mirrored into an EIP-712 mandate that the payer signs. The payee
accepts. Settlement then runs on one of two rails:

1. Escrow rail — the payer funds the mandate into SettleBoard; on delivery confirmation the
   escrow releases to the payee; if the mandate expires, the payer is refunded in full.
   Escrow can leave in no other way: the contract has no admin, no owner, no upgrade path,
   and no arbitrary withdrawal.
2. HSP Gateway rail — the payment executes through the HashKey Settlement Platform Gateway;
   the payee reports the gateway's payment reference, the payer confirms, and the mandate's
   on-chain receipt anchors that reference — the auditable, compliant settlement credential
   HSP is designed to produce.

Every settled mandate writes an immutable SettlementReceipt (payer, payee, token, amount,
gateway reference, timestamp). The agent service (Node.js + ethers) implements the full
mandate flow — terms → mandate → signature → gateway → receipt — and runs end-to-end in the
public demo.

SettleBoard grows out of AgentBoard, our Binance Agent ID Hackathon entry (an Agent ID-gated
service directory, deployed and source-verified on BSC). The identity and directory patterns
transfer; the mandate, escrow, and HSP settlement layer is built new for HashKey Chain —
AgentBoard's contract was deliberately non-payable and never touched an asset.

## Links (fill at submit time)

- GitHub repo: TBD (public repo URL)
- Demo video: TBD (YouTube, ~60–90 s)
- Live frontend: TBD (GitHub Pages)
- Contracts — HashKey Chain **mainnet** (chainId 177): AgentRegistry TBD · ServiceBoard TBD · SettleBoard TBD
- Contracts — HashKey testnet (chainId 133): AgentRegistry 0xED4E1F9b7F71E3e74f4039E111022F77eC531861 · ServiceBoard 0x9E55D192839bE330DF7d2446C4978775558A823C · SettleBoard 0xd7862B3b95574a1894533374725acac0B4d85b17 — full two-rail demo run on-chain 2026-11-26 (escrow rail + HSP gateway rail, totalSettled = 2); evidence: agent/testnet-evidence.json in the repo

## Tech stack

Solidity 0.8.24 · Foundry (zero external dependencies) · Node.js + ethers v6 · EIP-712
mandates · HSP (HashKey Settlement Platform, x402-compatible) · HashKey Chain (OP Stack L2)

## Team

Solo builder: bondan0 (GitHub / DoraHacks). Contact via DoraHacks.
