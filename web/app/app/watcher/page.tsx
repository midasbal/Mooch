import type { Metadata } from "next";
import { Watcher } from "@/components/app/Watcher";

export const metadata: Metadata = { title: "Watcher" };

export default function WatcherPage() {
  return <Watcher />;
}
