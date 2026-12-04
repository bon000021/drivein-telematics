// The app shell that wraps every protected page. Two persistent
// regions (header strip + left sidebar) around a `<main>` slot.
//
// Server component on purpose — the viewer it receives is computed
// once per request in the layout, no client-side hydration needed
// for the chrome.

import Link from "next/link";
import {
  BarChart3,
  Gauge,
  History,
  Inbox,
  LogOut,
  ShieldCheck,
  Users,
} from "lucide-react";

import { Button } from "@/components/ui/button";
import type { Viewer } from "@/lib/auth/viewer";
import { cn } from "@/lib/utils";

type NavItem = {
  href: string;
  label: string;
  icon: typeof Gauge;
  adminOnly?: boolean;
  // When true, indent slightly + smaller font — visual grouping
  // for the admin sub-pages under the top-level "Admin" item.
  subItem?: boolean;
  // Optional badge slot — when > 0, renders a small saffron pill
  // showing the count (Requests · 3). Read from server context.
  badgeKey?: "pendingRequests";
};

const NAV: NavItem[] = [
  { href: "/", label: "Overview", icon: Gauge },
  { href: "/drivers", label: "Drivers", icon: Users },
  { href: "/requests", label: "Requests", icon: Inbox,
    badgeKey: "pendingRequests" },
  { href: "/admin", label: "Admin", icon: ShieldCheck, adminOnly: true },
  { href: "/admin/activity", label: "Activity log", icon: History,
    adminOnly: true, subItem: true },
  { href: "/admin/analytics", label: "Analytics", icon: BarChart3,
    adminOnly: true, subItem: true },
];

export function AppShell({
  viewer,
  children,
  pendingRequests = 0,
}: {
  viewer: Viewer;
  children: React.ReactNode;
  pendingRequests?: number;
}) {
  // Fleet display: single fleet → name; multi-fleet → "Fleet name +N";
  // DriveIn admin with no fleet membership → "Admin mode".
  const fleetLabel =
    viewer.fleets.length === 0
      ? "Admin mode"
      : viewer.fleets.length === 1
        ? viewer.fleets[0].name
        : `${viewer.fleets[0].name} +${viewer.fleets.length - 1}`;

  const items = NAV.filter((item) => !item.adminOnly || viewer.isDriveInAdmin);

  return (
    <div className="flex-1 grid grid-cols-[16rem_1fr] grid-rows-[3.5rem_1fr]">
      {/* ── Header ──────────────────────────────────────────────── */}
      <header className="col-span-2 row-start-1 flex items-center justify-between border-b border-border bg-card px-6">
        <div className="flex items-center gap-3">
          <div className="text-lg font-bold tracking-tight">
            Drive<span className="text-primary">In</span>
          </div>
          <div className="hidden md:block text-sm text-muted-foreground">
            {fleetLabel}
          </div>
        </div>
        <div className="flex items-center gap-3">
          <div className="hidden md:block text-sm text-muted-foreground">
            {viewer.email}
          </div>
          <form action="/auth/signout" method="post">
            <Button
              type="submit"
              variant="ghost"
              size="sm"
              className="gap-2"
            >
              <LogOut className="h-4 w-4" />
              <span className="sr-only md:not-sr-only">Sign out</span>
            </Button>
          </form>
        </div>
      </header>

      {/* ── Sidebar ─────────────────────────────────────────────── */}
      <aside className="row-start-2 col-start-1 border-r border-border bg-card">
        <nav className="p-3 space-y-1">
          {items.map((item) => {
            const Icon = item.icon;
            const badgeCount =
              item.badgeKey === "pendingRequests" ? pendingRequests : 0;
            return (
              <Link
                key={item.href}
                href={item.href}
                className={cn(
                  "flex items-center gap-3 rounded-md px-3 py-2 text-sm",
                  "text-muted-foreground hover:bg-accent hover:text-foreground",
                  "transition-colors",
                  item.subItem && "ml-6 text-xs py-1.5",
                )}
              >
                <Icon className={cn(item.subItem ? "h-3.5 w-3.5" : "h-4 w-4")} />
                <span className="flex-1">{item.label}</span>
                {badgeCount > 0 && (
                  <span className="inline-flex items-center justify-center min-w-[1.25rem] h-5 px-1.5 rounded-full bg-primary text-primary-foreground text-[10px] font-semibold tabular-nums">
                    {badgeCount > 99 ? "99+" : badgeCount}
                  </span>
                )}
              </Link>
            );
          })}
        </nav>
      </aside>

      {/* ── Main ────────────────────────────────────────────────── */}
      <main className="row-start-2 col-start-2 overflow-auto">{children}</main>
    </div>
  );
}
