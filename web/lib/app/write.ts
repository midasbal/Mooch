// The write pipeline shared by every owner action (APP-plan 3.10): gate, simulate, show the decoded outcome, confirm, sign, watch the
// stages, read back at the receipt's block and show the value READ. Reads and simulations go through the app's public clients, never the
// wallet's RPC; the wallet is used to sign and, once, for the first read-back (it has the transaction before a public node may).
import { createPublicClient, custom, type Address, type Hex, type PublicClient } from "viem";
import { CHAINS } from "../deployments.ts";
import { VIEM_CHAIN } from "./chains.ts";
import { withRpc } from "./clients.ts";
import { decodeError, isRejection, isUnauthorized, type DecodedError } from "./errors.ts";
import { amount } from "./format.ts";
import { feeOf, feeSource } from "./fees.ts";
import type { ActionDef } from "./actions.ts";
import { closeTx, startTx, stageDone, stageFail, updateTx } from "../wallet/tx.ts";
import type { Engine } from "../wallet/store.ts";

export type SimResult = { ok: true; gas: bigint } | { ok: false; error: DecodedError };

/** Runs the call as `account` against the chain's current state with eth_call, and estimates its gas. Nothing is sent. */
export async function simulate(action: ActionDef, account: Address): Promise<SimResult> {
  try {
    const gas = await withRpc(action.chain, async (c) => {
      if (action.kind === "create") {
        // a deployment: the creation call is simulated from the account, and its gas estimated
        await c.call({ account, data: action.data, value: action.value });
        return c.estimateGas({ account, data: action.data, value: action.value });
      }
      if (action.kind === "value") {
        // a plain transfer: there is no function to simulate, so the transfer itself is called and its gas estimated
        await c.call({ account, to: action.address, value: action.value });
        return c.estimateGas({ account, to: action.address, value: action.value });
      }
      const req = { address: action.address, abi: action.abi, functionName: action.fn, args: action.args, account, value: action.value } as never;
      await c.simulateContract(req);
      return c.estimateContractGas(req);
    });
    return { ok: true, gas };
  } catch (e) {
    return { ok: false, error: decodeError(e) };
  }
}

export interface FeeEstimate {
  gas: bigint;
  gasPrice: bigint;
  fee: bigint;
  symbol: string;
}
/** An estimate: the gas estimate times the node's gas price. Labelled as one wherever it is shown (Lasna's receipts report a price of 0). */
export async function estimateFee(action: ActionDef, gas: bigint): Promise<FeeEstimate> {
  const gasPrice = await withRpc(action.chain, (c) => c.getGasPrice());
  return { gas, gasPrice, fee: gas * gasPrice, symbol: action.chain === "lasna" ? "lREACT" : "ETH" };
}
export const feeText = (f: FeeEstimate) => `about ${amount(f.fee, 18, 8).short} ${f.symbol}`;

export type Submitted = { ok: true; id: string; hash: Hex } | { ok: false; rejected: boolean; unauthorized: boolean; message: string };

let counter = 0;

/**
 * Asks the wallet to sign. Resolves as soon as the wallet answers: with the hash (the rest of the pipeline then runs in the
 * background and is shown by the toast), or with a refusal so the confirm dialog can say what happened and stay open.
 */
export async function submit(action: ActionDef, engine: Engine, account: Address, gas?: bigint): Promise<Submitted> {
  const id = `tx${Date.now()}-${counter++}`;
  startTx(id, action.title, CHAINS[action.chain].name);
  try {
    const hash =
      action.kind === "create"
        ? await engine.sendData({ chain: action.chain, data: action.data!, value: action.value, gas })
        : action.kind === "value"
        ? await engine.sendValue({ chain: action.chain, to: action.address, value: action.value ?? 0n, gas })
        : await engine.write({ chain: action.chain, address: action.address, abi: action.abi as readonly unknown[], functionName: action.fn, args: action.args, value: action.value, gas });
    updateTx(id, (r) => {
      r.hash = hash;
      r.explorerUrl = `${CHAINS[action.chain].explorer}/tx/${hash}`;
      stageDone(r, "signed");
      stageDone(r, "submitted", hash);
    });
    void follow(action, engine, account, id, hash);
    return { ok: true, id, hash };
  } catch (e) {
    const rejected = isRejection(e);
    // error 4100: the wallet has not authorized this account for this site (a connection the app remembered, which the wallet no longer honours)
    const unauthorized = !rejected && isUnauthorized(e);
    const d = decodeError(e);
    const message = rejected
      ? "You rejected it in your wallet. Nothing was sent."
      : unauthorized
        ? "Your wallet has not authorized this account for this site. Nothing was sent. Reconnect your wallet, then try again."
        : `${d.text} Nothing was sent.`;
    updateTx(id, (r) => stageFail(r, "signed", message));
    // a refusal is shown in the confirm dialog, which stays open: the toast for it goes at once
    window.setTimeout(() => closeTx(id), rejected || unauthorized ? 0 : 20_000);
    return { ok: false, rejected, unauthorized, message };
  }
}

