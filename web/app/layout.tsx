import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";

// The decided fonts, self-hosted from web/fonts (official release files, licences in public/fonts).
// Schibsted Grotesk for headlines and UI, Geist Mono for hashes and numbers, Instrument Serif for the few quiet labels.
const schibsted = localFont({
  src: "../fonts/SchibstedGrotesk-Variable.woff2",
  variable: "--f-schibsted",
  weight: "400 900",
  display: "swap",
});
const geistMono = localFont({
  src: "../fonts/GeistMono-Variable.woff2",
  variable: "--f-geist-mono",
  weight: "100 900",
  display: "swap",
});
const instrumentSerif = localFont({
  src: [
    { path: "../fonts/InstrumentSerif-Regular.woff2", weight: "400", style: "normal" },
    { path: "../fonts/InstrumentSerif-Italic.woff2", weight: "400", style: "italic" },
  ],
  variable: "--f-instrument-serif",
  display: "swap",
  preload: false,
});

export const metadata: Metadata = {
  title: "Mooch: cross-chain copy trading, on testnet",
  description:
    "A wallet you follow swaps on Unichain, and your own vault on Base follows. Testnet only. Not audited, reviewed internally.",
  openGraph: {
    title: "Mooch: cross-chain copy trading, on testnet",
    description: "Your funds stay in a vault only you can withdraw from. Testnet only. Not audited, reviewed internally.",
    type: "website",
  },
};

export const viewport: Viewport = {
  themeColor: "#0B0C0E",
  colorScheme: "dark",
  viewportFit: "cover", // lets the back-to-top button respect the safe-area insets on phones
};

const fontVars = [schibsted, geistMono, instrumentSerif].map((f) => f.variable).join(" ");

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" className={fontVars}>
      <body>{children}</body>
    </html>
  );
}
