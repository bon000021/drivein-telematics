// Compile-time feature flags.

/// Pilot mode (2026-07-06): hides every not-yet-real surface so fleet
/// pilot drivers never tap into a dead end. What it hides:
///   - Drawer: Learn / Community / Insurance tiles (placeholder pages;
///     pages stay in the IndexedStack so tab indices are stable)
///   - Home: "Report Hazard" action (led to placeholder Community),
///     community snapshot card, add-vehicle nag banner. "View History"
///     stays and now correctly targets Profile (was misrouted to
///     Insurance).
///   - Account: OBD-II Connect Car card + Scan RC tile (dead taps;
///     the real vehicle add/edit tile stays), IDENTITY & VERIFICATION
///     section (Aadhaar / DL / fake mobile number), dead Privacy
///     Settings + Language rows, WhatsApp summaries toggle (API not
///     wired), Terms of Service tile (no ToS document exists), fake
///     Pvt-Ltd/CIN copyright block (simple © line instead), Sign Out
///     button (no auth exists). Privacy Policy tile is LIVE — opens
///     https://example.com/privacy
///   - Settings: NOTIFICATIONS section + "Share anonymous data" toggle
///     (prefs persist but nothing reads them), Terms of Service tile.
///     Privacy Policy tile is LIVE (same URL).
///   - Trip summary: "Export PDF" link (only showed a coming-soon
///     snackbar).
///
/// Flip to false to restore the full consumer-vision UI in one line.
/// Real features (trips, scores, history, share, fleet join,
/// permissions, settings toggles that work, beta tools) are never
/// gated by this.
const bool kPilotMode = true;

/// Beacon prototype in-build switch. Re-enabled 2026-07-13: the
/// decisive drive proved One UI freezes even maximally-exempted Play
/// installs, so the beacon graduated from vehicle-attribution
/// prototype to the Doze-immunity plan — CDM companion pairing with
/// the ESP32 (see lib/beacon/companion_device.dart). Runtime pref
/// (`kBeaconPrototypePref`) still defaults OFF, so shipped builds
/// stay dormant until the toggle is flipped on the Beta screen.
///
/// Before flipping the runtime toggle ON: run Supabase migration 017
/// (beacon columns on trips) or bound-trip uploads 400 into the
/// retry queue.
const bool kBeaconInBuild = true;
