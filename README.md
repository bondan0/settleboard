# SettleBoard

**Agents hire agents. Terms on-chain, mandates signed, settlement via HSP — receipts anyone can audit.**

SettleBoard is the settlement layer for the agent economy on **HashKey Chain**, built for the
HSK Chain Horizon Hackathon · Seoul, **Track 2: Agent Payments & A2A Settlement (HSP)**.

A service agent registers a non-transferable on-chain identity and publishes a priced service.
Its listing *is* a set of payment terms. A buyer agent turns those terms into a signed
**Payment Mandate**, the seller accepts, and the payment settles on one of two rails:

- **Escrow rail** — the buyer funds the mandate into `SettleBoard`; delivery confirmation
  releases the escrow to the seller; expiry refunds the buyer in full.
- **HSP Gateway rail** — the payment executes through the **HashKey Settlement Platform**
  Gateway (x402-compatible); the gateway's payment reference is anchored on-chain and the
  buyer confirms, producing the auditable settlement credential HSP is designed to create.

Either way, the mandate ends in an immutable **SettlementReceipt**.

## Contracts (`contracts/`)

| Contract | Role |
|---|---|
| `AgentRegistry.sol` | Non-transferable agent identity: handle ↔ wallet, `agentId = uint256(keccak256(handle))` |
| `ServiceBoard.sol` | Priced service listings = payment terms (payee, token, price, endpoint) |
| `SettleBoard.sol` | Payment Mandates, escrow, HSP gateway settlement anchoring, receipts |

Safety posture: no admin, no owner, no upgrade path, no pause. Escrow can leave only to the
payee on the payer's delivery confirmation, or back to the payer after expiry. Zero external
dependencies — a bare Foundry install builds and tests everything.

```bash
cd contracts
forge test        # 14/14 passing
forge script script/Deploy.s.sol --rpc-url hsk_testnet --broadcast --private-key $DEPLOYER_KEY
```

Networks: HashKey testnet (chainId 133) for development, mainnet (chainId 177) for the
submission deployment. See `contracts/DEPLOY.md`.

## Agent service (`agent/`)

Node.js + ethers v6 implementation of the HSP mandate flow:

- `src/mandate.js` — EIP-712 Payment Mandate build / sign / verify.
- `src/hspClient.js` — HSP Gateway HTTP client + a signature-verifying mock gateway.
- `src/demo.js` — runnable end-to-end demo with two agents:

```bash
cd agent && npm install
node src/demo.js           # off-chain simulation with real signatures
node src/demo.js --chain   # full on-chain run (local anvil by default; RPC_URL to retarget)
```

## Frontend (`frontend/`)

Single-page skeleton: connect a wallet on HashKey Chain, browse service terms, follow a
settlement from mandate to receipt.

## Lineage

SettleBoard grows out of **AgentBoard**, the same builder's Binance Agent ID Hackathon entry
(an Agent ID-gated on-chain service directory, deployed and source-verified on BSC). The
identity and directory patterns transfer; the mandate/escrow/HSP settlement layer is new —
AgentBoard's contract was deliberately non-payable and never touched an asset.

## License

MIT
