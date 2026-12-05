import type { Metadata } from "next";
import { Positions } from "@/components/app/Positions";

export const metadata: Metadata = { title: "Positions" };

export default function PositionsPage() {
  return <Positions />;
}
