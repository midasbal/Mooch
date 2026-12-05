import { AddressChip } from "@/components/ui/Chips";
import { Panel } from "@/components/ui/Kit";
import { Receipt } from "@/components/site/Receipt";
import { CopyButton } from "@/components/CopyButton";
import { BASE_FAUCETS, OPEN_MINT, REACTIVE_FAUCET, START_COSTS, START_FUNDING } from "@/lib/appfacts";
import { CHAINS, repoFile } from "@/lib/deployments";
import { COST } from "@/lib/facts";
import { FAUCETS, TOKENS } from "@/lib/registry";
import { AddNetworkButton } from "./AddNetworkButton";
import { PageHeader, type HeaderLine } from "./PageHeader";
import styles from "./start.module.css";

const LINES: HeaderLine[] = [{ before: "Try it ", mark: "yourself", after: "." }];

const ext = (href: string, label: string) => (
  <a href={href} target="_blank" rel="noopener noreferrer">
    {label}
    <span className="sr"> (opens in a new tab)</span>
  </a>
);
const src = (s: { file: string }, label: string) => <Receipt kind="source" label={label} href={repoFile(s.file)} />;

function Net({ k, role }: { k: "base" | "lasna" | "unichain"; role: string }) {
  const c = CHAINS[k];
  const sym = k === "lasna" ? "lREACT" : "ETH";
  return (
    <div className={styles.net}>
      <h3>{c.name}</h3>
      <p className={styles.quiet} style={{ margin: 0 }}>
        {role}
      </p>
      <dl>
        <div>
          <dt>Chain ID</dt>
          <dd>{c.id}</dd>
        </div>
        <div>
          <dt>Currency</dt>
          <dd>{sym}</dd>
        </div>
        <div>
          <dt>RPC</dt>
          <dd>{c.rpc}</dd>
        </div>
        <div>
          <dt>Explorer</dt>
          <dd>{c.explorer}</dd>
        </div>
      </dl>
      {k !== "unichain" ? <AddNetworkButton chain={k} /> : <p className={styles.quiet} style={{ margin: 0 }}>You never need to add this one: the leader trades here, and the app reads it for you.</p>}
    </div>
  );
}

const MINT_COMMAND = `export YOU=<your address>
cast send ${TOKENS.SBB.address} "mint(address,uint256)" $YOU $(cast to-wei 100) \\
  --rpc-url ${CHAINS.base.rpc} --private-key $KEY`;

