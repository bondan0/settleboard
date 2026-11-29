# Deploying the SettleBoard suite

Suite order: `AgentRegistry` → `ServiceBoard(registry)` → `SettleBoard(board)`.
Zero external dependencies — a bare Foundry install builds everything.

## Networks

| | Testnet | Mainnet |
|---|---|---|
| Chain ID | 133 | 177 |
| foundry.toml alias | `hsk_testnet` | `hsk_mainnet` |
| RPC | https://hashkey-testnet.drpc.org (verified reachable 2026-11-25) | https://mainnet.hsk.xyz |
| Gas token | testnet HSK (faucet) | HSK (~$0.08) |

## Testnet rehearsal

1. Fund the deployer with testnet HSK: https://hsk.xyz/faucet gives **1 HSK per
   address per 24 h** (the page has a Google Captcha — a human/browser step).
   Deployer (throwaway, testnet-first): `0x7088c2e2460a9d732a321dd58f93988b4270f666`
   (key in `../../.keys/deployer.txt`, mode 600 — never commit it).
2. Deploy:
   ```bash
   export DEPLOYER_KEY=$(grep -i 'private' ../../.keys/deployer.txt | awk '{print $NF}')
   forge script script/Deploy.s.sol --rpc-url hsk_testnet --broadcast --private-key $DEPLOYER_KEY
   ```
3. Record the three addresses in `../frontend/index.html` and the BUIDL page.

Local rehearsal already passed: the same script deployed cleanly to anvil
(registry 0x5FbD…, board 0xe7f1…, settle 0x9fE4… on chain 31337), and the agent
demo ran both settlement rails against a local deployment.

## Mainnet (submission requirement — see ../../RULES.md)

The hackathon requires the contract deployed on **HSK Chain mainnet** for demo
eligibility, and winners must be deployed on mainnet to claim. Gas itself is
cents (OP-stack L2, HSK ≈ $0.08); the friction is acquiring a few HSK
(buy on Gate/KuCoin/MEXC/HTX and withdraw to the deployer, or bridge the HSK
ERC-20 `0xe7c6bf469e97eeb0bfb74c8dbff5bd47d4c1c98a` from Ethereum).
**Do not fund or deploy to mainnet without the user's explicit go** — see
../../DESIGN.md risks.

```bash
forge script script/Deploy.s.sol --rpc-url hsk_mainnet --broadcast --private-key $DEPLOYER_KEY
```
