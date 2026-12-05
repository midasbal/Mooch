// The FAQ: ten questions a careful person would ask, answered plainly. The wit is in the wording, never in a fact, and
// never softens a risk. Every figure comes from facts.ts, every sentence leans on a claim in facts.ts CLAIMS, and each answer
// ends with a source chip. Server-only data: do not import this from a client component.

import { COST, LATENCY, README_LINKS, SAMPLE, UNDELIVERED } from "./facts.ts";

export interface FaqSource {
  label: string;
  href: string;
}
export interface FaqItem {
  /** the id of the <details>, so #faq-<slug> opens it */
  id: string;
  question: string;
  answer: string;
  sources: FaqSource[];
}

const R = "’"; // typographic apostrophe

export const FAQ: FaqItem[] = [
  {
    id: "faq-freeloading",
    question: "Is a product called Mooch not just freeloading on its leaders?",
    answer: `The name is a joke about following someone else${R}s trades, and the only joke about money on this page. The leader is not paid, not asked and not told: the watcher reads public transfers, and the contracts never pay or notify a leader. On this demo the leader is a wallet we drive with a script, so the one party being followed is us.`,
    sources: [
      { label: "README, Status and scope", href: README_LINKS.status },
      { label: "README, Detection", href: README_LINKS.detection },
    ],
  },
  {
    id: "faq-who-can-move-funds",
    question: "Who can move my funds?",
    answer: `Nobody but you can withdraw, and a withdrawal always pays the owner. The vault itself trades when the Reactive network delivers a callback, inside the limits you set. Two caveats. The watcher has its own owner, who can pause it, retire it, drain its reserve or change the tokens it follows, which cuts your exit signals. And if the Reactive network stops delivering, mirroring stops; you can still withdraw. Hold both owner roles together.`,
    sources: [
      { label: "README, What you must trust", href: README_LINKS.mustTrust },
      { label: "README, Your switches and recoveries", href: README_LINKS.switches },
    ],
  },
  {
    id: "faq-leaders-price",
    question: "Do I get the leader" + R + "s price?",
    answer: `No. The vault follows the leader${R}s direction and proportions at your chain${R}s prices; it does not copy fills. A buy goes through only if it returns at least the leader${R}s own fill ratio less a tolerance, and a price band rejects a pool that has drifted too far. The two demo pools were set to the same price, which is why the recorded trade matches to the digit. Real pools are rarely so polite.`,
    sources: [
      { label: "README, What you get", href: README_LINKS.whatYouGet },
      { label: "README, The two bands", href: README_LINKS.bands },
    ],
  },
  {
    id: "faq-about-a-second",
    question: "Why “about a second” and not “a second”?",
    answer: `Because it is a difference between two chains${R} block timestamps, which have one-second resolution. In the live runs the vault${R}s event came ${LATENCY.fastSeconds} second after the leader${R}s swap in ${LATENCY.ratio} delivered callbacks, and ${LATENCY.slowSeconds} seconds in one. It is not a stopwatch, and Reactive does not document any promise that every event is delivered, or delivered in order. “About” is doing real work.`,
    sources: [
      { label: "README, Measured figures", href: README_LINKS.measured },
      { label: "README, Finality and delivery", href: README_LINKS.reorgs },
    ],
  },
  {
    id: "faq-strangers",
    question: "Can a stranger make my vault trade?",
    answer: `Not by trading on the same pool, sending dust or gifting tokens: only the leader${R}s own two transfers with the PoolManager match what the watcher follows. Someone else${R}s swap on the leader${R}s pool cost the watcher nothing in four live tries. The exceptions are the leader${R}s own liquidity operations, which can look like a swap, and a hostile hook on the leader${R}s pool. Pick a leader with that in mind.`,
    sources: [{ label: "README, Detection", href: README_LINKS.detection }],
  },
  {
    id: "faq-missed-trades",
    question: "Can it miss a trade?",
    answer: `Yes. ${UNDELIVERED.ratio} leader swaps in the live runs were never delivered, all while a contract was in debt, and they were dropped, not queued. Reactive does not document any promise that every event is delivered. A missed sale leaves the vault${R}s record of the leader${R}s position too high. After any outage, compare your holdings with the leader${R}s.`,
    sources: [
      { label: "README, Swaps missed during debt", href: README_LINKS.missedDebt },
      { label: "README, Finality and delivery", href: README_LINKS.reorgs },
    ],
  },
  {
    id: "faq-stop-it",
    question: "How do I stop it?",
    answer: `Two switches and one door. Exit-only stops new buys while sells still follow the leader out. Freeze stops everything, exits included, so use it knowing that. Withdraw works in any state and moves your tokens to you without selling them. Buys are capped by your limits. Exits are not capped, on purpose, so that a limit never keeps you in a position.`,
    sources: [
      { label: "README, Your switches and recoveries", href: README_LINKS.switches },
      { label: "README, Safety model", href: README_LINKS.safety },
    ],
  },
  {
    id: "faq-cost",
    question: "What does it cost to run?",
    answer: `On testnet the watcher paid about ${COST.watcherLreactPerSwap} lREACT per leader swap, so ${COST.fundLreact} lREACT lasts ${COST.fundSwaps} swaps. The vault pays each callback from its own ETH, a few millionths of an ETH at testnet prices. You keep both funded by hand and watch their warnings. Mainnet costs were not measured, so we are not guessing.`,
    sources: [
      { label: "README, Measured figures", href: README_LINKS.measured },
      { label: "README, Funding and debt", href: README_LINKS.funding },
      { label: "Try it yourself", href: "/app/start/" },
    ],
  },
  {
    id: "faq-audit-mainnet",
    question: "Has it had an audit? Is it on mainnet?",
    answer: `No, and no. The code was reviewed internally by us, which is not an audit, and no review pass covered the last contract change, the operations scripts or this website. It runs on three testnets with mock tokens. There is no mainnet deployment yet. A mainnet version is planned.`,
    sources: [
      { label: "README, Status and scope", href: README_LINKS.status },
      { label: "README, Testing and review", href: README_LINKS.testing },
    ],
  },
  {
    id: "faq-follow-anyone",
    question: "Can I follow anyone I like?",
    answer: `Not yet. One leader, one vault, one watcher: the pair is bound for life, and the demo has one leader, ours. Only trades of one token for another against the Uniswap v4 PoolManager are followed, so many wallets give you little to copy: in a thin sample of ${SAMPLE.wallets} wallets in November 2026, ${SAMPLE.ratio} swaps were mirrorable. An indication, not a statistic.`,
    sources: [
      { label: "README, Status and scope", href: README_LINKS.status },
      { label: "README, Uniswap v2 and v3", href: README_LINKS.v2v3 },
    ],
  },
];

