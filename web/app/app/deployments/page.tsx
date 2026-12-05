import type { Metadata } from "next";
import { Deployments } from "@/components/app/Deployments";

export const metadata: Metadata = { title: "Deployments" };

export default function DeploymentsPage() {
  return <Deployments />;
}
