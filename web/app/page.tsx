import { BuiltOn } from "@/components/BuiltOn";
import { ControlPanel } from "@/components/ControlPanel";
import { Enter } from "@/components/Enter";
import { Footer } from "@/components/Footer";
import { Header } from "@/components/Header";
import { Hero } from "@/components/Hero";
import { LogoSection } from "@/components/LogoSection";
import { Palette } from "@/components/Palette";
import { PageHeaderDemo } from "@/components/PageHeaderDemo";
import { States } from "@/components/States";
import { TypeSection } from "@/components/TypeSection";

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
