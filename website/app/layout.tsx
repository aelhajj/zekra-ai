import type { Metadata } from "next";
import "./globals.css";

export const metadata: Metadata = {
  title: "Zekra · ذكرة · Memory care for the moments that matter",
  description:
    "Zekra helps people living with Alzheimer's recognize the faces and stories around them. Built with Gemma 4, on-device, private. Dedicated to a grandmother.",
  openGraph: {
    title: "Zekra · Memory care for the moments that matter",
    description:
      "A photo of someone you love. A name. A shared memory. Zekra brings them back.",
    type: "website",
  },
  icons: { icon: "/favicon.svg" },
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en" className="dark">
      <head>
        <link rel="preconnect" href="https://fonts.googleapis.com" />
        <link rel="preconnect" href="https://fonts.gstatic.com" crossOrigin="" />
        <link
          rel="stylesheet"
          href="https://fonts.googleapis.com/css2?family=Fraunces:ital,opsz,wght@0,9..144,300..700;1,9..144,300..700&family=Inter:wght@400;500;600;700&display=swap"
        />
      </head>
      <body className="font-body antialiased grain">{children}</body>
    </html>
  );
}
