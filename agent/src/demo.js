import { ethers } from "ethers";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, join } from "node:path";
import { buildMandate, signMandate, mandateDomain } from "./mandate.js";
import { MockHspGateway } from "./hspClient.js";

/**
 * SettleBoard end-to-end demo — two agents settle a service payment twice:
 * once on the escrow rail, once on the HSP Gateway rail.
 *
 *   node src/demo.js           off-chain simulation (real EIP-712 signatures,
 *                              mock HSP gateway, no chain needed)
 *   node src/demo.js --chain   full on-chain run against RPC_URL (default: a
 *                              local anvil at http://127.0.0.1:8547). Deploys
 *                              the whole suite + a mock USD token, then runs
 *                              both rails against the real contracts.
 *
 * Env for --chain: RPC_URL, DEPLOYER_KEY, PAYER_KEY, PAYEE_KEY
 * (defaults are the well-known anvil accounts 0/2/1 — local use only).
 */

const HERE = dirname(fileURLToPath(import.meta.url));
const OUT = join(HERE, "..", "..", "contracts", "out");

function artifact(name) {
  return JSON.parse(readFileSync(join(OUT, `${name}.sol`, `${name}.json`), "utf8"));
}

const PRICE = 250_000n; // 0.25 mUSD
const log = (...a) => console.log(...a);

async function chainDemo() {
  const rpc = process.env.RPC_URL || "http://127.0.0.1:8547";
  const provider = new ethers.JsonRpcProvider(rpc);
  const chainId = Number((await provider.getNetwork()).chainId);
  const deployer = new ethers.Wallet(
    process.env.DEPLOYER_KEY || "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80",
    provider
  );
  const payer = new ethers.Wallet(
    process.env.PAYER_KEY || "0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a",
    provider
  );
  const payee = new ethers.Wallet(
    process.env.PAYEE_KEY || "0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d",
    provider
  );
  log(`chain ${chainId} via ${rpc}`);
  log(`payee (seller agent)  ${payee.address}`);
  log(`payer (buyer agent)   ${payer.address}`);

  const deploy = async (name, signer, ...args) => {
    const a = artifact(name);
    const f = new ethers.ContractFactory(a.abi, a.bytecode.object, signer);
    const c = await f.deploy(...args);
    await c.waitForDeployment();
    return c;
  };

  const usd = await deploy("MockERC20", deployer);
  const registry = await deploy("AgentRegistry", deployer);
  const board = await deploy("ServiceBoard", deployer, await registry.getAddress());
  const settle = await deploy("SettleBoard", deployer, await board.getAddress());
  const settleAddr = await settle.getAddress();
  log(`deployed: registry ${await registry.getAddress()} · board ${await board.getAddress()} · settle ${settleAddr}`);

  await (await usd.mint(payer.address, 1_000_000n)).wait();

  // 1. Identities + a priced listing (the payee's payment terms).
  await (await registry.connect(payee).registerAgent("data-oracle-7", "ipfs://agent-card/data-oracle-7")).wait();
  await (await registry.connect(payer).registerAgent("buyer-bot", "ipfs://agent-card/buyer-bot")).wait();
  await (
    await board
      .connect(payee)
      .listService("Market data snapshot", "One-off structured market-data snapshot.", "https://agents.example/data-oracle-7", await usd.getAddress(), PRICE)
  ).wait();
  const service = await board.getService(0);
  log(`\n[terms] service 0 by ${service.agent}: ${PRICE} mUSD, token ${service.token}`);

  const domain = mandateDomain(chainId, settleAddr);
  const gateway = new MockHspGateway(domain);
  const expiry = BigInt(Math.floor(Date.now() / 1000) + 86400);

  // ---- Rail A: escrow -------------------------------------------------
  const mandateA = buildMandate({ mandateId: 0, service: { id: 0, agent: service.agent, token: service.token, price: service.price }, payer: payer.address, expiry });
  const sigA = await signMandate(payer, domain, mandateA);
  const authA = await gateway.createMandate(mandateA, sigA);
  log(`\n[rail A] mandate signed by payer; HSP gateway: ${authA.status} (${authA.id})`);

  await (await settle.connect(payer).createMandate(0, expiry)).wait();
  await (await settle.connect(payee).acceptMandate(0)).wait();
  await (await usd.connect(payer).approve(settleAddr, PRICE)).wait();
  await (await settle.connect(payer).fundMandate(0)).wait();
  log(`[rail A] mandate 0 accepted + escrow funded (${PRICE} mUSD locked)`);
  await (await settle.connect(payer).confirmDelivery(0)).wait();
  const receiptA = await settle.getReceipt(0);
  log(`[rail A] delivered -> confirmed. payee balance: ${await usd.balanceOf(payee.address)} mUSD; receipt viaGateway=${receiptA.viaGateway}`);

  // ---- Rail B: HSP Gateway --------------------------------------------
  const mandateB = buildMandate({ mandateId: 1, service: { id: 0, agent: service.agent, token: service.token, price: service.price }, payer: payer.address, expiry });
  const sigB = await signMandate(payer, domain, mandateB);
  const authB = await gateway.createMandate(mandateB, sigB);
  await (await settle.connect(payer).createMandate(0, expiry)).wait();
  await (await settle.connect(payee).acceptMandate(1)).wait();
  const exec = await gateway.executePayment(authB.id);
  log(`\n[rail B] mandate signed; HSP gateway executed payment, ref ${exec.paymentRef}`);
  await (await settle.connect(payee).reportGatewaySettlement(1, exec.paymentRef)).wait();
  await (await settle.connect(payer).confirmGatewaySettlement(1)).wait();
  const receiptB = await settle.getReceipt(1);
  log(`[rail B] payer confirmed. receipt viaGateway=${receiptB.viaGateway}, anchored ref=${receiptB.gatewayRef}`);
  log(`\ntotalSettled on-chain: ${await settle.totalSettled()}`);
}

async function mockDemo() {
  const payee = ethers.Wallet.createRandom();
  const payer = ethers.Wallet.createRandom();
  const chainId = 133; // HashKey testnet
  const settleAddr = "0x0000000000000000000000000000000000000000"; // pre-deploy placeholder
  const service = { id: 0, agent: payee.address, token: "0x0000000000000000000000000000000000000001", price: PRICE };
  const domain = mandateDomain(chainId, settleAddr);
  const gateway = new MockHspGateway(domain);
  const expiry = BigInt(Math.floor(Date.now() / 1000) + 86400);

  const mandate = buildMandate({ mandateId: 0, service, payer: payer.address, expiry });
  const signature = await signMandate(payer, domain, mandate);
  const auth = await gateway.createMandate(mandate, signature);
  const exec = await gateway.executePayment(auth.id);
  log("off-chain simulation (HashKey testnet parameters):");
  log(`  payer ${payer.address}`);
  log(`  payee ${payee.address}`);
  log(`  mandate signed + verified by gateway: ${auth.status}`);
  log(`  gateway execution: ${exec.status}, paymentRef ${exec.paymentRef}`);
  log("  on-chain steps (run with --chain): createMandate -> acceptMandate -> reportGatewaySettlement -> confirmGatewaySettlement -> Receipt");
}

if (process.argv.includes("--chain")) {
  await chainDemo();
} else {
  await mockDemo();
}
