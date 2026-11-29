import { ethers } from "ethers";
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { buildMandate, signMandate, mandateDomain } from "./mandate.js";
import { MockHspGateway, HspGatewayClient } from "./hspClient.js";

/**
 * SettleBoard testnet run — attaches to the already-deployed suite
 * (AgentRegistry / ServiceBoard / SettleBoard on HashKey testnet, chain 133)
 * and runs the full settlement demo on-chain:
 *   Rail A (escrow):    create -> accept -> approve -> fund -> confirmDelivery
 *   Rail B (HSP flow):  signed mandate -> gateway execute -> reportGatewaySettlement
 *                       -> confirmGatewaySettlement -> on-chain Receipt
 * The real HSP Gateway HTTP client is attempted first; its documented
 * TODO-HSP-DOCS stop point (no HSP_GATEWAY_URL bound) is recorded verbatim,
 * then the signature-verifying MockHspGateway carries the gateway leg exactly
 * as in the rehearsed demo, with the payment reference anchored on-chain.
 *
 * Env: RPC_URL, DEPLOYER_KEY, PAYER_KEY, PAYEE_KEY,
 *      REGISTRY_ADDR, BOARD_ADDR, SETTLE_ADDR, EVIDENCE_PATH
 */

const HERE = dirname(fileURLToPath(import.meta.url));
const OUT = join(HERE, "..", "..", "contracts", "out");
const EVIDENCE_PATH =
  process.env.EVIDENCE_PATH || join(HERE, "..", "testnet-evidence.json");

function artifact(name) {
  return JSON.parse(readFileSync(join(OUT, `${name}.sol`, `${name}.json`), "utf8"));
}

const PRICE = 250_000n; // 0.25 mUSD
const log = (...a) => console.log(...a);
const evidence = { network: null, steps: [], realGatewayAttempt: null };

async function record(step, tx, extra = {}) {
  // Live-testnet fix (2026-11-26): wait for the tx to be mined before any
  // dependent step runs — on anvil blocks are instant, on chain 133 they are
  // not, and the first live run raced getService(0) ahead of listService.
  if (tx && typeof tx.wait === "function") {
    const receipt = await tx.wait();
    if (receipt && receipt.status === 0) throw new Error(`tx reverted on-chain: ${step}`);
  }
  const entry = { step, txHash: tx?.hash ?? null, ...extra };
  evidence.steps.push(entry);
  log(`  [tx] ${step}: ${entry.txHash ?? "-"}`);
  return entry;
}

