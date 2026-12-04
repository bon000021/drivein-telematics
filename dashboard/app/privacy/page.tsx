// Public privacy policy — linked from the Google Play listing and the
// app. Lives outside the (app) route group and is exempted from the
// auth gate in lib/supabase/proxy.ts so Play reviewers and users
// without accounts can read it.
//
// Content mirrors the actual data practices decided in the fleet
// data-access model (DriveIn = processor, fleet operator = controller)
// and the off-trip data audit. If a practice changes — new data type,
// new sharing, retention change — update this page IN THE SAME PR.

export const metadata = {
  title: "DriveIn — Privacy Policy",
};

const EFFECTIVE_DATE = "5 July 2026";
const CONTACT_EMAIL = "contact@example.com";

export default function PrivacyPolicyPage() {
  return (
    <div className="min-h-screen bg-background text-foreground">
      <div className="max-w-3xl mx-auto px-6 py-12 space-y-8">
        <header className="space-y-2">
          <div className="text-lg font-bold tracking-tight">
            Drive<span className="text-primary">In</span>
          </div>
          <h1 className="text-3xl font-semibold tracking-tight">
            Privacy Policy
          </h1>
          <p className="text-sm text-muted-foreground">
            Effective {EFFECTIVE_DATE}
          </p>
        </header>

        <Section title="What DriveIn is">
          <p>
            DriveIn is a driving-safety app used by commercial fleets. It
            records your driving trips and produces a safety score that is
            shared with the fleet operator you drive for. You join a fleet
            by entering a code your fleet manager gives you — DriveIn is
            not a consumer social app and does not build advertising
            profiles.
          </p>
        </Section>

        <Section title="Data we collect, and when">
          <ul className="list-disc pl-5 space-y-2">
            <li>
              <strong>Precise location (including in the background).</strong>{" "}
              While a trip is actively recording, DriveIn collects GPS
              location continuously — including when your screen is off or
              the app is not in the foreground. This is the core function
              of the app: recording the route and speed of your drive. A
              persistent notification is always visible while recording.
              Outside an active trip, location is used only to show your
              position on the in-app map while you are looking at it, and
              is not stored or transmitted.
            </li>
            <li>
              <strong>Motion sensors.</strong> Accelerometer and gyroscope
              readings during active trips, used to detect harsh braking,
              acceleration, and cornering.
            </li>
            <li>
              <strong>Device identifier.</strong> A one-way hashed
              identifier derived from your device, used to link your trips
              to your driver profile across reinstalls. We do not collect
              your advertising ID.
            </li>
            <li>
              <strong>Trip records.</strong> Trip time, duration, distance,
              route, speeds, driving events, and the resulting safety
              scores.
            </li>
            <li>
              <strong>Profile details.</strong> Your name and phone number
              (and optionally email), typically entered by your fleet
              manager when adding you to their fleet.
            </li>
          </ul>
        </Section>

        <Section title="What we use it for">
          <ul className="list-disc pl-5 space-y-2">
            <li>Recording and scoring your driving trips.</li>
            <li>
              Showing you your own trips, scores, trends, and coaching
              feedback in the app.
            </li>
            <li>
              Providing your fleet operator a dashboard of their drivers'
              trips and safety scores.
            </li>
            <li>Improving the accuracy of trip detection and scoring.</li>
          </ul>
          <p className="mt-3">
            We do not sell your data. We do not show ads. We do not use
            your data for advertising or share it with data brokers.
          </p>
        </Section>

        <Section title="Who can see your data">
          <ul className="list-disc pl-5 space-y-2">
            <li>
              <strong>You</strong> — your trips and scores, in the app.
            </li>
            <li>
              <strong>Your fleet operator</strong> — the fleet you joined
              acts as the controller of your driving data and can see its
              drivers' names, contact details, trips, routes, and scores
              on their dashboard. While a trip is actively recording, the
              fleet operator can also see that you are currently driving,
              your trip duration and distance so far, and your last
              reported position.
            </li>
            <li>
              <strong>DriveIn</strong> — we operate the service on the
              fleet's behalf (as a data processor) and access data only to
              run and support the service.
            </li>
            <li>
              <strong>Service providers</strong> — data is stored with our
              cloud database provider (Supabase) and transmitted over
              encrypted connections (HTTPS/TLS).
            </li>
          </ul>
        </Section>

        <Section title="Retention and deletion">
          <p>
            Trip data is retained while your driver profile is active with
            a fleet. You can request deletion of individual trips or of
            all your data by contacting your fleet manager, or by emailing
            us at{" "}
            <a className="underline" href={`mailto:${CONTACT_EMAIL}`}>
              {CONTACT_EMAIL}
            </a>
            . Deletion requests are honoured within 30 days.
          </p>
        </Section>

        <Section title="Your choices">
          <ul className="list-disc pl-5 space-y-2">
            <li>
              Trips record only when started — you control when recording
              begins and ends.
            </li>
            <li>
              You can revoke location or sensor permissions at any time in
              system settings; the app will stop recording (and will tell
              you what stopped working).
            </li>
            <li>
              You can leave a fleet and request removal of your profile at
              any time.
            </li>
          </ul>
        </Section>

        <Section title="Children">
          <p>
            DriveIn is intended for licensed drivers aged 18 and over. We
            do not knowingly collect data from children.
          </p>
        </Section>

        <Section title="Changes and contact">
          <p>
            If our practices change we will update this page and the
            effective date above. Questions or requests:{" "}
            <a className="underline" href={`mailto:${CONTACT_EMAIL}`}>
              {CONTACT_EMAIL}
            </a>
            .
          </p>
        </Section>
      </div>
    </div>
  );
}

function Section({
  title,
  children,
}: {
  title: string;
  children: React.ReactNode;
}) {
  return (
    <section className="space-y-3">
      <h2 className="text-xl font-semibold tracking-tight">{title}</h2>
      <div className="text-sm leading-relaxed text-muted-foreground space-y-2">
        {children}
      </div>
    </section>
  );
}
