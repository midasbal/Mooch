import type { Metadata } from "next";
import localFont from "next/font/local";
import { PreviewProvider } from "@/lib/preview/preview";
import "@/styles/preview.css";

// The fonts only the foundations preview needs. The decided fonts (Schibsted Grotesk, Geist Mono, Instrument Serif) are in the
// root layout. Nothing here is preloaded: the control panel loads a face when it is first selected.
const instrument = localFont({
  src: "../../fonts/InstrumentSans-Variable.woff2",
  variable: "--f-instrument",
  weight: "400 700",
  display: "swap",
  preload: false,
});
const hanken = localFont({
  src: "../../fonts/HankenGrotesk-Variable.woff2",
  variable: "--f-hanken",
  weight: "100 900",
  display: "swap",
  preload: false,
});
const geist = localFont({
  src: "../../fonts/Geist-Variable.woff2",
  variable: "--f-geist",
  weight: "100 900",
  display: "swap",
  preload: false,
});
const plexMono = localFont({
  src: [
    { path: "../../fonts/IBMPlexMono-Regular.woff2", weight: "400", style: "normal" },
    { path: "../../fonts/IBMPlexMono-Medium.woff2", weight: "500", style: "normal" },
    { path: "../../fonts/IBMPlexMono-SemiBold.woff2", weight: "600", style: "normal" },
  ],
  variable: "--f-plex-mono",
  display: "swap",
  preload: false,
});

export const metadata: Metadata = {
  title: "Foundations preview, not the product",
  description: "Palette, type, logo, motion and header behaviour for Mooch. Testnet. Not audited, reviewed internally.",
  robots: { index: false, follow: false },
};

const fontClasses = [instrument, hanken, geist, plexMono].map((f) => f.variable).join(" ");

export default function PreviewLayout({ children }: { children: React.ReactNode }) {
  return <PreviewProvider fontClasses={fontClasses}>{children}</PreviewProvider>;
}
