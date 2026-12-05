// Measured on the exact files shipped in web/fonts/. Method: fontkit read of the GSUB feature list and digit advance
// widths, then a Chromium render of 0 O 8 at 110 px to look at the zero glyph. Checked 2026-12-05.

export interface FontFact {
  family: string;
  role: "grotesk" | "mono" | "serif";
  tnum: string;
  zero: string;
  weights: string;
  source: string;
}

export const FONT_FACTS: FontFact[] = [
  {
    family: "Instrument Sans",
    role: "grotesk",
    tnum: "Yes. tnum feature. Default digits are proportional, so turn it on",
    zero: "Plain oval",
    weights: "400 to 700 variable, width 75 to 100",
    source: "github.com/Instrument/instrument-sans",
  },
  {
    family: "Hanken Grotesk",
    role: "grotesk",
    tnum: "Yes. Default digits are already tabular (all 560 units). tnum feature also present",
    zero: "Plain oval",
    weights: "100 to 900 variable",
    source: "github.com/marcologous/hanken-grotesk",
  },
  {
    family: "Schibsted Grotesk",
    role: "grotesk",
    tnum: "Yes. tnum feature. Default digits are proportional, so turn it on",
    zero: "Plain oval. A zero feature exists but showed no slash in the render",
    weights: "400 to 900 variable",
    source: "github.com/schibsted/schibsted-grotesk",
  },
  {
    family: "Geist",
    role: "grotesk",
    tnum: "Yes. tnum feature. Default digits are proportional, so turn it on",
    zero: "Plain oval",
    weights: "100 to 900 variable",
    source: "github.com/vercel/geist-font",
  },
  {
    family: "Geist Mono",
    role: "mono",
    tnum: "Not needed, every glyph is 600 units wide",
    zero: "Slashed by default",
    weights: "100 to 900 variable",
    source: "github.com/vercel/geist-font",
  },
  {
    family: "IBM Plex Mono",
    role: "mono",
    tnum: "Not needed, every glyph is 600 units wide",
    zero: "Dotted by default. Slashed with the zero feature",
    weights: "Static 400, 500, 600 shipped",
    source: "github.com/IBM/plex",
  },
  {
    family: "Instrument Serif",
    role: "serif",
    tnum: "No. Statement lines only, never numbers",
    zero: "Not applicable",
    weights: "Regular and italic",
    source: "github.com/Instrument/instrument-serif",
  },
];
