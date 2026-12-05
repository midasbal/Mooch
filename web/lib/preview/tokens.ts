// Palette tokens from the design review, section 1.3. The CSS variables in styles/tokens.css must match these hex values.

export type TokenRole = "text" | "control" | "decoration" | "surface" | "state";

export interface Token {
  name: string;
  css: string;
  hex: string;
  role: TokenRole;
  note: string;
}

export const INK = "#0B0C0E";
export const SURFACE = "#131418";

export const BASE_TOKENS: Token[] = [
  { name: "ink", css: "--ink", hex: INK, role: "surface", note: "Page base" },
  { name: "surface", css: "--surface", hex: SURFACE, role: "surface", note: "Cards. Needs a border" },
  { name: "line", css: "--line", hex: "#24262C", role: "decoration", note: "Decoration only. Fails 3:1" },
  { name: "line-control", css: "--line-control", hex: "#62646E", role: "control", note: "Inputs, buttons, focus rings (3:1)" },
  { name: "bone", css: "--bone", hex: "#ECE9E2", role: "text", note: "Text" },
  { name: "muted", css: "--muted", hex: "#8B8A92", role: "text", note: "Body at 16 px" },
  { name: "muted-small", css: "--muted-small", hex: "#9A99A1", role: "text", note: "11 to 12 px mono labels" },
];

export interface AccentOption {
  key: "orange" | "blue" | "chartreuse";
  letter: "A" | "B" | "C";
  name: string;
  hex: string;
  for: string;
  against: string;
}

export const ACCENTS: AccentOption[] = [
  {
    key: "orange",
    letter: "A",
    name: "Signal orange",
    hex: "#FF6A2B",
    for: "Distinct from the usual crypto colours. Leaves green and red free.",
    against: "Near MetaMask orange in the connect modal. Near amber if warnings drift.",
  },
  {
    key: "blue",
    letter: "B",
    name: "Cold mirror blue",
    hex: "#5B8CFF",
    for: "Fits the mirror idea.",
    against: "Base's brand blue, so it reads as the Base thing in a three-chain UI.",
  },
  {
    key: "chartreuse",
    letter: "C",
    name: "Acid chartreuse",
    hex: "#C6F432",
    for: "Very legible and loud.",
    against: "Reads as crypto, and sits close to the green used for buy and profit.",
  },
];

export const STATE_TOKENS: Token[] = [
  { name: "ok", css: "--ok", hex: "#5FAF8B", role: "state", note: "Healthy, enabled" },
  { name: "warn", css: "--warn", hex: "#D9C35B", role: "state", note: "Reserve low, ETH low" },
  { name: "bad", css: "--bad", hex: "#E5484D", role: "state", note: "Debt, latch tripped, failed" },
  { name: "info", css: "--info", hex: "#7C8CA8", role: "state", note: "Exit-only, paused, neutral" },
];

export const TRADE_TOKENS: Token[] = [
  { name: "buy", css: "--buy", hex: "#4CAF7D", role: "state", note: "Buy, profit. Never status" },
  { name: "sell", css: "--sell", hex: "#E5484D", role: "state", note: "Sell, loss. Never status" },
];
