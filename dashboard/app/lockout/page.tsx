// Lockout screen.
//
// Shown to users who have a valid Supabase Auth session but no
// matching row in `fleet_users` — meaning they were invited but
// haven't been mapped to a fleet yet. Cold by design (Decision 2c
// in the planning conversation): no self-service request, no
// onboarding flow. The user contacts DriveIn out-of-band and we
// add them via SQL.

import Link from "next/link";
import { Button } from "@/components/ui/button";
import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";

export default function LockoutPage() {
  return (
    <main className="flex-1 grid place-items-center px-4 py-12">
      <Card className="w-full max-w-md">
        <CardHeader>
          <CardTitle>Not yet authorised</CardTitle>
          <CardDescription>
            Your sign-in worked, but you&apos;re not mapped to any fleet.
            That mapping is set up by your DriveIn contact.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-4">
          <p className="text-sm text-muted-foreground">
            If you were told to expect access, reply to the email that
            invited you. Otherwise, this dashboard isn&apos;t for you.
          </p>
          <Button asChild variant="outline" className="w-full">
            <Link href="/auth/signout">Sign out</Link>
          </Button>
        </CardContent>
      </Card>
    </main>
  );
}
