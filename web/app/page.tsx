import { Beat1 } from "@/components/site/Beat1";
import { Beat2 } from "@/components/site/Beat2";
import { BuiltOn } from "@/components/site/BuiltOn";
import { Faq } from "@/components/site/Faq";
import { EnterSection } from "@/components/site/EnterSection";
import { Footer } from "@/components/site/Footer";
import { Header } from "@/components/site/Header";
import { Hero } from "@/components/site/Hero";
import { Limits } from "@/components/site/Limits";
import { BackToTop } from "@/components/site/BackToTop";
import { Reveals } from "@/components/site/Reveals";
import { REPO_URL } from "@/lib/deployments";

export default function Landing() {
  return (
    <>
      <a href="#main" className="skip">
        Skip to content
      </a>
      <Header docsHref={REPO_URL} />
      <main id="main">
        <Hero />
        <BuiltOn />
        <Beat1 />
        <Beat2 />
        <Limits />
        <Faq />
        <EnterSection />
      </main>
      <Footer />
      <BackToTop />
      <Reveals />
    </>
  );
}