const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function follow(action: ActionDef, engine: Engine, account: Address, id: string, hash: Hex) {
  const chain = action.chain;
  try {
    // included: the receipt, from the app's own RPC (the wallet's provider is the fallback if the public node has not seen it)
    let receipt: Awaited<ReturnType<PublicClient["getTransactionReceipt"]>> | null = null;
    const t0 = Date.now();
    while (!receipt && Date.now() - t0 < 120_000) {
      try {
        receipt = await withRpc(chain, (c) => c.getTransactionReceipt({ hash }));
      } catch {
        const p = (await engine.provider().catch(() => undefined)) as { request: unknown } | undefined;
        if (p) {
          try {
            const pc = createPublicClient({ chain: VIEM_CHAIN[chain], transport: custom(p as never) });
            receipt = await pc.getTransactionReceipt({ hash });
          } catch {
            /* not yet */
          }
        }
      }
      if (!receipt) await sleep(1000);
    }
    if (!receipt) {
      updateTx(id, (r) => stageFail(r, "included", "No receipt after two minutes. It may still be pending in your wallet: check its status there."));
      return;
    }
    // A wallet that uses a smart account (an EIP-7702 delegation) has its call carried by a relayer: the transaction on chain is from another
    // address, to the wallet's delegation contract, and the wallet's own balance does not move. The hash is still the right one: it is the
    // transaction that carried the call. (Found on the first live tests: the test wallet is such an account.)
    const relayed = receipt.from.toLowerCase() !== account.toLowerCase();
    if (receipt.status === "reverted") {
      const why = await replay(action, relayed ? account : receipt.from, receipt.blockNumber);
      updateTx(id, (r) => {
        r.block = Number(receipt!.blockNumber);
        stageFail(r, "included", `It was mined and reverted: ${why.text} Nothing changed except the fee.`);
      });
      return;
    }
    updateTx(id, (r) => {
      r.block = Number(receipt!.blockNumber);
      stageDone(r, "included", `block ${receipt!.blockNumber.toLocaleString("en-US")}`);
    });
    action.onReceipt?.({ contractAddress: receipt.contractAddress, blockNumber: receipt.blockNumber });

    // read back at the receipt's block: the wallet's provider first (it has the transaction), then the app's RPC, retrying up to 10 s
    const deadline = Date.now() + 10_000;
    let result: Awaited<ReturnType<ActionDef["readBack"]>> | null = null;
    let lastError = "";
    while (Date.now() < deadline) {
      const clients: PublicClient[] = [];
      const p = (await engine.provider().catch(() => undefined)) as { request: unknown } | undefined;
      if (p) clients.push(createPublicClient({ chain: VIEM_CHAIN[chain], transport: custom(p as never) }) as unknown as PublicClient);
      for (const c of clients) {
        try {
          result = await action.readBack(c, receipt.blockNumber, account);
          break;
        } catch (e) {
          lastError = decodeError(e).text;
        }
      }
      if (!result?.matches) {
        try {
          result = await withRpc(chain, (c) => action.readBack(c, receipt!.blockNumber, account));
        } catch (e) {
          lastError = decodeError(e).text;
        }
      }
      if (result?.matches) break;
      await sleep(900);
    }
    if (!result || !result.matches) {
      updateTx(id, (r) => {
        r.readBack = result?.text;
        stageFail(r, "readback", result ? `The node still shows the old state: ${result.text} The transaction is mined; reload in a moment to check.` : `Could not read the state back (${lastError || "no answer"}). The transaction is mined.`);
      });
      return;
    }
    updateTx(id, (r) => {
      r.readBack = result!.text;
      stageDone(r, "readback", result!.text);
    });

    // the fee: from the receipt where it prices the gas (Base), from the sender's balance change where it does not (Lasna, whose receipts
    // report a price of 0). A balance read can be stale on a chain with 0.2 s blocks, so a change of 0 beside a priced receipt is ignored.
    let fee: string | undefined;
    try {
      let change: bigint | null = null;
      try {
        const [before, after] = await withRpc(chain, (c) => Promise.all([c.getBalance({ address: account, blockNumber: receipt!.blockNumber - 1n }), c.getBalance({ address: account, blockNumber: receipt!.blockNumber })]));
        change = before - after - (action.value ?? 0n);
      } catch {
        /* the balance is left out; the receipt may still price the fee */
      }
      const f = feeOf({ gasUsed: receipt.gasUsed, effectiveGasPrice: receipt.effectiveGasPrice, l1Fee: (receipt as unknown as { l1Fee?: bigint }).l1Fee }, change);
      if (f) {
        fee = `Fee paid: ${amount(f.wei, 18, 8).short} ${chain === "lasna" ? "lREACT" : "ETH"} (${feeSource(f, chain)}).`;
        if (relayed) fee = `Fee: ${amount(f.wei, 18, 8).short} ${chain === "lasna" ? "lREACT" : "ETH"}, ${feeSource({ ...f, how: "receipt" }, chain)}. Your wallet sent this through a relayer (the transaction is from ${receipt.from.slice(0, 6)}...${receipt.from.slice(-4)}, not your account), so it was not taken from your balance.`;
      }
    } catch {
      /* the fee line is left out */
    }
    updateTx(id, (r) => {
      r.fee = fee;
      stageDone(r, "confirmed");
    });
  } catch (e) {
    updateTx(id, (r) => stageFail(r, "included", decodeError(e).text));
  }
}

/** The reason a mined transaction reverted: the same call replayed at the block before it was included. */
async function replay(action: ActionDef, account: Address, block: bigint): Promise<DecodedError> {
  try {
    if (action.kind === "create") await withRpc(action.chain, (c) => c.call({ account, data: action.data, value: action.value, blockNumber: block - 1n }));
    else if (action.kind === "value") await withRpc(action.chain, (c) => c.call({ account, to: action.address, value: action.value, blockNumber: block - 1n }));
    else await withRpc(action.chain, (c) => c.simulateContract({ address: action.address, abi: action.abi, functionName: action.fn, args: action.args, account, value: action.value, blockNumber: block - 1n } as never));
    return { text: "The same call succeeds when replayed, so the state changed between your signature and its inclusion." };
  } catch (e) {
    return decodeError(e);
  }
}
