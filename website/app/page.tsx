import { Nav } from "@/components/Nav";
import { Hero } from "@/components/Hero";
import { Story } from "@/components/Story";
import { HowItWorks } from "@/components/HowItWorks";
import { RealApp } from "@/components/RealApp";
import { Features } from "@/components/Features";
import { Science } from "@/components/Science";
import { Engineering } from "@/components/Engineering";
import { Blog } from "@/components/Blog";
import { Download } from "@/components/Download";
import { Footer } from "@/components/Footer";

export default function Page() {
  return (
    <main className="relative overflow-x-hidden">
      <Nav />
      <Hero />
      <Story />
      <HowItWorks />
      <RealApp />
      <Features />
      <Science />
      <Engineering />
      <Blog />
      <Download />
      <Footer />
    </main>
  );
}
