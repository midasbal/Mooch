// Copy that more than one component uses, kept in one place. Figures and hashes do not live here: see facts.ts.

/** The honest line under the Built on row. It denies a relationship, so it is the one sentence the copy lint lets through. */
export const HONEST_LINE = "It is not affiliated with, endorsed by or partnered with any of them.";

export const NOT_AUDITED = "Testnet. Not audited, reviewed internally.";

export const BUILDATHON = "Built for the Reactive Omni Buildathon.";

/** In this order. A logo can be added to an entry later (BuiltOn.tsx renders one beside the name when it has one). */
export const BUILT_ON: { name: string }[] = [{ name: "Reactive Network" }, { name: "Uniswap v4" }, { name: "Unichain" }, { name: "Base" }];
