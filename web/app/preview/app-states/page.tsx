import type { Metadata } from "next";
import { StatesGallery } from "@/components/app/StatesGallery";

export const metadata: Metadata = {
  title: "App states, not the product",
  description: "Every state of the app's shared components.",
  robots: { index: false, follow: false },
};

export default function AppStates() {
  return <StatesGallery />;
}
