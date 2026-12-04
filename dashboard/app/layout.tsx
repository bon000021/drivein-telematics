import type { Metadata } from "next";
import { Inter } from "next/font/google";
import "./globals.css";

// Inter matches the phone app's bundled font (see Flutter
// pubspec/assets) so fleet manager + driver views feel like one
// product. Subset to latin since the dashboard is English-only;
// the driver-facing Hindi UI lives on the phone.
const inter = Inter({
  variable: "--font-inter",
  subsets: ["latin"],
  display: "swap",
});

export const metadata: Metadata = {
  title: "DriveIn Fleet Console",
  description: "Driver scoring and trip insights for your fleet.",
};

export default function RootLayout({
  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html
      lang="en"
      className={`${inter.variable} h-full antialiased`}
    >
      <body
        // Grammarly and a handful of other browser extensions inject
        // attributes (e.g. `data-new-gr-c-s-check-loaded`) onto the
        // body after server HTML arrives but before React hydrates.
        // suppressHydrationWarning tells React to ignore attribute
        // mismatches on THIS element only — the children still get
        // full hydration checks. Without this, every dev session
        // running Grammarly throws a noisy console error on first
        // load. Standard escape hatch for this exact case; see
        // https://nextjs.org/docs/messages/react-hydration-error.
        suppressHydrationWarning
        className="min-h-full flex flex-col bg-background text-foreground"
      >
        {children}
      </body>
    </html>
  );
}