async function main() {
  const rpc = process.env.RPC_URL || "https://testnet.hsk.xyz";
  const provider = new ethers.JsonRpcProvider(rpc);
  const chainId = Number((await provider.getNetwork()).chainId);
  if (chainId !== 133) throw new Error(`expected chain 133, got ${chainId}`);
  const deployer = new ethers.Wallet(process.env.DEPLOYER_KEY, provider);
  const payer = new ethers.Wallet(process.env.PAYER_KEY, provider);
  const payee = new ethers.Wallet(process.env.PAYEE_KEY, provider);
  evidence.network = { rpc, chainId, deployer: deployer.address, payer: payer.address, payee: payee.address };
  log(`chain ${chainId} via ${rpc}`);
  log(`deployer ${deployer.address} balance ${await provider.getBalance(deployer.address)}`);
  log(`payer    ${payer.address} balance ${await provider.getBalance(payer.address)}`);
  log(`payee    ${payee.address} balance ${await provider.getBalance(payee.address)}`);

  const registryA = artifact("AgentRegistry");
  const boardA = artifact("ServiceBoard");
  const settleA = artifact("SettleBoard");
  const registry = new ethers.Contract(process.env.REGISTRY_ADDR, registryA.abi, provider);
  const board = new ethers.Contract(process.env.BOARD_ADDR, boardA.abi, provider);
  const settle = new ethers.Contract(process.env.SETTLE_ADDR, settleA.abi, provider);
  const settleAddr = process.env.SETTLE_ADDR;
  evidence.contracts = { registry: process.env.REGISTRY_ADDR, board: process.env.BOARD_ADDR, settle: settleAddr };
  log(`attached: registry ${evidence.contracts.registry} · board ${evidence.contracts.board} · settle ${settleAddr}`);

  // Mock USD token for the demo payment (testnet-only artefact).
  const usdFactory = new ethers.ContractFactory(artifact("MockERC20").abi, artifact("MockERC20").bytecode.object, deployer);
  const usd = await usdFactory.deploy();
  const usdDeployTx = usd.deploymentTransaction();
  await usd.waitForDeployment();
  const usdAddr = await usd.getAddress();
  evidence.contracts.mockUsd = usdAddr;
  await record("deploy MockERC20", usdDeployTx, { address: usdAddr });
  await record("mint 1,000,000 mUSD to payer", await usd.mint(payer.address, 1_000_000n));

  // 1. Identities + priced listing (the payee's payment terms).
  await record("payee registerAgent(data-oracle-7)", await registry.connect(payee).registerAgent("data-oracle-7", "ipfs://agent-card/data-oracle-7"));
  await record("payer registerAgent(buyer-bot)", await registry.connect(payer).registerAgent("buyer-bot", "ipfs://agent-card/buyer-bot"));
  await record(
    "payee listService(Market data snapshot)",
    await board.connect(payee).listService("Market data snapshot", "One-off structured market-data snapshot.", "https://agents.example/data-oracle-7", usdAddr, PRICE)
  );
  const service = await board.getService(0);
  log(`[terms] service 0 by ${service.agent}: ${PRICE} mUSD, token ${service.token}`);

  const domain = mandateDomain(chainId, settleAddr);
  const expiry = BigInt(Math.floor(Date.now() / 1000) + 86400);

  // ---- Rail A: escrow ---------------------------------------------------
  const mandateA = buildMandate({ mandateId: 0, service: { id: 0, agent: service.agent, token: service.token, price: service.price }, payer: payer.address, expiry });
  const sigA = await signMandate(payer, domain, mandateA);

  // Attempt the REAL HSP gateway client first — record exactly where it stops.
  try {
    const real = new HspGatewayClient();
    await real.createMandate(mandateA, sigA);
    evidence.realGatewayAttempt = { ok: true };
  } catch (e) {
    evidence.realGatewayAttempt = { ok: false, stoppedAt: e.message };
    log(`[rail B prep] real HSP gateway client stops here: ${e.message}`);
  }
  const gateway = new MockHspGateway(domain);
  const authA = await gateway.createMandate(mandateA, sigA);
  log(`[rail A] mandate signed by payer; gateway (mock, signature-verifying): ${authA.status} (${authA.id})`);

  await record("railA createMandate(0)", await settle.connect(payer).createMandate(0, expiry));
  await record("railA acceptMandate(0)", await settle.connect(payee).acceptMandate(0));
  await record("railA approve(SettleBoard, PRICE)", await usd.connect(payer).approve(settleAddr, PRICE));
  await record("railA fundMandate(0)", await settle.connect(payer).fundMandate(0));
  log(`[rail A] mandate 0 accepted + escrow funded (${PRICE} mUSD locked)`);
  await record("railA confirmDelivery(0)", await settle.connect(payer).confirmDelivery(0));
  const receiptA = await settle.getReceipt(0);
  log(`[rail A] delivered -> confirmed. payee balance: ${await usd.balanceOf(payee.address)} mUSD; receipt viaGateway=${receiptA.viaGateway}`);
  evidence.railA = { payeeBalanceAfter: (await usd.balanceOf(payee.address)).toString(), receiptViaGateway: receiptA.viaGateway };

  // ---- Rail B: HSP Gateway flow -----------------------------------------
  const mandateB = buildMandate({ mandateId: 1, service: { id: 0, agent: service.agent, token: service.token, price: service.price }, payer: payer.address, expiry });
  const sigB = await signMandate(payer, domain, mandateB);
  const authB = await gateway.createMandate(mandateB, sigB);
  await record("railB createMandate(0) -> mandate 1", await settle.connect(payer).createMandate(0, expiry));
  await record("railB acceptMandate(1)", await settle.connect(payee).acceptMandate(1));
  const exec = await gateway.executePayment(authB.id);
  log(`[rail B] mandate signed; gateway executed payment, ref ${exec.paymentRef}`);
  await record("railB reportGatewaySettlement(1, ref)", await settle.connect(payee).reportGatewaySettlement(1, exec.paymentRef));
  await record("railB confirmGatewaySettlement(1)", await settle.connect(payer).confirmGatewaySettlement(1));
  const receiptB = await settle.getReceipt(1);
  log(`[rail B] payer confirmed. receipt viaGateway=${receiptB.viaGateway}, anchored ref=${receiptB.gatewayRef}`);
  evidence.railB = { gatewayRef: receiptB.gatewayRef, receiptViaGateway: receiptB.viaGateway };

  evidence.totalSettled = (await settle.totalSettled()).toString();
  evidence.finalBalances = {
    deployer: (await provider.getBalance(deployer.address)).toString(),
    payer: (await provider.getBalance(payer.address)).toString(),
    payee: (await provider.getBalance(payee.address)).toString(),
  };
  log(`totalSettled on-chain: ${evidence.totalSettled}`);
  writeFileSync(EVIDENCE_PATH, JSON.stringify(evidence, null, 2));
  log(`evidence written to ${EVIDENCE_PATH}`);
}

await main();
