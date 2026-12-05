import type { Metadata } from "next";
import { Leader } from "@/components/app/Leader";

export const metadata: Metadata = { title: "Leader" };

export default function LeaderPage() {
  return <Leader />;
}
