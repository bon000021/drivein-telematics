"use client";

// Login page — magic-link only.
//
// Why magic link (and not password): cuts setup friction for fleet
// managers, eliminates "forgot password" support tickets, and uses
// the same email each manager already gave you. Supabase project
// has signups DISABLED globally (per Decision 2c), so the only way
// an account exists is via Authentication → Users → Invite. This
// form silently no-ops on bogus emails — anyone who lands here
// without an invite will type their email, see the "check your
// inbox" success state, and find nothing in their inbox. That's
// fine; we don't leak which emails are real.

import { useState } from "react";
import { createSupabaseBrowserClient } from "@/lib/supabase/client";
import { Button } from "@/components/ui/button";
import {
  Card,
  CardContent,
  CardDescription,
  CardFooter,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

type State =
  | { kind: "idle" }
  | { kind: "sending" }
  | { kind: "sent" }
  | { kind: "error"; message: string };

export default function LoginPage() {
  const [email, setEmail] = useState("");
  const [state, setState] = useState<State>({ kind: "idle" });

  async function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const trimmed = email.trim().toLowerCase();
    if (!trimmed) return;

    setState({ kind: "sending" });
    const supabase = createSupabaseBrowserClient();
    const { error } = await supabase.auth.signInWithOtp({
      email: trimmed,
      options: {
        // Where the magic link sends them after they click it.
        // The /auth/callback route exchanges the code for a session
        // cookie, then redirects into the protected app.
        emailRedirectTo: `${window.location.origin}/auth/callback`,
        // Public sign-ups are disabled at the Supabase project level
        // (Decision 2c). Sending `shouldCreateUser: false` is
        // belt-and-suspenders so a misconfigured project can't
        // accidentally start letting strangers in.
        shouldCreateUser: false,
      },
    });

    if (error) {
      setState({ kind: "error", message: error.message });
      return;
    }
    setState({ kind: "sent" });
  }

  return (
    <main className="flex-1 grid place-items-center px-4 py-12">
      <Card className="w-full max-w-sm">
        <CardHeader>
          <CardTitle className="text-2xl">
            Drive<span className="text-primary">In</span> Fleet Console
          </CardTitle>
          <CardDescription>
            Sign in with the email your DriveIn contact invited.
          </CardDescription>
        </CardHeader>
        <form onSubmit={onSubmit}>
          <CardContent className="space-y-2">
            <Label htmlFor="email">Work email</Label>
            <Input
              id="email"
              type="email"
              autoComplete="email"
              required
              placeholder="you@yourfleet.com"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              disabled={state.kind === "sending" || state.kind === "sent"}
            />
            {state.kind === "error" && (
              <p className="text-sm text-destructive pt-2">{state.message}</p>
            )}
            {state.kind === "sent" && (
              <p className="text-sm text-muted-foreground pt-2">
                Check your inbox for a sign-in link. It expires in 1 hour.
              </p>
            )}
          </CardContent>
          <CardFooter className="mt-6">
            <Button
              type="submit"
              className="w-full"
              disabled={state.kind === "sending" || state.kind === "sent"}
            >
              {state.kind === "sending"
                ? "Sending…"
                : state.kind === "sent"
                  ? "Link sent"
                  : "Send magic link"}
            </Button>
          </CardFooter>
        </form>
      </Card>
    </main>
  );
}
