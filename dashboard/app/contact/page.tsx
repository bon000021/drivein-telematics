// Public contact page — linked from the Play Store listing and the
// privacy policy. Same public-route treatment as /privacy (exempted
// from the auth gate in lib/supabase/proxy.ts).

export const metadata = {
  title: "DriveIn — Contact",
};

const CONTACT_EMAIL = "contact@example.com";

export default function ContactPage() {
  return (
    <div className="min-h-screen bg-background text-foreground">
      <div className="max-w-3xl mx-auto px-6 py-12 space-y-6">
        <header className="space-y-2">
          <div className="text-lg font-bold tracking-tight">
            Drive<span className="text-primary">In</span>
          </div>
          <h1 className="text-3xl font-semibold tracking-tight">
            Contact us
          </h1>
        </header>
        <p className="text-sm leading-relaxed text-muted-foreground">
          Questions about the app, your data, or joining a fleet — or a
          privacy request (access, correction, deletion):
        </p>
        <p className="text-lg">
          <a className="underline" href={`mailto:${CONTACT_EMAIL}`}>
            {CONTACT_EMAIL}
          </a>
        </p>
        <p className="text-sm text-muted-foreground">
          We aim to respond within 3 working days. Privacy requests are
          honoured within 30 days — see our{" "}
          <a className="underline" href="/privacy">
            Privacy Policy
          </a>
          .
        </p>
      </div>
    </div>
  );
}
