import { DocView } from "@/components/docs/DocView";
import { DOC_PAGES } from "@/lib/docs/generated";

export default function DocsHome() {
  return <DocView page={DOC_PAGES.find((p) => p.slug === "introduction")!} />;
}
