import { ControlPanel } from "@/components/preview/ControlPanel";
import { Footer } from "@/components/preview/PreviewFooter";
import { Header } from "@/components/preview/PreviewHeader";
import { Hero } from "@/components/preview/PreviewHero";
import { BuiltOn } from "@/components/preview/PreviewMarquee";
import { Enter } from "@/components/preview/PreviewEnter";
import { LogoSection } from "@/components/preview/LogoSection";
import { Palette } from "@/components/preview/Palette";
import { PageHeaderDemo } from "@/components/preview/PageHeaderDemo";
import { States } from "@/components/preview/States";
import { TypeSection } from "@/components/preview/TypeSection";

export default function FoundationsPreview() {
  return (
    <>
      <a href="#main" className="skip">
        Skip to content
      </a>
      <Header />
      <main id="main">
        <Hero />
        <Palette />
        <TypeSection />
        <PageHeaderDemo />
        <LogoSection />
        <BuiltOn />
        <States />
        <Enter />
      </main>
      <Footer />
      <ControlPanel />
    </>
  );
}
