// Public data-deletion request page — the "Delete data URL" for the
// Google Play Data safety form. Play requires this page to (1) name
// the app, (2) prominently state the steps to request deletion, and
// (3) specify what is deleted vs kept and any retention period.
// Auth-gate-exempt like /privacy and /contact.

export const metadata = {
  title: "DriveIn — Delete your data",
};

const CONTACT_EMAIL = "contact@example.com";

export default function DeleteDataPage() {
  return (
    <div className="min-h-screen bg-background text-foreground">
      <div className="max-w-3xl mx-auto px-6 py-12 space-y-8">
        <header className="space-y-2">
          <div className="text-lg font-bold tracking-tight">
            Drive<span className="text-primary">In</span>
          </div>
          <h1 className="text-3xl font-semibold tracking-tight">
            Delete your data
          </h1>
          <p className="text-sm text-muted-foreground">
            For drivers using the DriveIn app.
          </p>
        </header>

        <section className="space-y-3">
          <h2 className="text-xl font-semibold tracking-tight">
            How to request deletion
          </h2>
          <ol className="list-decimal pl-5 space-y-2 text-sm leading-relaxed text-muted-foreground">
            <li>
              Email{" "}
              <a className="underline" href={`mailto:${CONTACT_EMAIL}`}>
                {CONTACT_EMAIL}
              </a>{" "}
              with the subject <strong>&ldquo;Delete my data&rdquo;</strong>.
            </li>
            <li>
              Include the name and phone number you registered with in the
              app, and (if you know it) the fleet you drive for — this is
              how we find your records.
            </li>
            <li>
              We confirm the request and complete deletion within{" "}
              <strong>30 days</strong>, then email you confirmation.
            </li>
          </ol>
          <p className="text-sm text-muted-foreground">
            You can also ask your fleet manager to request deletion on your
            behalf, or to delete individual trips from their dashboard.
          </p>
        </section>

        <section className="space-y-3">
          <h2 className="text-xl font-semibold tracking-tight">
            What gets deleted
          </h2>
          <ul className="list-disc pl-5 space-y-2 text-sm leading-relaxed text-muted-foreground">
            <li>
              Your driver profile — name, phone number, and email (if
              provided).
            </li>
            <li>
              All your trip records — routes, locations, speeds, driving
              events, and safety scores.
            </li>
            <li>The device identifier linking your phone to your profile.</li>
          </ul>
        </section>

        <section className="space-y-3">
          <h2 className="text-xl font-semibold tracking-tight">
            What may be kept
          </h2>
          <ul className="list-disc pl-5 space-y-2 text-sm leading-relaxed text-muted-foreground">
            <li>
              Administrative audit records of account actions (e.g. that a
              deletion was performed), retained without your personal
              details where required for security and compliance.
            </li>
            <li>
              Data stored locally on your own phone — uninstalling the app
              removes it.
            </li>
          </ul>
          <p className="text-sm text-muted-foreground">
            There is no additional retention period beyond the 30-day
            processing window. See our{" "}
            <a className="underline" href="/privacy">
              Privacy Policy
            </a>{" "}
            for full details.
          </p>
        </section>
      </div>
    </div>
  );
}
