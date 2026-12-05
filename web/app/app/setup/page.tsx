import type { Metadata } from "next";
import { Setup } from "@/components/app/Setup";

export const metadata: Metadata = {
  title: "Set up your own pair",
  description: "Deploy your own Mooch watcher and vault on testnet, bind them and switch mirroring on, step by step.",
};

export default function SetupPage() {
  return <Setup />;
}
