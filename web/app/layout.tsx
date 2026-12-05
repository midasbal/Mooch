import type { Metadata, Viewport } from "next";
import localFont from "next/font/local";
import "./globals.css";
import { PreviewProvider } from "@/lib/preview";

// Every font is self-hosted from web/fonts (official release files, see public/fonts for the licences).
// Only the defaults are preloaded. The others load when the control panel switches to them.
const instrument = localFont({
  src: "../fonts/InstrumentSans-Variable.woff2",
  variable: "--f-instrument",
  weight: "400 700",
  display: "swap",
});
const hanken = localFont({
  src: "../fonts/HankenGrotesk-Variable.woff2",
  variable: "--f-hanken",
  weight: "100 900",
  display: "swap",
  preload: false,
});
const schibsted = localFont({
  src: "../fonts/SchibstedGrotesk-Variable.woff2",
  variable: "--f-schibsted",
  weight: "400 900",
  display: "swap",
  preload: false,
});
const geist = localFont({
  src: "../fonts/Geist-Variable.woff2",
  variable: "--f-geist",
  weight: "100 900",
  display: "swap",
  preload: false,
});
const geistMono = localFont({
  src: "../fonts/GeistMono-Variable.woff2",
  variable: "--f-geist-mono",
  weight: "100 900",
  display: "swap",
});
const plexMono = localFont({
  src: [
    { path: "../fonts/IBMPlexMono-Regular.woff2", weight: "400", style: "normal" },
    { path: "../fonts/IBMPlexMono-Medium.woff2", weight: "500", style: "normal" },
    { path: "../fonts/IBMPlexMono-SemiBold.woff2", weight: "600", style: "normal" },
  ],
  variable: "--f-plex-mono",
  display: "swap",
  preload: false,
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
  title: "Mooch foundations preview",
  description: "Palette, type, logo, motion and header behaviour for Mooch. Testnet. Not audited, reviewed internally.",
  robots: { index: false, follow: false },
};

export const viewport: Viewport = {
  themeColor: "#0B0C0E",
  colorScheme: "dark",
};

const fontVars = [instrument, hanken, schibsted, geist, geistMono, plexMono, instrumentSerif]
  .map((f) => f.variable)
  .join(" ");

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html
      lang="en"
      className={fontVars}
      data-accent="orange"
      data-grotesk="instrument"
      data-mono="geist"
      data-backdrop="dots"
      data-motion="system"
    >
      <body>
        <PreviewProvider>{children}</PreviewProvider>
      </body>
    </html>
  );
}