/** The guide: what someone needs to connect their own wallet and run their own pair, with each amount from facts and its source. */
export function Start() {
  return (
    <>
      <PageHeader label="your own pair" lines={LINES} />
      <div className={styles.body}>
        <p className={styles.p}>
          Everything here runs on test networks with test money. Nothing on this page needs, or asks for, real funds. You can read the whole app without a wallet; a wallet lets you try owner actions on a pair you own.
        </p>

        <Panel title="What you need" note="Each amount comes from a measured deployment, with its source">
          <table className={styles.sum}>
            <thead>
              <tr>
                <th scope="col">What</th>
                <th scope="col">How much</th>
                <th scope="col">Why</th>
              </tr>
            </thead>
            <tbody>
              <tr>
                <td>Base Sepolia ETH</td>
                <td>0.01 ETH covers it</td>
                <td>
                  Gas for the vault ({START_COSTS.vaultDeployMicroEth} µETH measured), configuring its token ({START_COSTS.configureTokenMicroEth} µETH) and its ETH warning ({START_COSTS.ethWarningMicroEth} µETH), plus the {START_FUNDING.demoVaultEth} ETH the demo vault was funded with to pay for deliveries. Gas prices move, so this is rounded up.
                </td>
              </tr>
              <tr>
                <td>lREACT</td>
                <td>about 4.2 lREACT, or about 1.2 for a short test</td>
                <td>
                  Gas for the watcher ({START_COSTS.watcherDeployLreact} lREACT measured), binding it ({START_COSTS.bindLreact}) and its warnings ({START_COSTS.reserveWarningsLreact}), which is 0.213770 lREACT, plus the watcher's reserve: {START_FUNDING.demoWatcherReserveLreact} lREACT for the demo pair, {START_FUNDING.testWatcherReserveLreact} lREACT for the test pair. At the measured {COST.watcherLreactPerSwap} lREACT per leader swap, 4 lREACT lasts about 100 swaps. Mainnet costs were not measured.
                </td>
              </tr>
              <tr>
                <td>Test tokens</td>
                <td>any amount you like</td>
                <td>The vault needs some of the base token to follow with. The demo tokens can be minted by anyone (step 5).</td>
              </tr>
            </tbody>
          </table>
          <div className={styles.src}>
            {src(START_COSTS.sources[0], "Measured deploy costs")}
            {src(START_FUNDING.source, "Funding of the demo and test pairs")}
          </div>
        </Panel>

        <div className={styles.steps}>
          <Panel title="1. Get a browser wallet" id="s1">
            <div>
              <p className={styles.p}>Install a browser wallet such as MetaMask or Rabby. There is no QR code option on purpose: connecting needs no third-party account and no project key, only a wallet that your browser can talk to. The app lists whichever wallets your browser announces.</p>
            </div>
          </Panel>

          <Panel title="2. Add the networks" id="s2" note="Two to add, one only to know about">
            <p className={styles.p}>The buttons ask your wallet to add the network. Your wallet asks you first, and nothing is sent to any chain.</p>
            <div className={styles.nets}>
              <Net k="base" role="Where the vault lives. Deploying and funding it happens here." />
              <Net k="lasna" role="Where the watcher lives, and where lREACT is spent." />
              <Net k="unichain" role="Where the leader trades. Only to know about." />
            </div>
          </Panel>

          <Panel title="3. Get Base Sepolia ETH" id="s3">
            <p className={styles.p}>Free test ETH from a faucet. The Coinbase Developer Platform faucet gives up to {BASE_FAUCETS.cdpLimit} ETH per 24 hours; the others rate-limit in a similar way, usually one claim per 24 hours.</p>
            <div className={styles.links}>
              {ext(BASE_FAUCETS.cdpFaucetUrl, "Coinbase Developer Platform faucet")}
              {ext(BASE_FAUCETS.docsUrl, "Base's list of faucets")}
              {ext(BASE_FAUCETS.bridgeDocsUrl, "Bridge to Base (the official guide)")}
            </div>
            <div className={styles.src}>{src(BASE_FAUCETS.source, "Where these figures come from")}</div>
          </Panel>

          <Panel title="4. Get lREACT" id="s4">
            <p className={styles.p}>
              Reactive's faucet turns test ETH into lREACT. Send Base Sepolia ETH to the faucet contract below and the lREACT arrives on Reactive Lasna at your own address. The rate is {REACTIVE_FAUCET.rate}, so {" "}
              0.05 ETH gives 5 lREACT. <b>Send at most {REACTIVE_FAUCET.maxEthPerTx} ETH in one transaction: the most it pays out is {REACTIVE_FAUCET.maxLreactPerTx} lREACT, and anything above {REACTIVE_FAUCET.maxEthPerTx} ETH is lost.</b>
            </p>
            <div className={styles.links} style={{ marginTop: 0 }}>
              <AddressChip address={FAUCETS.baseSepolia.address} chain="base" label="Base Sepolia faucet" />
            </div>
            <p className={styles.quiet} style={{ marginTop: 10 }}>
              If you hold Ethereum Sepolia ETH instead, the faucet contract there works the same way: <span className="mono" style={{ overflowWrap: "anywhere" }}>{FAUCETS.ethereumSepolia.address}</span>{" "}
              <CopyButton value={FAUCETS.ethereumSepolia.address} label="Copy" ariaLabel="Copy the Ethereum Sepolia faucet address" />{" "}
              {ext(`https://sepolia.etherscan.io/address/${FAUCETS.ethereumSepolia.address}`, "on Etherscan")}. Reactive documents both, and says any Ethereum-compatible wallet can make the transfer.
            </p>
            <div className={styles.links}>{ext(REACTIVE_FAUCET.docsUrl, "Reactive's documentation: Lasna testnet and faucet")}</div>
            <div className={styles.src}>{src(REACTIVE_FAUCET.source, "Where these figures come from")}</div>
          </Panel>

          <Panel title="5. Get test tokens" id="s5">
            {OPEN_MINT.open ? (
              <>
                <p className={styles.p}>
                  The demo's four test tokens (SBB and SBA on Base Sepolia, SUB and SUA on Unichain Sepolia) can be minted by anyone: each has a <code>mint(address,uint256)</code> that checks nobody, with no cap. They are worth nothing. A vault needs some SBB, the base token on Base. Mint it to your own address, then send it to your vault with an ordinary token transfer.
                </p>
                <div className={styles.cmdHead}>
                  <span>Mint 100 SBB to yourself</span>
                  <CopyButton value={MINT_COMMAND} label="Copy command" ariaLabel="Copy the command that mints 100 SBB" />
                </div>
                <pre className={styles.cmd}>{MINT_COMMAND}</pre>
                <p className={styles.quiet} style={{ marginTop: 10 }}>
                  Needs <code>cast</code> from Foundry, and your key in <code>$KEY</code> for a wallet that holds a little Base Sepolia ETH. You can also call <code>mint</code> from the explorer's Write contract tab if you prefer a wallet prompt.
                </p>
                <div className={styles.links}>
                  <AddressChip address={TOKENS.SBB.address} chain="base" label="SBB" />
                  {ext(`${CHAINS.base.explorer}/address/${TOKENS.SBB.address}?tab=write_contract`, "Write contract, on the explorer")}
                </div>
                <div className={styles.src}>{src(OPEN_MINT.source, "How this was checked")}</div>
              </>
            ) : (
              <p className={styles.p}>The demo tokens cannot be minted by visitors.</p>
            )}
          </Panel>

          <Panel title="6. What a pair can and cannot do" id="s6">
            <ul className={styles.limits}>
              <li>
                <b>A pair can only use pools that already exist.</b> The setup does not create pools. The vault's pool and the leader's pool must exist and meet the contract's containment rules (depth, fee and tick spacing), or the vault refuses them. The demo's mock-token pools exist and qualify.
              </li>
              <li>
                <b>The demo leader trades only when we run its script.</b> A new pair that follows it can sit idle for a long time. That is normal, not a fault: the Activity page shows a trade the moment one happens.
              </li>
              <li>
                <b>The setup wizard is not built yet.</b> Today a pair is deployed with the repository's deploy script ({ext(repoFile("README.md", "build-and-test"), "README, Build and test")}), starting disabled. This app then follows it: open it by its vault address in the pair selector, connect the wallet that owns it, and try the controls.
              </li>
              <li>This is a testnet prototype. The contracts are not audited, they were reviewed internally. Mainnet costs were not measured.</li>
            </ul>
          </Panel>
        </div>
      </div>
    </>
  );
}
