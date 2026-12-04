// Shared-preference keys and small pref-backed helpers. Extracted from main.dart
// so non-UI code (scoring, vehicle flow, greetings) can reach them without
// pulling in the full app module.

import 'package:shared_preferences/shared_preferences.dart';

const String kVehicleTypePref = 'vehicle_type';
const String kVehicleRegPref = 'vehicle_reg';
const String kVehicleOwnerPref = 'vehicle_owner';
const String kVehicleVerifiedPref = 'vehicle_verified';

/// First-launch gate for the onboarding flow (language pick → cinematic
/// intro → registration). Flipped to true at the end of the intro, or
/// immediately when the user taps Skip. Independent from [kRegisteredPref]
/// so an already-registered device can still show onboarding after a data
/// wipe, and vice versa.
const String kFirstLaunchCompletePref = 'first_launch_complete';

// Note: there used to be a `kPermissionsExplainedPref` here that gated
// whether the permissions screen was shown. Removed once the screen
// became Required: the source of truth is now the OS's actual permission
// state (checked by `showPermissionsScreenIfNeeded` in
// permissions_screen.dart), not a "have they seen this once" pref.

/// User opt-out for the weekly progress pill on the home dashboard.
/// Default false (pill visible). Flipped via long-press on the card or
/// the Settings → Driving toggle. The home screen also gates the pill on
/// having at least [kProgressPillMinTrips] lifetime trips so a brand-new
/// install doesn't render an empty card.
const String kHideWeeklyProgressPref = 'hide_weekly_progress';
const int kProgressPillMinTrips = 3;

/// Beta-only toggle: when true, trip scoring also runs through
/// [ScoringPipeline] end-of-trip and the result replaces the legacy flat
/// score shown to the user and written to `trips.score`. Both scores are
/// always logged to the CSV so beta testers can compare side-by-side.
/// Default false — the legacy flat score remains the ground truth until
/// the pipeline has proven itself on real trips.
const String kAdvancedScoringPref = 'advanced_scoring_enabled';

// Editable profile name, set at first-launch registration or via
// Profile → Edit Name. Defaults are EMPTY (2026-07-06 — earlier builds
// shipped the developer's own name as the default, which leaked into
// greetings and would have leaked into self-registered driver rows).
// UI rule: no name set → greet without a name ("Good morning", not
// "Good morning, X"); self-registration falls back to 'Driver'.
const String kUserFirstNamePref = 'user_first_name';
const String kUserLastNamePref = 'user_last_name';

/// Phone number collected at first-launch registration (2026-07-06).
/// Sent with the driver's self-registration when they join a fleet so
/// the fleet manager sees a callable number on the pending-approval
/// row. Never shown publicly; empty when registration was skipped.
const String kUserPhonePref = 'user_phone';
const String kDefaultFirstName = '';
const String kDefaultLastName = '';

// Full-name helper used for owner-name matching in the vehicle verification
// flow. Composed from the two editable fields above.
Future<String> getProfileHolderName() async {
  final prefs = await SharedPreferences.getInstance();
  final first = prefs.getString(kUserFirstNamePref) ?? kDefaultFirstName;
  final last = prefs.getString(kUserLastNamePref) ?? kDefaultLastName;
  return '$first $last'.trim();
}

// Fleet pipeline identity. `driver_id` is auto-generated as a UUID on
// first launch so every install has a stable identity for the upload
// queue. `fleet_id` is set manually for now (Beta Testing screen has a
// dev field) — a future onboarding flow will resolve it from a join
// code or partner-issued JWT.
const String kDriverIdPref = 'driver_id';
const String kFleetIdPref = 'fleet_id';

// Vehicle class — drives which ScoringConfig profile the engine uses
// for harsh-event thresholds, speed-limit fallbacks, etc. Mirrors the
// `drivers.vehicle_class` column on the backend. Valid values match
// the check constraint in supabase/schema.sql:
//   'car' (default) | 'auto_rickshaw' | 'school_van' | 'bus'
// Eventually set by the fleet manager via the dashboard; for now
// settable from the Beta Testing dev tile.
const String kVehicleClassPref = 'vehicle_class';
const String kVehicleClassDefault = 'car';
const List<String> kVehicleClassOptions = <String>[
  'car',
  'auto_rickshaw',
  'school_van',
  'bus',
];

// Dev-only: last outcome of the post-trip enqueue path. Set by
// TripEngine._enqueueForFleetUpload so the Beta Testing dev tile can
// display "queued" / "skipped no fleet_id" / "error: ..." without
// needing adb logcat to debug silent failures.
const String kLastEnqueueStatusPref = 'last_enqueue_status';

/// True once the phone's driver self-registration POST has succeeded
/// (or hit the row-already-exists conflict, which is equally final).
/// Checked on app start: fleet joined but flag unset → retry the
/// registration, covering a failed POST at join time. Cleared never —
/// a reinstall wipes prefs, and the retry then no-ops via on-conflict.
const String kDriverSelfRegisteredPref = 'driver_self_registered';

// OEM kill-list acknowledgement (Samsung Never-sleeping apps / Xiaomi
// auto-start / Oppo startup-apps / Vivo background-startup). Flipped
// true the moment the user taps the deep-link button on the OEM
// permission tile. Android exposes no API to verify the user actually
// added the app on the OEM-specific settings page — this pref is the
// best signal we have ("user opened the page; trust they added it").
// The permissions screen treats it as the green check on the OEM tile.
// Only meaningful on OEMs in [BatteryOemFamily.{samsung,xiaomi,oppo,vivo}];
// other devices skip the tile entirely.
const String kOemBatteryAcknowledgedPref = 'oem_battery_acknowledged';
