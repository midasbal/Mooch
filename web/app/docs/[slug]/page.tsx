import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { DocView } from "@/components/docs/DocView";
import { DOC_PAGES } from "@/lib/docs/generated";

export const dynamicParams = false;
export function generateStaticParams() {
  return DOC_PAGES.filter((p) => p.slug !== "introduction").map((p) => ({ slug: p.slug }));
}
export async function generateMetadata({ params }: { params: Promise<{ slug: string }> }): Promise<Metadata> {
  const { slug } = await params;
  const p = DOC_PAGES.find((x) => x.slug === slug);
  return p ? { title: p.title, description: p.summary } : {};
}
export default async function DocPageRoute({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const p = DOC_PAGES.find((x) => x.slug === slug && x.slug !== "introduction");
  if (!p) notFound();
  return <DocView page={p} />;
}
