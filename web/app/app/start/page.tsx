import type { Metadata } from "next";
import { Start } from "@/components/app/Start";

export const metadata: Metadata = {
  title: "Try it yourself",
  description: "What you need to connect your own wallet and run your own Mooch pair on testnet.",
};

export default function StartPage() {
  return <Start />;
}
