// Copy that more than one component uses, kept in one place. Figures and hashes do not live here: see facts.ts.

/** The honest line under the Built on row. It denies a relationship, so it is the one sentence the copy lint lets through. */
export const HONEST_LINE = "It is not affiliated with, endorsed by or partnered with any of them.";

export const NOT_AUDITED = "Testnet. Not audited, reviewed internally.";

export const BUILDATHON = "Built for the Reactive Omni Buildathon.";

export interface BuiltOnItem {
  name: string;
  /** an unmodified official file in public/brands, shown at a fixed height (never stretched) */
  logo: { src: string; w: number; h: number };
  /** display height in px at desktop sizes; the lockups carry different padding, so each is set to look level with the others */
  height?: number;
  /** a short mark shown beside the logo when the logo does not say it (the version) */
  tag?: string;
}

/** In this order. Sources and rules for each file are in public/brands/SOURCES.txt. */
export const BUILT_ON: BuiltOnItem[] = [
  { name: "Reactive Network", logo: { src: "/brands/reactive-logotype-white.svg", w: 159, h: 32 } },
  { name: "Uniswap v4", logo: { src: "/brands/uniswap-horizontal-white.svg", w: 1001, h: 251 }, tag: "v4" },
  { name: "Unichain", logo: { src: "/brands/unichain-lockup-light.svg", w: 1010, h: 244 } },
  { name: "Base", logo: { src: "/brands/base-lockup-white.svg", w: 1280, h: 324 }, height: 18 },
];
