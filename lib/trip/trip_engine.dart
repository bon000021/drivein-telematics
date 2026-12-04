// TripEngine: owns everything that's only relevant while a trip is being
// recorded — the state machine (start/stop), the 1 Hz scoring tick, the
// trip-mode accelerometer / gyroscope / GPS subscriptions, harsh-event
// counters, sustained-speeding tracking, the crash detector, the route-
// quality buffer, distance accumulation, arrival detection, and the
// per-tick beta telemetry pushes.
//
// Reads from SensorController for the persistent calibrated state
// (baseline, orientation axes, current GPS position) and uses VoiceCoach
// for spoken coaching. Returns a TripStopResult on stop() so the screen
// can write the CSV and navigate to the summary.

import 'dart:async';
import 'dart:math';

import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/wakelock/native_cpu_wake_lock.dart';

import '../core/db.dart';
import '../core/models.dart';
import '../core/notifiers.dart';
import '../core/prefs.dart';
import '../core/scoring.dart';
import '../scoring/scoring_pipeline.dart';
import '../services/speed_limit/speed_limit_provider.dart';
import '../services/permissions/permission_stamp.dart';
import '../services/upload/active_trip_client.dart';
import '../services/upload/background_drain.dart';
import '../services/upload/fleet_identity.dart';
import '../services/upload/trip_payload.dart';
import '../services/upload/upload_worker.dart';
import '../services/weather/weather_provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';
import '../services/battery/battery_reader.dart';
import 'gps_outlier_filter.dart';
import 'orientation.dart';
import 'sensor_controller.dart';
import 'voice_coach.dart';

/// Snapshot returned by [TripEngine.stop] so the caller (the screen) can
/// write the CSV and push the summary screen with all the values that were
/// live at trip end. The engine resets its own state synchronously before
/// returning, so by the time the screen reads this it can safely allow a
/// new trip to start.
class TripStopResult {
  /// The score shown to the user and written to `trips.score`. Equal to
  /// [advancedScore] when the Advanced Scoring beta toggle is ON and the
  /// pipeline succeeded, otherwise [legacyScore].
  final int score;
  /// Legacy flat-score result — always populated, mirrors the pre-pipeline
  /// behaviour and is the fallback if the pipeline fails.
  final int legacyScore;
  /// Pipeline-computed score. Null when the toggle is OFF, when providers
  /// aren't wired, when no samples were captured, or when the pipeline
  /// threw/timed out. When non-null AND the toggle is ON, it's the
  /// [score] displayed to the user.
  final int? advancedScore;
  final int seconds;
  final int braking;
  final int acceleration;
  final int turns;
  final double maxSpeedKmh;
  final int speeding;
  final List<RoutePoint> route;
  final List<SensorRow> sensorLog;
  final double distanceKm;
  final String pattern;
  final String advice;
  final DateTime tripDate;
  final int smoothness;
  final int speedSub;
  final int contextSub;
  final String contextLabel;
  final int speedingSeconds;
  final int crashCount;
  /// Weather condition fetched at trip start (defaults to clear when the
  /// provider isn't wired or the lookup failed). Drives the live event /
  /// crash / speeding deduction multiplier inside TripEngine; surfaced
  /// here so the summary screen can label trips driven in adverse
  /// conditions and the CSV header can record the value.
  final WeatherCondition weather;
  /// Single-paragraph trip feedback string built by [buildTripFeedback]
  /// — picks the dominant issue (speeding-by-time vs harsh-event-by-count)
  /// and renders a localised coaching sentence with a context-label
  /// suffix when applicable. Complements the existing categorical
  /// [pattern] / [advice] pair: pattern is the chip label ("Aggressive"),
  /// advice is the short directive ("Ease off the accelerator"), and
  /// [feedback] is the longer weighted-issue paragraph.
  final String feedback;

  // ── Defense-layer accounting (surfaced to CSV header for replay) ────────
  /// How many raw events the analyzer detected during the trip — before
  /// cluster filtering, phantom filtering, or low-conf rescue. Sum of
  /// per-spike fires from the live 20 Hz path; the live voice coach
  /// reacts to this count.
  final int eventsRaw;
  /// Of [eventsRaw], how many were dropped by the cluster filter
  /// (calibration burst / phone reorient / phone-handling artifact).
  final int eventsClusterFiltered;
  /// Of [eventsRaw], how many were dropped by the phantom-speed-drop
  /// filter (pothole / road-noise spike not corroborated by speed
  /// change). Doesn't double-count cluster-filtered events.
  final int eventsPhantomFiltered;
  /// Low-confidence events the post-trip re-evaluation pass restored
  /// to full deduction (either matching post-event calibration commit
  /// OR a quiet pre-event sample fallback confirmed the projection).
  final int eventsRescued;
  /// Final count of events that contributed to the score
  /// ([eventsRaw] − cluster − phantom).
  final int eventsFinal;

  /// False when the trip was too short / went nowhere to be worth
  /// recording — a tap-Start-tap-Stop with no real driving. When
  /// false the engine skips the local DB insert + the fleet upload,
  /// and the screen skips the CSV write + summary screen, showing a
  /// brief "too short to record" message instead. Guards the driver's
  /// own lifetime stats + streak from being polluted by accidental or
  /// spammed start/stops. Defaults true.
  final bool recorded;

  /// Preflight permission stamp captured at trip START (bgloc level,
  /// whitelist, notifications, installer source, SDK level). Written
  /// into the CSV header so reliability analysis never has to
  /// reconstruct which permissions a drive ran under. Empty when
  /// capture hadn't resolved (near-instant in practice) or failed.
  final String permissionStamp;

  /// Row id of this trip in the LOCAL sqlite trips table. The summary
  /// screen uses it to back-fill route_snapshot_path + from/to labels
  /// once its map render and geocode complete. Null when the trip
  /// wasn't recorded (too short) or the insert failed.
  final int? localTripId;

  /// Beacon vehicle binding (prototype feature, default OFF). iBeacon
  /// Major = fleet, Minor = vehicle, bound at trip start by strongest
  /// RSSI. Null when the feature is off or no DriveIn beacon was in
  /// sight — which is every trip until a pilot activates beacons.
  final int? beaconFleetId;
  final int? beaconVehicleId;

  /// Battery telemetry for the CSV header — quantifies the
  /// media-keepalive power cost. Percent 0..100 at trip start/end
  /// (-1 unknown); `batteryChargingAtEnd` flags a plugged-in trip
  /// whose drain figure is meaningless.
  final int batteryStartPct;
  final int batteryEndPct;
  final bool batteryChargingAtEnd;

  /// Orientation-calibration log for the CSV header. `calibrationCount`
  /// includes the initial commit at trip start, so a value > 1 means
  /// the phone was reoriented mid-trip and the engine recalibrated.
  /// `calibrationTimesSec` are each commit's offset in seconds from
  /// trip start — makes "did it recalibrate when I flipped the phone?"
  /// answerable straight from the file.
  final int calibrationCount;
  final List<int> calibrationTimesSec;

  const TripStopResult({
    required this.score,
    required this.legacyScore,
    required this.advancedScore,
    required this.seconds,
    required this.braking,
    required this.acceleration,
    required this.turns,
    required this.maxSpeedKmh,
    required this.speeding,
    required this.route,
    required this.sensorLog,
    required this.distanceKm,
    required this.pattern,
    required this.advice,
    required this.tripDate,
    required this.smoothness,
    required this.speedSub,
    required this.contextSub,
    required this.contextLabel,
    required this.speedingSeconds,
    required this.crashCount,
    required this.weather,
    required this.feedback,
    required this.eventsRaw,
    required this.eventsClusterFiltered,
    required this.eventsPhantomFiltered,
    required this.eventsRescued,
    required this.eventsFinal,
    this.recorded = true,
    this.permissionStamp = '',
    this.localTripId,
    this.beaconFleetId,
    this.beaconVehicleId,
    this.batteryStartPct = -1,
    this.batteryEndPct = -1,
    this.batteryChargingAtEnd = false,
    this.calibrationCount = 0,
    this.calibrationTimesSec = const [],
  });
}

class TripEngine extends ChangeNotifier {
  TripEngine({
    required this.sensor,
    required this.voice,
    this.speedLimitProvider,
    this.weatherProvider,
  });

  final SensorController sensor;
  final VoiceCoach voice;

  // Per-trip scoring config — picked at trip start based on the
  // driver's vehicle class (car / auto_rickshaw / school_van / bus).
  // The class-specific values for harshEventSensitivity, highway
  // fallback, speed-limit tolerance, etc. flow from here. Default to
  // [carScoringConfig] until [start] has loaded the driver's class.
  ScoringConfig _activeScoringConfig = carScoringConfig;

  // ── Beta: advanced-scoring pipeline dependencies ─────────────────────────
  // Both providers are needed for the pipeline to run. They're nullable so
  // non-UI callers (tests, headless consumers) can construct a TripEngine
  // without pulling in HTTP/DB. When either is null OR the Advanced Scoring
  // pref is OFF, the engine behaves exactly as before: only the legacy
  // flat score is computed.
  final SpeedLimitProvider? speedLimitProvider;
  final WeatherProvider? weatherProvider;

  // Captured at trip start so the pipeline's context-for-hour matches what
  // the live scoring used. Cleared on stop.
  DateTime? _tripStartTime;

  // Sampled once at trip start. If true AND both providers are wired, the
  // engine fills [_accelSamples]/[_gpsSamples] during the trip and runs
  // ScoringPipeline end-of-trip. Sampled eagerly via SharedPreferences in
  // [start] — a few dozen ms of "not yet loaded" at the very start is
  // tolerable because sensor calibration is still running anyway.
  bool _advancedScoringEnabled = false;

  // Rolling buffers for the pipeline. Only populated when the advanced
  // toggle is on and both providers are wired, so the default path (toggle
  // OFF) pays zero extra memory. Forward/side accel readings are stored
  // post-projection so the pipeline's thresholds compare against the same
  // calibrated axes live scoring uses. Cleared on start + stop.
  final List<AccelerometerSample> _accelSamples = [];
  final List<GpsSample> _gpsSamples = [];

  bool get _pipelineEligible =>
      _advancedScoringEnabled &&
      speedLimitProvider != null &&
      weatherProvider != null;

  // ── Trip state ────────────────────────────────────────────────────────────
  bool isTripActive = false;
  int secondsElapsed = 0;
  Timer? _timer;
  /// Dedicated 500 ms timer for the orientation-shift check, separate
  /// from the 1 Hz tick. Samples the gravity EMA at 2 Hz so the
  /// `_gravStableMinSnaps = 2` check converges in ~1 second of agreement
  /// instead of ~2 (the EMA's own 5 s convergence is unchanged). Net
  /// recalibration response time after a phone rotation: ~9 s instead
  /// of ~10. Cheap because [SensorController.checkOrientationShift]
  /// just appends to a small rolling buffer and compares the last two
  /// snapshots.
  Timer? _orientationCheckTimer;
  Timer? _eventLatchTimer;
  // Heartbeat that POSTs the in-progress trip's state to the
  // `active_trips` table every ~30s so the dashboard's live banner
  // knows this driver is currently on the road. Started in [start],
  // cancelled in [stop]. Fire-and-forget; failure is silent.
  Timer? _activeTripHeartbeatTimer;
  // Captured at start so the heartbeat doesn't have to re-read prefs
  // every tick. Cleared on stop.
  DateTime? _activeTripStartedAt;
  String? _activeTripDriverId;
  String? _activeTripFleetId;
  // Battery percent captured at trip start; paired with an end read in
  // stop() to write the drain figure into the CSV header (keepalive
  // power cost). -1 until captured / on failure.
  int _batteryStartPct = -1;
  // Preflight permission stamp (bgloc/whitelist/notif/installer/sdk)
  // captured async at trip start; consumed by stop() into
  // TripStopResult.permissionStamp → CSV header.
  String _permissionStampAtStart = '';
  // Beacon vehicle binding (prototype) captured at start(); flows into
  // TripStopResult + CSV header + upload payload. Null when the beacon
  // feature is off or nothing was in sight.
  int? _beaconFleetId;
  int? _beaconVehicleId;
  int _lastBetaSensorPushMs = 0;

  // ── Live sensor samples (engine owns its own subs while a trip is active)
  double accelX = 0.0, accelY = 0.0, accelZ = 0.0;
  double gyroZ = 0.0;
  double currentSpeedKmh = 0.0;
  double maxSpeedKmh = 0.0;
  StreamSubscription? _accelSub;
  StreamSubscription? _gyroSub;
  StreamSubscription<Position>? _gpsSub;

  // ── Scoring ───────────────────────────────────────────────────────────────
  int score = 100;
  int harshBrakingCount = 0;
  int harshAccelerationCount = 0;
  int sharpTurnCount = 0;
  bool _eventDetected = false;
  int speedingCount = 0;
  int _speedingSecondsContinuous = 0;
  int _speedingSecondsTotal = 0;
  int _rawSpeedDeduction = 0;

  // ── Per-point speed-limit cache ──────────────────────────────────────────
  /// Most recent successful speed-limit lookup (km/h). Null until the
  /// first lookup resolves OR when no provider is wired; in either case
  /// [_tickSpeeding] falls back to [_speedLimitFallbackKmh]. A stored
  /// value persists across positions until the next refresh — the
  /// network call is async, so the live tick can't await it.
  int? _currentSpeedLimitKmh;
  LatLng? _lastSpeedLimitLookupPos;
  int _lastSpeedLimitLookupMs = 0;
  bool _speedLimitFetchInFlight = false;

  /// Refresh the cached limit when the GPS has moved beyond this from
  /// the last lookup, or when the time gate expires — whichever first.
  /// Distance gate catches highway → city transitions; time gate
  /// catches stationary windows where the position doesn't change but
  /// the cached value should still age out occasionally.
  static const double _speedLimitRefreshMeters = 100.0;
  static const int _speedLimitRefreshMs = 30 * 1000;

  /// Tolerance buffer (km/h) added to OSM-derived speed limits before they
  /// drive scoring. Real-world enforcement typically allows 10-15 km/h
  /// over a posted limit before flagging, and OSM tags often reflect
  /// strict legal limits rather than the speeds at which traffic
  /// actually flows. Without this buffer, every commuter driving 50 in
  /// a 40 zone would score speeding ticks even though that's the
  /// established flow of traffic. Only applied to OSM-derived limits;
  /// the heuristic urban/highway fallback (80/120) is already generous
  /// so doesn't get further padding. Sized at 20 so the upper-end
  // Speed-limit tolerance buffer (km/h) was previously the private
  // constant `_speedLimitToleranceKmh = 20`. Now per-class on
  // [ScoringConfig.speedLimitToleranceKmh] — buses get less leeway
  // (15) than cars (20) because the consequences of a bus running
  // 20 over the limit are worse. See lib/core/scoring.dart.

  /// Hard floor (km/h) for the effective speed limit after tolerance.
  /// Even with the buffer, OSM occasionally returns very-low values
  /// (mis-tagged service roads, walking zones, parking aisles tagged
  /// as roads) that would tank scoring if applied. 40 km/h matches a
  /// typical urban side-street limit and is below any real driving
  /// behaviour we care about scoring as speeding.
  static const int _speedLimitMinFloorKmh = 40;

  /// Per-trip counters for OSM-vs-fallback usage. Logged at trip end
  /// so beta analysis can see how often live driving was scored
  /// against real per-point limits vs the engine's heuristic fallback.
  /// Reset in [start] / [stop].
  int _speedLimitOsmTicks = 0;
  int _speedLimitFallbackTicks = 0;

  // Urban / city fallback speed limit (km/h) was previously the
  // private constant `_speedLimitFallbackKmh = 80`. Now per-class on
  // [ScoringConfig.speedLimitFallbackKmh] — same 80 for cars; lower
  // for auto-rickshaws / buses / school vans on city streets.

  // Highway-mode fallback (km/h, once adaptive detection latches on)
  // was previously the private constant `_highwayFallbackKmh = 120`.
  // Now per-class on [ScoringConfig.highwayFallbackKmh] — car 120 vs
  // bus 80 vs auto 70 etc.
  //
  // The adaptive-detection thresholds themselves (detect/exit/window)
  // stay constants because they describe the GPS state-machine, not
  // per-class scoring.
  static const double _highwayDetectSpeedKmh = 70.0;
  static const double _highwayExitSpeedKmh = 50.0;
  static const int _highwayDetectWindowSec = 30;
  int _highwayDetectSeconds = 0;
  bool _isOnHighway = false;

  /// Per-trip running totals of crash + speeding deductions (already ×
  /// ctxMult), kept separately from the live [score] so [stop] can
  /// recompose the final score without losing these absolute penalties.
  /// Harsh-event deductions are NOT mirrored here — those are retained
  /// per-event in [_detectedEvents] so the context-window analysis can
  /// re-scale each one at trip end.
  int _crashDeductionTotal = 0;
  int _speedingDeductionTotal = 0;

  /// Distance floor (km) for events-per-10km normalization. A trip of
  /// 0.5 km with one hard brake would otherwise compute a rate of 40
  /// events-per-10km and zero the score on a fluky denominator. Above
  /// this floor, rate scales naturally with actual distance.
  static const double _minNormalizeDistanceKm = 2.0;

  /// Cap on the rate-normalized event deduction so a chaotic short trip
  /// can't burn the whole 100 points on events alone — leaves headroom
  /// for crash and speeding deductions to remain visible in the score.
  static const int _maxNormalizedEventDeduction = 80;

  /// Rough-road multiplier thresholds — phantom events per km of trip.
  /// A phantom is a harsh-event detection (BRAKE/ACCEL spike above
  /// threshold) whose post-event GPS speed didn't move in the detected
  /// direction; ratio per km is the cleanest available signal for
  /// "the road itself is producing accel spikes." A driver on a smooth
  /// highway might see 0-0.5 phantoms/km (occasional joint, expansion
  /// strip); on broken urban roads 1-3; on heavily potholed routes 3+.
  /// Confirmed (non-phantom) events on a rough road carry road noise
  /// inside their severity too — a moderate brake compounded by a
  /// pothole spike looks like a hard brake — so we discount the
  /// per-event deduction proportionally to keep drivers in rough-road
  /// regions from being unfairly penalised for their environment.
  static const double _roughRoadPhantomsPerKmTier1 = 0.5;
  static const double _roughRoadPhantomsPerKmTier2 = 1.5;
  static const double _roughRoadPhantomsPerKmTier3 = 3.0;
  static const double _roughRoadDistanceFloorKm = 1.0;

  // ── Context multiplier (locked at start) ─────────────────────────────────
  int _tripStartHour = 12;
  double _contextMultiplier = 1.0;
  String _contextLabel = 'Normal';

  // ── Weather multiplier (fetched once at first GPS sample) ────────────────
  /// Per-trip weather risk multiplier, applied alongside the time-of-day
  /// [_contextMultiplier] on every event and speeding deduction. Defaults
  /// to 1.0 (clear) and stays there until the async lookup resolves; if
  /// the lookup fails or no provider is wired, the trip scores as clear.
  /// Captured once from the first GPS sample to match how the pipeline
  /// does it — weather changes slowly relative to trip length, so a
  /// single sample is sufficient and a mid-trip refetch is just noise.
  double _weatherMultiplier = 1.0;
  WeatherCondition _weatherCondition = WeatherCondition.clear;
  bool _weatherFetchInitiated = false;

  /// Per-condition multiplier applied to event / speeding / crash
  /// deductions. **Disabled 2026-05-28: all conditions are 1.0.**
  ///
  /// Why: OpenMeteo's point-in-time precipitation report is unreliable
  /// at city granularity — a 2026-05-28 evening trip was tagged "rain"
  /// when the user encountered none, which had been silently lowering
  /// the score (rain multiplier > 1.0 increases deductions). False
  /// positives like this introduce unfair across-trip variance that we
  /// can't tell apart from genuinely careful-in-the-wet driving. The
  /// `weather` field is still captured on every trip via the
  /// WeatherProvider chain and stamped onto [TripStopResult.weather] for
  /// downstream analytics / future re-scoring — only the scoring
  /// influence is muted.
  ///
  /// Re-enable when a more reliable signal is wired (camera-based road-
  /// surface detection / dashcam rain droplets / per-route observed
  /// braking distribution). Until then, the rough-road multiplier in
  /// [_roughRoadMultiplier] is the only condition-derived deduction
  /// modifier — and that one runs on our own sensors, not a third-party
  /// API, so we can defend it.
  static const Map<WeatherCondition, double> _weatherMultipliers = {
    WeatherCondition.clear: 1.0,
    WeatherCondition.fog: 1.0,
    WeatherCondition.rain: 1.0,
    WeatherCondition.snow: 1.0,
    WeatherCondition.thunderstorm: 1.0,
  };

  // ── Crash + pattern + telemetry ──────────────────────────────────────────
  int crashCount = 0;
  bool crashCooldown = false;

  /// Flips true the first time GPS speed crosses [_movingThresholdKmh]
  /// during the trip. Until then, crash + harsh-event detection are
  /// suppressed. This filters out the classic false positive of putting
  /// the phone in a holder / cup-holder / on the seat right after Start —
  /// big motion spike, but speed is still 0 and the trip has never
  /// accelerated, so it can't possibly be a crash.
  bool _hasStartedMoving = false;
  static const double _movingThresholdKmh = 10.0;

  /// Timestamp (ms since epoch) of the most recent GPS sample where the
  /// vehicle was actually moving (>5 km/h). Used by [_checkCrash] to
  /// gate full-deduction crash detection on a *recent-motion* window
  /// rather than the sticky [_hasStartedMoving] flag, which latches
  /// true the first time the trip moves and never un-latches. Without
  /// this, an end-of-trip phone-handling shock (setting the phone
  /// down, with the car already stopped) registers as a crash and
  /// loses 20 points — exactly the bug observed in the 21:36 trip on
  /// 2026-05-10 (CSV row 86133, full -20 with no '?' suffix because
  /// the gravity EMA had converged on a post-reorientation baseline).
  /// A real rear-end-while-stopped at a red light is still caught by
  /// the window — the car was moving seconds before impact. Set on
  /// every GPS sample where speed > [_crashMinRecentSpeedKmh]; reset
  /// to 0 in [start] / [stop].
  int _lastMovingMs = 0;
  static const double _crashMinRecentSpeedKmh = 5.0;
  static const int _crashRecentMotionWindowMs = 10000;

  /// Minimum CURRENT speed for crash detection to attempt at all. Below
  /// this, the accel-only signal is dominated by potholes / speedbumps /
  /// mount slips / drivers stopping for any benign reason — none of which
  /// we can reliably tell apart from a low-energy collision. Real crashes
  /// at <30 km/h are also low-severity (parking-lot taps, mild fender
  /// benders) where the driver already knows what happened and an
  /// emergency alarm + score deduction does more harm than good. Tuned
  /// to match where speed-collapse becomes unambiguous: at 30+ km/h a
  /// drop to 0 within 1-2 s can't be explained by any normal driving
  /// behavior, so this is also the floor where post-event confirmation
  /// becomes meaningful. Closes the trip-1 false-CRASH at 8 km/h on
  /// 2026-05-14 (pothole misclassified as a collision).
  static const double _crashMinSpeedKmh = 30.0;

  /// Residual-magnitude threshold (m/s²) for a single sample to count
  /// toward a crash. Raised from the legacy 30 because real crashes
  /// produce 4-10 g (40-100 m/s²) of horizontal force from momentum
  /// transfer, while potholes at any speed cap out around 30 m/s² of
  /// total residual (the vertical impulse from suspension travel doesn't
  /// scale with vehicle speed). The trade-off is missing very low-energy
  /// collisions — accepted because at this app's role (driver scoring,
  /// not emergency response) the cost of a false CRASH is worse than the
  /// cost of an unrecorded mild bump the driver is already aware of.
  static const double _crashThresholdAccel = 50.0;

  /// Minimum consecutive accel samples above [_crashThresholdAccel]
  /// before a crash fires. At 20 Hz (50 ms per sample) this requires
  /// the spike to sustain for ≥150 ms — matching real-crash crumple-
  /// zone deceleration profiles. Potholes / curbs / mount slips are
  /// brief 50-100 ms spikes (1-2 samples) that don't reach 3 in a row.
  /// Combined with the speed gate and raised magnitude threshold, this
  /// is the third orthogonal filter — each catches a different class
  /// of false positive, so even on rough roads or in heavy traffic the
  /// remaining false-positive rate is low.
  static const int _crashMinConsecutiveSamples = 3;

  /// Running count of consecutive accel samples above the crash threshold
  /// across the trip-mode 50 ms sensor stream. Increments on every sample
  /// where [SensorController.residualMagnitude] exceeds
  /// [_crashThresholdAccel], resets on the first below-threshold sample
  /// OR any early-return path in [_checkCrash] (calibration, low speed,
  /// cooldown). The crash fires when this hits
  /// [_crashMinConsecutiveSamples]; cleared after firing so the cooldown
  /// handles the rest. Reset on start() / stop().
  int _crashConsecutiveSamples = 0;

  /// Outstanding 2 s timers scheduled by [_scheduleEventConfirmation] to
  /// sample post-event speed for each detected harsh event. Kept so
  /// [stop] / [dispose] can cancel them — without cancellation, a timer
  /// could fire after the engine state has reset and either overwrite
  /// a fresh trip's data or crash on a disposed instance. List is
  /// cleared after cancellation in stop().
  final List<Timer> _pendingEventConfirmTimers = [];

  final List<SensorRow> _sensorLog = [];
  String _currentTickEvent = '';
  String drivingPattern = '';
  String patternAdvice = '';

  // ── Route + distance ──────────────────────────────────────────────────────
  final List<RoutePoint> routePoints = [];
  double totalDistanceKm = 0.0;
  LatLng? _lastTrackedPosition;

  // ── GPS bearing cross-check (turn corroboration) ─────────────────────────
  /// Rolling buffer of recent (timestampMs, bearingDeg) samples from the
  /// trip-mode GPS stream. Used by [_analyzeMotion] to corroborate
  /// gyro-detected turns against actual heading change of the car: a
  /// phone wobble in a loose holder produces gyroZ + sideAccel without
  /// changing GPS bearing, and we suppress those false positives.
  final List<_BearingSample> _bearingBuffer = [];

  /// Window over which we compute bearing rate when checking a turn.
  /// 1.5 s gives the GPS heading enough time to register the actual
  /// course change (it's filtered by the OS), while staying short
  /// enough that the rate reflects the spike, not background drift.
  static const int _bearingWindowMs = 1500;

  /// Buffer kept slightly longer than the window so the oldest sample
  /// at evaluation time is still inside the window, not at its edge.
  static const int _bearingBufferMaxAgeMs = 3000;

  /// GPS heading is unreliable below ~5 km/h (the receiver fits a
  /// course to noise when stationary). Skip pushing samples below this
  /// so the buffer doesn't get polluted with jitter at red lights.
  static const double _bearingMinSpeedKmh = 5.0;

  // ── Context-window scoring (defensive-reaction discount) ─────────────────
  /// Per-trip log of detected harsh events. At trip end, each event's
  /// deduction is scaled by the surrounding driving smoothness — an
  /// isolated reaction in an otherwise-smooth window scores ×0.5 (real
  /// in India: braking for a swerving auto-rickshaw isn't aggressive
  /// driving), while events clustered in an aggressive burst score up
  /// to ×1.25. Live score during the trip is unchanged; the context
  /// recompute lands at trip end alongside distance normalization.
  final List<_DetectedEvent> _detectedEvents = [];

  /// Per-trip log of calibration commits (the initial commit at trip
  /// start plus any mid-trip recalibrations triggered by checkDrift or
  /// checkOrientationShift). Populated via the [CalibrationCommitCallback]
  /// passed through to [SensorController.calibrate]. Consumed by
  /// [_postTripReEvaluateLowConfEvents] in [stop] to decide whether a
  /// low-confidence event happened in an orientation that was later
  /// confirmed by a recalibration — if so, the event's projection was
  /// fixable and we can rescue it from the halved live deduction.
  /// Cleared on start() / stop().
  final List<_CalibrationCommit> _calibrationCommits = [];

  /// Records a calibration commit. Wired as the `onCommit` callback
  /// passed to every `sensor.calibrate()` / `checkDrift()` /
  /// `checkOrientationShift()` call from this engine. No-op if the
  /// trip has already stopped — late commits from in-flight calibrate
  /// futures don't pollute the next trip's log.
  void _recordCalibrationCommit(
    int tMs,
    double bx, double by, double bz,
    double fwdX, double fwdY, double fwdZ,
    double sideX, double sideY, double sideZ,
  ) {
    if (_disposed || !isTripActive) return;
    _calibrationCommits.add(_CalibrationCommit(
      tMs: tMs,
      baselineX: bx, baselineY: by, baselineZ: bz,
      fwdX: fwdX, fwdY: fwdY, fwdZ: fwdZ,
      sideX: sideX, sideY: sideY, sideZ: sideZ,
    ));
  }

  /// Total context window (ms) the analyzer looks at around each event.
  /// Defaults to ±2 min (4 min total). When an event sits near the trip
  /// edges, the available side is extended to consume the full budget —
  /// e.g. an event 30 s into the trip looks at [start, event + 3.5 min].
  static const int _contextWindowBudgetMs = 4 * 60 * 1000;

  // ── Cluster filter (calibration / phone-handling burst detection) ─────────
  /// Minimum number of events within [_clusterRadiusM] AND
  /// [_clusterWindowMs] to be considered a cluster. Real driving cannot
  /// physically produce this density of harsh events at one location;
  /// a tight cluster is the signature of phone handling, a calibration
  /// glitch, or a mount-shift burst (one of which produced the 12-event
  /// BRAKE1? burst at trip 2026-05-18 10:28 min 18.4).
  static const int _clusterMinSize = 3;

  /// Spatial radius (meters) for the cluster filter. 50 m is generous
  /// enough to absorb GPS precision noise but tight enough that real
  /// driving doesn't qualify: a car at 20 km/h covers 55 m in 10 s, so
  /// 3 brakes spread across 10 s of forward motion span >50 m.
  static const double _clusterRadiusM = 50.0;

  /// Time window (ms) for the cluster filter. Long enough to capture
  /// the full duration of a reorientation burst (3-4 s observed in
  /// beta data), short enough that 3 real dispersed-along-a-route
  /// harsh events on a stretch of bad road wouldn't qualify because
  /// they'd cover more than 50 m of distance in this window.
  static const int _clusterWindowMs = 10000;

  /// Speed-change override for high-confidence clusters (km/h). If a
  /// high-conf cluster's first-to-last event speed difference clears
  /// this threshold, the cluster is preserved as real driving — the
  /// car actually decelerated/accelerated, so the events reflect real
  /// behaviour rather than sensor noise. Calibration bursts have ~0
  /// speed change because the car is cruising while the phone is
  /// being moved.
  static const double _clusterRealDrivingSpeedDeltaKmh = 8.0;

  /// Heading-change override for high-confidence clusters (degrees).
  /// If GPS heading rotates by this much across a high-conf cluster,
  /// the cluster reflects a real swerve / evasive maneuver and is
  /// preserved. Low-end of meaningful real turns; phone-rotation
  /// without car turning produces ~0 heading change.
  static const double _clusterRealDrivingHeadingDeltaDeg = 20.0;

  // ── Destination + arrival ────────────────────────────────────────────────
  /// Set by the screen at start time. Engine watches it via [_checkArrival]
  /// so the spoken "arrived" message and 30 s auto-stop fire automatically.
  LatLng? destination;
  bool arrivedAnnounced = false;
  int _slowSecsAtDestination = 0;
  static const double _arrivedRadiusMeters = 50.0;
  static const double _arrivedSpeedKmh = 5.0;
  static const int _autoStopSeconds = 30;

  // ── Camera-nudge hook (screen owns the GoogleMapController) ──────────────
  /// Called from the high-rate GPS callback so the screen can pan the map.
  /// Set this from the screen so the engine doesn't need to know about
  /// GoogleMapController.
  void Function(LatLng latLng)? onTripPositionUpdate;

  /// Optional hook the screen sets to be notified the moment a trip starts
  /// (useful for the post-start camera zoom that needs the map controller).
  VoidCallback? onTripStarted;

  bool _disposed = false;

  // ── Public API ────────────────────────────────────────────────────────────

  /// Begins a trip. Resets all counters, captures the context multiplier,
  /// runs calibration in the background (greeting follows once it commits),
  /// then starts the 1 Hz scoring timer and the trip-mode sensor + GPS
  /// subscriptions.
  /// [beaconFleetId]/[beaconVehicleId] — vehicle binding from the
  /// beacon prototype (iBeacon Major/Minor), snapshotted by the screen
  /// at start-tap when the beacon toggle is ON. Null = no beacon seen
  /// or feature off; the trip behaves exactly as before (beacon is
  /// additive, never blocking).
  void start({LatLng? destination, int? beaconFleetId, int? beaconVehicleId}) {
    if (isTripActive) return;
    Permission.notification.request();

    // Pick the per-class scoring profile based on the driver's
    // vehicle class. Fire-and-forget: a few ms of "still loading" at
    // trip-start is tolerable because sensor calibration is running
    // anyway. Default (car) is in place until this completes.
    _loadActiveScoringConfig();

    // Hold a PARTIAL_WAKE_LOCK for the duration of the trip. The
    // geolocator foreground service has its own wake lock that keeps
    // its GPS stream alive, but sensors_plus accel/gyro callbacks ride
    // on the main isolate and silently pause under Android Doze when
    // the screen turns off — beta CSVs 2026-05-14 / 2026-05-15 showed
    // 10-75 s sensor gaps mid-trip with identical pre/post GPS speeds,
    // the classic Doze signature. Released in [stop] / [dispose].
    //
    // 2026-05-20: switched from wakelock_plus (which kept the SCREEN
    // awake — burning battery and ignoring system screen-off) to a
    // native PARTIAL_WAKE_LOCK that keeps only the CPU awake. The
    // screen now dims and sleeps per the device's normal timeout while
    // sensors keep streaming. Fire-and-forget — failure just degrades
    // to old behaviour, not a hard error.
    NativeCpuWakeLock.acquire();

    final startHour = DateTime.now().hour;
    var ctx = contextForHour(startHour);
    // 2026-05-28: collapse Rush Hour to Normal in the live engine. The
    // clock-time heuristic (8-10 / 17-20) fires on weekends and holidays
    // when traffic is light, and misses off-window jams — same fairness
    // problem we just muted on weather. Until we wire a real congestion
    // signal (Google Maps traffic API or observed-speed-vs-limit
    // baseline), the 1.2× multiplier and the "Rush Hour" label produce
    // more unfairness than insight. Night Drive stays because reduced
    // visibility / reaction time at night is a measured effect, not a
    // proxy. ScoringPipeline (parallel regression harness, default-off)
    // keeps the original branch in [contextForHour] so its fixture math
    // doesn't drift.
    if (ctx.label == 'Rush Hour') {
      ctx = (multiplier: 1.0, label: 'Normal');
    }

    isTripActive = true;
    secondsElapsed = 0;
    totalDistanceKm = 0.0;
    _lastTrackedPosition = sensor.currentPosition;
    routePoints.clear();
    _tripStartHour = startHour;
    _tripStartTime = DateTime.now();
    _contextMultiplier = ctx.multiplier;
    _contextLabel = ctx.label;
    // Preflight permission stamp — capture the permission/config state
    // this trip is actually running under, for the CSV header. Fire and
    // forget: resolves in ~ms, long before stop(); a failure leaves the
    // stamp empty rather than delaying trip start.
    _permissionStampAtStart = '';
    unawaited(capturePermissionStamp().then((s) {
      if (isTripActive) _permissionStampAtStart = s;
    }));
    // Battery at trip start — paired with an end read in stop() to
    // report the keepalive drain. Fire-and-forget.
    _batteryStartPct = -1;
    unawaited(BatteryReader.read().then((b) {
      if (isTripActive) _batteryStartPct = b.level;
    }));
    _beaconFleetId = beaconFleetId;
    _beaconVehicleId = beaconVehicleId;
    _speedingSecondsContinuous = 0;
    _speedingSecondsTotal = 0;
    _rawSpeedDeduction = 0;
    _crashDeductionTotal = 0;
    _speedingDeductionTotal = 0;
    _currentSpeedLimitKmh = null;
    _lastSpeedLimitLookupPos = null;
    _lastSpeedLimitLookupMs = 0;
    _speedLimitFetchInFlight = false;
    _speedLimitOsmTicks = 0;
    _speedLimitFallbackTicks = 0;
    _highwayDetectSeconds = 0;
    _isOnHighway = false;
    _weatherMultiplier = 1.0;
    _weatherCondition = WeatherCondition.clear;
    _weatherFetchInitiated = false;
    _bearingBuffer.clear();
    _detectedEvents.clear();
    _calibrationCommits.clear();
    _accelSamples.clear();
    _gpsSamples.clear();
    // Snapshot the Advanced Scoring pref once per trip. We don't listen for
    // mid-trip toggles — users can flip it before the next trip starts,
    // which matches how pref changes propagate through the rest of the app.
    _advancedScoringEnabled = false;
    SharedPreferences.getInstance().then((p) {
      if (_disposed) return;
      _advancedScoringEnabled = p.getBool(kAdvancedScoringPref) ?? false;
    });
    score = 100;
    harshBrakingCount = 0;
    harshAccelerationCount = 0;
    sharpTurnCount = 0;
    speedingCount = 0;
    crashCount = 0;
    crashCooldown = false;
    _hasStartedMoving = false;
    _lastMovingMs = 0;
    _crashConsecutiveSamples = 0;
    drivingPattern = '';
    patternAdvice = '';
    _eventDetected = false;
    _sensorLog.clear();
    _currentTickEvent = '';
    arrivedAnnounced = false;
    _slowSecsAtDestination = 0;
    this.destination = destination;

    voice.resetForNewTrip();
    betaTripActiveNotifier.value = true;
    betaEventNotifier.value = '';
    betaScoreNotifier.value = 100;
    voice.initTts();
    sensor
        .calibrate(
          shouldCommit: () => isTripActive && !_disposed,
          onCommit: _recordCalibrationCommit,
        )
        .then((_) {
      if (!_disposed && isTripActive) voice.speakTripStartGreeting();
    });

    notifyListeners();
    onTripStarted?.call();

    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      secondsElapsed++;
      _tickSpeeding();
      _analyzePattern();
      sensor.checkDrift(
        accelX, accelY, accelZ,
        isTripActive: isTripActive,
        currentSpeedKmh: currentSpeedKmh,
        shouldCommit: () => isTripActive && !_disposed,
        onCommit: _recordCalibrationCommit,
      );
      voice.tickLearningMode(
        secondsElapsed: secondsElapsed,
        currentSpeed: currentSpeedKmh,
      );
      if (this.destination != null) _checkArrival();
      notifyListeners();
    });

    // Fast-path orientation-shift detector at 2 Hz. With
    // _gravStableMinSnaps = 2, sampling every 500 ms yields a ~1-second
    // stability window (down from ~2 s when this was on the 1 Hz tick)
    // — net post-rotation recalibration response drops from ~10 s to
    // ~9 s. We can't go meaningfully faster without also shortening
    // the EMA's 5 s convergence time, which has its own trade-offs.
    // Catches deliberate phone reorientations that checkDrift misses
    // (checkDrift wants 10 s of >3 m/s² residual at speed >15 km/h —
    // built for gradual sensor drift). Voice cue bypasses the learning-
    // mode gate because it's informational, not coaching.
    _orientationCheckTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) {
        if (_disposed || !isTripActive) return;
        final didRecalibrate = sensor.checkOrientationShift(
          shouldCommit: () => isTripActive && !_disposed,
          onCommit: _recordCalibrationCommit,
        );
        if (didRecalibrate) voice.speakRecalibrating();
      },
    );

    // ── Live trip heartbeat (active_trips dashboard banner) ─────────
    // Resolve fleet identity once, then post every 30 seconds while
    // the trip is active. Failure is silent — heartbeats are
    // ephemeral, the dashboard's 5-min staleness filter ages stuck
    // rows out. Offline = nothing happens, no queue. Skipped entirely
    // when fleet_id isn't set (rideshare-only / pre-onboarding).
    _activeTripStartedAt = DateTime.now();
    unawaited(() async {
      try {
        final identity = await loadFleetIdentity();
        if (!identity.isReadyForUpload) return;
        _activeTripDriverId = identity.driverId;
        _activeTripFleetId = identity.fleetId;
        // Fire one immediately so the dashboard banner shows up within
        // a few seconds of the trip starting, not 30s in.
        unawaited(_postActiveTripHeartbeat());
        _activeTripHeartbeatTimer = Timer.periodic(
          const Duration(seconds: 30),
          (_) {
            if (_disposed || !isTripActive) return;
            unawaited(_postActiveTripHeartbeat());
          },
        );
      } catch (e) {
        debugPrint('TripEngine: active-trip heartbeat init failed: $e');
      }
    }());

    // 20 Hz is enough headroom for the harsh-event detector — single
    // spikes lasting >50 ms (real braking, hard accel, sharp turns) still
    // produce multiple samples. The platform default is ~50–100 Hz which
    // bloated trip CSVs ~5× without improving detection. Bump back if a
    // future detector needs sub-50 ms resolution.
    _accelSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      if (_disposed) return;
      accelX = e.x;
      accelY = e.y;
      accelZ = e.z;
      _currentTickEvent = '';
      // Feed the slow gravity EMA on every sample (cheap; 3 mul-adds).
      // Drives `sensor.isLowConfidence`, which gates harsh-event softening
      // and crash suppression in `_analyzeMotion` / `_checkCrash`.
      sensor.updateGravityFromAccel(e.x, e.y, e.z);
      _analyzeMotion(e.x, e.y, e.z);
      if (isTripActive && !sensor.isCalibrating) {
        final nowTsMs = DateTime.now().millisecondsSinceEpoch;
        // GPS context for this accel sample. sensor.currentPosition is
        // updated by the trip-mode GPS subscription (and mirrored from
        // the engine's own _gpsSub) so it reflects the last known fix.
        // Null until the first fix arrives — accel samples logged in
        // that pre-fix window get null lat/lng. Heading from the GPS
        // course-over-ground, null when stationary or not yet fitted.
        final pos = sensor.currentPosition;
        final double? rowHeading =
            sensor.currentHeading.isFinite ? sensor.currentHeading : null;
        _sensorLog.add(SensorRow(
          nowTsMs,
          e.x, e.y, e.z,
          gyroZ,
          currentSpeedKmh,
          e.x - sensor.baselineX,
          e.y - sensor.baselineY,
          _currentTickEvent,
          lat: pos?.latitude,
          lng: pos?.longitude,
          gpsHeading: rowHeading,
          osmLimitKmh: _currentSpeedLimitKmh,
          effectiveLimitKmh: _effectiveSpeedLimit(),
          isHighway: _isOnHighway,
        ));
        if (_pipelineEligible) {
          // Project through the calibration basis at sample time: the
          // pipeline's thresholds compare against forward/side axes (not
          // raw sensor readings), and the baseline may drift between
          // now and stop(). `z` is unused by the pipeline's event
          // detection today.
          _accelSamples.add(AccelerometerSample(
            timestampMs: nowTsMs,
            x: sensor.projectSide(e.x, e.y, e.z),
            y: sensor.projectForward(e.x, e.y, e.z),
            z: 0.0,
          ));
        }
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - _lastBetaSensorPushMs >= 66) {
          _lastBetaSensorPushMs = nowMs;
          betaSensorNotifier.value = {
            'accelX': e.x,
            'accelY': e.y,
            'accelZ': e.z,
            'gyroZ': gyroZ,
            'speed': currentSpeedKmh,
            'relX': e.x - sensor.baselineX,
            'relY': e.y - sensor.baselineY,
          };
        }
        if (_currentTickEvent.isNotEmpty) {
          betaEventNotifier.value = _currentTickEvent;
          _eventLatchTimer?.cancel();
          _eventLatchTimer = Timer(const Duration(milliseconds: 800), () {
            betaEventNotifier.value = '';
          });
        }
      }
    });

    _gyroSub = gyroscopeEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      if (_disposed) return;
      gyroZ = e.z;
    });

    sensor.requestLocationPermission().then((granted) {
      if (!granted || _disposed || !isTripActive) return;
      _gpsSub = Geolocator.getPositionStream(
        // Platform-specific settings so the OS keeps the location stream
        // alive when the screen turns off mid-trip. On Android this opens
        // a foreground service (sticky notification "Trip in progress");
        // on iOS it asks Core Location to deliver background updates.
        // Without this, getPositionStream pauses when the app backgrounds
        // and the trip silently stops recording.
        locationSettings: _tripLocationSettings(),
      ).listen((pos) {
        if (_disposed) return;
        currentSpeedKmh = pos.speed * 3.6;
        if (currentSpeedKmh > maxSpeedKmh) maxSpeedKmh = currentSpeedKmh;
        // Latch on the first sample where the vehicle is actually moving.
        // Crash + harsh-event detection are gated on this — see field doc.
        // Once true, stays true for the rest of the trip (so a brake at a
        // red light still counts; only the pre-launch window is suppressed).
        if (!_hasStartedMoving && currentSpeedKmh > _movingThresholdKmh) {
          _hasStartedMoving = true;
        }
        // Recent-motion stamp for the crash detector. Updated continuously
        // (not latched) so the window slides with each moving sample —
        // the gate in [_checkCrash] reads `now - _lastMovingMs` to decide
        // whether the car has plausibly been driving recently enough for
        // a crash to be a crash and not phone handling.
        if (currentSpeedKmh > _crashMinRecentSpeedKmh) {
          _lastMovingMs = DateTime.now().millisecondsSinceEpoch;
        }

        final latLng = LatLng(pos.latitude, pos.longitude);

        // Mirror the trip-mode position back to the sensor so the cursor
        // on the map follows the foreground-service stream during a trip.
        // Sensor's own continuous tracker has no foreground service —
        // it pauses when the screen turns off. Without this mirror the
        // cursor would freeze mid-trip even though the foreground stream
        // is still emitting and the polyline is still extending.
        sensor.currentPosition = latLng;
        if (pos.heading.isFinite) sensor.currentHeading = pos.heading;
        sensor.continuousSpeedKmh = currentSpeedKmh;

        // Buffer the bearing for turn corroboration. Skip below the speed
        // gate where GPS heading is unreliable, and skip non-finite
        // headings (some receivers emit NaN until they've fit a course).
        if (pos.heading.isFinite && currentSpeedKmh > _bearingMinSpeedKmh) {
          _pushBearingSample(
              DateTime.now().millisecondsSinceEpoch, pos.heading);
        }

        // Per-point speed-limit refresh. Fires async; the lookup itself
        // can take a while on a cold cache, so [_tickSpeeding] reads
        // whatever is currently cached and falls back when nothing is
        // resolved yet.
        _maybeRefreshSpeedLimit(latLng);

        // Weather lookup. Fires exactly once per trip on the first GPS
        // sample. Mirrors ScoringPipeline's behaviour — weather changes
        // slowly relative to trip length and a single sample at the
        // start is enough signal. Failure → multiplier stays 1.0 (clear).
        if (!_weatherFetchInitiated && weatherProvider != null) {
          _weatherFetchInitiated = true;
          weatherProvider!
              .getAt(pos.latitude, pos.longitude)
              .then((cond) {
            if (_disposed || !isTripActive) return;
            _weatherCondition = cond;
            _weatherMultiplier = _weatherMultipliers[cond] ?? 1.0;
          }).catchError((Object e) {
            debugPrint('TripEngine: weather lookup failed: $e');
          });
        }

        if (_lastTrackedPosition != null) {
          totalDistanceKm += Geolocator.distanceBetween(
                _lastTrackedPosition!.latitude,
                _lastTrackedPosition!.longitude,
                latLng.latitude,
                latLng.longitude,
              ) /
              1000.0;
        }
        _lastTrackedPosition = latLng;
        routePoints.add(RoutePoint(latLng, _qualityNow()));
        if (_pipelineEligible) {
          _gpsSamples.add(GpsSample(
            timestampMs: DateTime.now().millisecondsSinceEpoch,
            lat: pos.latitude,
            lng: pos.longitude,
            speedKmh: currentSpeedKmh,
            gyroZ: gyroZ,
          ));
        }
        onTripPositionUpdate?.call(latLng);
        notifyListeners();
      }, onError: (Object e, StackTrace st) {
        // Surface stream-level failures (e.g. WAKE_LOCK denied, foreground
        // service rejected, location revoked mid-trip). Without this the
        // subscription would fail silently and the trip would record
        // sensor data but no positions, leaving the user staring at a
        // "Waiting for location…" UI forever.
        debugPrint('TripEngine: location stream error: $e\n$st');
      });
    });
  }

  /// Stops the active trip, persists the summary in the background, resets
  /// transient state, and returns a snapshot the caller uses to write the
  /// CSV + push the summary screen.
  ///
  /// Async because the advanced-scoring pipeline (when enabled via the beta
  /// toggle) has to hit the weather + speed-limit providers before the
  /// summary screen can display the pipeline-derived score. Callers that
  /// don't have the toggle on see the same legacy-only behaviour with
  /// negligible latency (the only await is the pref read).
  Future<TripStopResult> stop() async {
    _timer?.cancel();
    _orientationCheckTimer?.cancel();
    _activeTripHeartbeatTimer?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    _gpsSub?.cancel();
    // Delete the active_trips heartbeat row so the dashboard banner
    // drops this driver immediately, not after the 5-min staleness
    // filter expires. Fire-and-forget — if it fails the staleness
    // filter handles it.
    final endDriverId = _activeTripDriverId;
    if (endDriverId != null) {
      unawaited(ActiveTripClient.instance.end(driverId: endDriverId));
    }
    _activeTripDriverId = null;
    _activeTripFleetId = null;
    _activeTripStartedAt = null;
    // Release the PARTIAL_WAKE_LOCK acquired in [start]. Fire-and-forget
    // — a failure here would just mean the OS keeps the CPU awake until
    // the lock's 2-hour safety timeout, harmless.
    NativeCpuWakeLock.release();
    // Cancel any in-flight post-event speed confirmation timers. Events
    // whose timer fires before this line carry a populated
    // [postEventSpeedKmh] and participate in the phantom filter below;
    // events in the last ~2 s of the trip get their timers cancelled
    // here, retain a null post-speed, and are kept as-is by [_isPhantom]
    // (we don't discard real events on missing data).
    for (final t in _pendingEventConfirmTimers) {
      t.cancel();
    }
    _pendingEventConfirmTimers.clear();

    // Recompose the final score in two passes on top of the live total:
    //
    //   1. **Context-window scaling** (defensive-reaction discount). For
    //      each detected event, look at the surrounding ±2 min of trip
    //      and scale that event's deduction by how clustered nearby
    //      events are. Isolated reactions in otherwise-smooth driving
    //      (the classic "swerving auto-rickshaw" case) get ×0.5;
    //      clustered bursts get up to ×1.25. The window borrows from
    //      whichever side has data when an event sits near a trip edge.
    //
    //   2. **Rate normalization** (events-per-10km). The contextualized
    //      total is then scaled by `10 / max(distanceKm, 2.0)` and
    //      capped at 80 so a long good trip isn't punished for the
    //      same number of events as a short bad one.
    //
    // Crash and speeding penalties stay absolute — a crash is a
    // singular incident regardless of trip length, and speeding is
    // already a time-based accumulator.
    //
    // The live `score` field meanwhile stayed as a per-spike running
    // impression (used by voice coaching tone + the beta panel). Live
    // and final can disagree at trip end — most visibly on longer good
    // trips where past events get amortized over distance, and on
    // chaotic-traffic trips where defensive reactions get discounted.
    // Intentional: the contextualized number is what lands on the
    // summary; the live number is just feedback during the trip.
    final tripStartMs = (_tripStartTime ?? DateTime.now()).millisecondsSinceEpoch;
    final tripEndMs = DateTime.now().millisecondsSinceEpoch;
    // Two-stage phantom filter applied to the raw event list:
    //
    //   1. Cluster filter: 3+ events within 50 m and 10 s. Catches
    //      calibration / phone-handling bursts that fire many events
    //      at one spot — real driving cannot produce this density
    //      (even at 20 km/h a car covers 55 m in 10 s). Two-tier:
    //      all-low-conf clusters always filter; high-conf or mixed
    //      clusters filter UNLESS speed dropped ≥8 km/h or heading
    //      rotated ≥20° across the cluster (real evasive maneuver).
    //
    //   2. Per-event phantom check: speed-drop confirmation. An event
    //      where speed didn't move in the detected direction by ≥3
    //      km/h within 2 s is a road-shock / mount-slip artifact, not
    //      driver behaviour.
    //
    // Events from the last ~2 s of the trip keep their raw status
    // because the confirmation timer didn't have time to sample
    // post-event speed — better to count a probably-real event than
    // discard it on missing data.
    final rawEventsSnapshot = List<_DetectedEvent>.from(_detectedEvents);
    final clusterPhantoms =
        _findClusterPhantomIndexes(rawEventsSnapshot);
    // Build a set of already-filtered event indexes (cluster + phantom)
    // so the post-trip low-conf re-evaluation can skip them — those
    // filters take precedence over the rescue path.
    final alreadyExcluded = <int>{};
    final eventsSnapshot = <_DetectedEvent>[];
    final eventIndexMap = <_DetectedEvent, int>{};
    for (int i = 0; i < rawEventsSnapshot.length; i++) {
      if (clusterPhantoms.contains(i)) {
        alreadyExcluded.add(i);
        continue;
      }
      if (_isPhantom(rawEventsSnapshot[i])) {
        alreadyExcluded.add(i);
        continue;
      }
      eventsSnapshot.add(rawEventsSnapshot[i]);
      eventIndexMap[rawEventsSnapshot[i]] = i;
    }
    // Post-trip low-confidence event re-evaluation. Walks low-conf
    // events that survived the cluster + phantom filters and tries to
    // recover any whose live projection was wrong due to mid-rotation
    // calibration. Returns indexes (into rawEventsSnapshot) of events
    // that should have their halved live deduction doubled back to
    // full. See [_postTripReEvaluateLowConfEvents] for the full layered
    // logic (matching post-event commit → quiet-sample fallback → leave
    // halved).
    final rescued = _postTripReEvaluateLowConfEvents(
      rawEventsSnapshot,
      alreadyExcluded,
    );
    int contextualizedEventDed = 0;
    for (final e in eventsSnapshot) {
      final sum = _contextSeveritySum(e, eventsSnapshot, tripStartMs, tripEndMs);
      final mult = _contextWindowMultiplier(sum);
      // Rescued events were halved at detection time for low-conf;
      // re-evaluation against a corrected basis confirmed they were
      // real. Double the live deduction back to its full value before
      // applying the context multiplier.
      final idx = eventIndexMap[e];
      final scaledLive = (idx != null && rescued.contains(idx))
          ? e.liveDeduction * 2
          : e.liveDeduction;
      contextualizedEventDed += (scaledLive * mult).round();
    }
    // Rough-road discount. The number of phantom events per km is the
    // proxy for road roughness — a high rate means many spikes that
    // looked like brakes/accels but didn't slow / speed the vehicle
    // up, which only happens when the road itself is producing accel
    // noise. The surviving confirmed events on such a road carry road
    // noise inside their severity, so the multiplier softens the
    // per-event hit. Smooth-road trips (multiplier == 1.0) are
    // unchanged. Crash + speeding deductions intentionally bypass this
    // — speeding is a time-based accumulator that doesn't depend on
    // road condition, and crashes are absolute incidents.
    final int phantomCount = rawEventsSnapshot.length - eventsSnapshot.length;
    final double roughRoadMult =
        _roughRoadMultiplier(phantomCount, totalDistanceKm);
    contextualizedEventDed = (contextualizedEventDed * roughRoadMult).round();

    // Log how many speeding ticks used real OSM data vs the heuristic
    // fallback. High fallback share on a long trip means the OSM lookups
    // are not landing — either network issues, Overpass rate-limit, or
    // the area genuinely has no mapped roads. Beta-only signal; not
    // surfaced to the UI.
    final int totalSpdTicks =
        _speedLimitOsmTicks + _speedLimitFallbackTicks;
    if (totalSpdTicks > 0) {
      final int osmPct = (100 * _speedLimitOsmTicks ~/ totalSpdTicks);
      debugPrint('TripEngine: speed-limit source — '
          '$_speedLimitOsmTicks OSM ticks / $_speedLimitFallbackTicks fallback '
          'ticks ($osmPct% OSM)');
    }
    // Recompute the public per-axis counters from the post-filter event
    // set so the summary screen shows what actually counted toward the
    // score. The live counters ([harshBrakingCount] etc.) reflect raw
    // detections — including phantoms — so that in-trip voice coaching
    // fires per spike. Summary counts are the considered judgment.
    int confirmedBraking = 0,
        confirmedAccel = 0,
        confirmedTurns = 0,
        confirmedBrakingHC = 0,
        confirmedAccelHC = 0,
        confirmedTurnsHC = 0;
    for (final e in eventsSnapshot) {
      if (e.brakeSeverity > 0) {
        confirmedBraking++;
        if (!e.lowConfidence) confirmedBrakingHC++;
      } else if (e.accelSeverity > 0) {
        confirmedAccel++;
        if (!e.lowConfidence) confirmedAccelHC++;
      }
      if (e.turnSeverity > 0) {
        confirmedTurns++;
        if (!e.lowConfidence) confirmedTurnsHC++;
      }
    }

    final double dist = totalDistanceKm;
    final double effectiveDist =
        dist < _minNormalizeDistanceKm ? _minNormalizeDistanceKm : dist;
    final int normalizedEventDed = effectiveDist > 0
        ? ((contextualizedEventDed * 10) / effectiveDist)
            .round()
            .clamp(0, _maxNormalizedEventDeduction)
        : contextualizedEventDed.clamp(0, _maxNormalizedEventDeduction);
    // Per-trip speeding cap with diminishing-returns curve. Replaces
    // the legacy flat 30-pt cap so that "5 min over limit" and "30 min
    // over limit" produce visibly different effective deductions
    // instead of both clamping to -30. With defaults (tier1=20,
    // tier2=35, hard=55) the curve is full-rate up to 20 raw, half-rate
    // 20-35, quarter-rate above 35, hard ceiling 55. Both 2026-05-21
    // beta trips hit the flat 30 cap; under this curve their speeding
    // deduction drops to ~25-27 (roughly +3-5 pts of score). See
    // [applySpeedingSoftCap] for the full curve documentation.
    // ScoringPipeline harness still uses the flat cap intentionally
    // (its config is independent and not exercised in production).
    final int cappedSpeedingDed =
        applySpeedingSoftCap(_speedingDeductionTotal);
    final int legacyScore = (100 -
            normalizedEventDed -
            _crashDeductionTotal -
            cappedSpeedingDed)
        .clamp(0, 100);
    final finalSeconds = secondsElapsed;
    // Public counters use the post-phantom-filter set so the summary
    // matches the score. The raw live counters ([harshBrakingCount] etc.)
    // are intentionally not surfaced — they over-count by including
    // pothole-induced spikes that the speed-drop check disqualified.
    final finalBraking = confirmedBraking;
    final finalAccel = confirmedAccel;
    final finalTurns = confirmedTurns;
    final finalBrakingHC = confirmedBrakingHC;
    final finalAccelHC = confirmedAccelHC;
    final finalTurnsHC = confirmedTurnsHC;
    final finalMaxSpeed = maxSpeedKmh;
    final finalSpeeding = speedingCount;
    // Reject GPS teleport spikes before the route is drawn / uploaded,
    // then take distance from the CLEANED track so blips no longer
    // yank the polyline or inflate mileage. See gps_outlier_filter.
    final rawRoute = List<RoutePoint>.from(routePoints);
    final finalRoute = filterGpsSpikes(rawRoute);
    final logSnapshot = List<SensorRow>.from(_sensorLog);
    final finalPattern = drivingPattern;
    final finalAdvice = patternAdvice;
    // Distance from the filtered route when we have a real track;
    // fall back to the live cumulative figure for very short/no-fix
    // trips (filter needs >=3 points).
    final finalDistance = finalRoute.length >= 3
        ? routeDistanceKm(finalRoute)
        : totalDistanceKm;
    final finalTripDate = DateTime.now();
    final finalSpeedingSecs = _speedingSecondsTotal;
    final finalRawSpeedDed = _rawSpeedDeduction;
    final finalCtxMult = _contextMultiplier;
    final finalCtxLabel = _contextLabel;
    final finalStartHour = _tripStartHour;
    final finalCrashCount = crashCount;
    final finalWeather = _weatherCondition;
    final accelSnapshot = List<AccelerometerSample>.from(_accelSamples);
    final gpsSnapshot = List<GpsSample>.from(_gpsSamples);
    final pipelineStartTime = _tripStartTime ?? finalTripDate;
    final pipelineEligibleAtStop = _pipelineEligible;

    if (voice.learningMode) {
      voice.speakTripEndComparison(
          legacyScore, finalBraking, finalAccel, finalTurns);
    }

    // ── Sub-scores (legacy) ────────────────────────────────────────────────
    // Smoothness reads the HIGH-CONFIDENCE counts only. Spikes that fired
    // while sensor.isLowConfidence was true are stamped '?' in the CSV,
    // had their live deduction halved at the rising edge, and are
    // excluded here. Without this, a phone reorientation mid-trip
    // produces a 3 s burst of bogus events that the live engine
    // already distrusts but that nevertheless cratered this sub-score
    // — see the 21:36 trip on 2026-05-10 where ~12 ?-flagged events
    // alone took 48 points off smoothness.
    final int smoothness =
        (100 - 4 * (finalBrakingHC + finalAccelHC + finalTurnsHC))
            .clamp(0, 100);
    final int speedSub = (100 - finalRawSpeedDed).clamp(0, 100);
    final int contextSub = finalCtxMult <= 1.0
        ? 100
        : (100 -
                ((finalCtxMult - 1.0) *
                        (4 * (finalBraking + finalAccel + finalTurns) +
                            finalRawSpeedDed))
                    .round())
            .clamp(0, 100);

    isTripActive = false;
    secondsElapsed = 0;
    score = 100;
    harshBrakingCount = harshAccelerationCount = sharpTurnCount = 0;
    _eventDetected = false;
    currentSpeedKmh = maxSpeedKmh = 0.0;
    speedingCount = 0;
    crashCount = 0;
    crashCooldown = false;
    _hasStartedMoving = false;
    _lastMovingMs = 0;
    _crashConsecutiveSamples = 0;
    drivingPattern = patternAdvice = '';
    routePoints.clear();
    _sensorLog.clear();
    _accelSamples.clear();
    _gpsSamples.clear();
    _tripStartTime = null;
    _speedingSecondsContinuous = 0;
    _speedingSecondsTotal = 0;
    _rawSpeedDeduction = 0;
    _crashDeductionTotal = 0;
    _speedingDeductionTotal = 0;
    _currentSpeedLimitKmh = null;
    _lastSpeedLimitLookupPos = null;
    _lastSpeedLimitLookupMs = 0;
    _speedLimitFetchInFlight = false;
    _speedLimitOsmTicks = 0;
    _speedLimitFallbackTicks = 0;
    _highwayDetectSeconds = 0;
    _isOnHighway = false;
    _weatherMultiplier = 1.0;
    _weatherCondition = WeatherCondition.clear;
    _weatherFetchInitiated = false;
    _bearingBuffer.clear();
    _detectedEvents.clear();
    _calibrationCommits.clear();
    _contextMultiplier = 1.0;
    _contextLabel = 'Normal';
    arrivedAnnounced = false;
    _slowSecsAtDestination = 0;
    destination = null;

    betaTripActiveNotifier.value = false;
    betaEventNotifier.value = '';
    betaScoreNotifier.value = 100;
    notifyListeners();

    // ── Advanced scoring (beta) ────────────────────────────────────────────
    // Runs only when the Advanced Scoring toggle was on at trip start AND
    // both providers are wired AND we actually captured samples. Wrapped
    // in a 30 s timeout because a cold speed-limit cache can take a long
    // time on a first trip — we'd rather fall back to legacy than block
    // the summary screen indefinitely. All failure modes collapse to
    // `advancedScore == null`, which makes the display fall back to
    // [legacyScore] below.
    int? advancedScore;
    if (pipelineEligibleAtStop &&
        accelSnapshot.isNotEmpty &&
        gpsSnapshot.isNotEmpty) {
      final pipeline = ScoringPipeline(
        speedLimitProvider: speedLimitProvider!,
        weatherProvider: weatherProvider!,
      );
      final input = TripInput(
        accelerometerSamples: accelSnapshot,
        gpsSamples: gpsSnapshot,
        tripStartTime: pipelineStartTime,
      );
      try {
        final result = await pipeline
            .scoreTrip(input)
            .timeout(const Duration(seconds: 30));
        advancedScore = result.finalScore;
      } catch (e) {
        debugPrint('ScoringPipeline failed at trip end: $e');
        advancedScore = null;
      }
    }

    final int displayScore =
        (_advancedScoringEnabled && advancedScore != null)
            ? advancedScore
            : legacyScore;
    // Reset the per-trip flag now that we've sampled it. If the user
    // toggles mid-trip next time, [start] will re-read the pref.
    _advancedScoringEnabled = false;

    // Persist the trip BEFORE returning. Was previously a fire-and-forget
    // IIFE which raced the CSV write + summary-screen navigation — on a
    // slow disk the user could land on Home with the trip still missing
    // from `trips`, and any error was swallowed. Awaiting here costs a
    // few ms (sqflite is fast) and gives us a deterministic write.
    // `score` in the table reflects what the user saw on the summary —
    // ground truth for the home dashboard's historical charts.
    // Meaningful-trip guard. A real trip moved at least 100 m OR ran
    // at least 60 s. Anything below both is a tap-Start-tap-Stop with
    // no driving — accidental, or a user spamming the button. We do
    // NOT record those: no local DB row, no CSV, no fleet upload. This
    // keeps the driver's own lifetime average + safe-streak honest
    // (a 5-second score-100 "trip" would otherwise inflate both) and
    // matches the upload-side empty-trip skip already in
    // [_enqueueForFleetUpload]. 100 m clears typical parked-GPS jitter
    // (~5× a healthy fix's accuracy); 60 s catches "crawled a few
    // metres in a jam" as still a real trip start.
    final bool meaningful = finalDistance >= 0.1 || finalSeconds >= 60;

    int? localTripId;
    if (meaningful) {
      try {
        final prior = await DatabaseHelper.instance.getTrips(limit: 9);
        final scores = <int>[
          displayScore,
          ...prior.map((r) => r['score'] as int),
        ];
        final consistency = consistencyScoreFromHistory(scores);
        localTripId = await DatabaseHelper.instance.insertTrip({
          'date': finalTripDate.toIso8601String(),
          'score': displayScore,
          'seconds': finalSeconds,
          'distance_km': finalDistance,
          'max_speed': finalMaxSpeed,
          'harsh_braking': finalBraking,
          'harsh_accel': finalAccel,
          'sharp_turns': finalTurns,
          'speeding_count': finalSpeeding,
          'crash_count': finalCrashCount,
          'smoothness_score': smoothness,
          'speed_score': speedSub,
          'context_score': contextSub,
          'consistency_score': consistency,
          'trip_hour': finalStartHour,
          'contextlabelText': finalCtxLabel,
          'speeding_seconds': finalSpeedingSecs,
        });
      } catch (e, st) {
        // Don't block the summary on a DB failure — the user has already
        // earned their score. The CSV (written by the caller) survives
        // independently in beta_sessions, so the trip data isn't lost.
        debugPrint('TripEngine.stop(): insertTrip failed: $e\n$st');
      }
    } else {
      debugPrint('TripEngine.stop(): trip not recorded — too short '
          '(dist=${finalDistance.toStringAsFixed(2)}km sec=$finalSeconds)');
    }

    // Single-paragraph weighted-issue feedback. Picks the dominant issue
    // (speeding by time, harsh events by count, or a "clean trip" line)
    // and adds a Night Drive suffix when relevant. Surfaced
    // through TripStopResult so the summary screen can render a longer
    // explanation alongside the existing pattern chip + short advice.
    final feedback = buildTripFeedback(
      brakingCount: finalBraking,
      accelerationCount: finalAccel,
      turnCount: finalTurns,
      speedingSeconds: finalSpeedingSecs,
      contextLabel: finalCtxLabel,
    );

    // Defense-layer accounting for the CSV header. Cluster filter set is
    // disjoint from the phantom-only set in the loop above (cluster wins
    // when both match), so phantom-only = total-filtered − cluster-filtered.
    final int eventsClusterFilteredCount = clusterPhantoms.length;
    final int eventsPhantomFilteredCount =
        phantomCount - clusterPhantoms.length;

    // End-of-trip battery read, paired with the start read for the
    // keepalive drain figure. Awaited (stop() is async) so the value
    // is in hand for the CSV; best-effort via BatteryReader (never
    // throws).
    final batteryEnd = await BatteryReader.read();

    final result = TripStopResult(
      score: displayScore,
      legacyScore: legacyScore,
      advancedScore: advancedScore,
      seconds: finalSeconds,
      braking: finalBraking,
      acceleration: finalAccel,
      turns: finalTurns,
      maxSpeedKmh: finalMaxSpeed,
      speeding: finalSpeeding,
      route: finalRoute,
      sensorLog: logSnapshot,
      distanceKm: finalDistance,
      pattern: finalPattern,
      advice: finalAdvice,
      tripDate: finalTripDate,
      smoothness: smoothness,
      speedSub: speedSub,
      contextSub: contextSub,
      contextLabel: finalCtxLabel,
      speedingSeconds: finalSpeedingSecs,
      crashCount: finalCrashCount,
      weather: finalWeather,
      feedback: feedback,
      eventsRaw: rawEventsSnapshot.length,
      eventsClusterFiltered: eventsClusterFilteredCount,
      eventsPhantomFiltered: eventsPhantomFilteredCount,
      eventsRescued: rescued.length,
      eventsFinal: eventsSnapshot.length,
      recorded: meaningful,
      permissionStamp: _permissionStampAtStart,
      localTripId: localTripId,
      beaconFleetId: _beaconFleetId,
      beaconVehicleId: _beaconVehicleId,
      batteryStartPct: _batteryStartPct,
      batteryEndPct: batteryEnd.level,
      batteryChargingAtEnd: batteryEnd.charging,
      calibrationCount: _calibrationCommits.length,
      calibrationTimesSec: _calibrationCommits.isEmpty
          ? const []
          : _calibrationCommits
              .map((c) =>
                  ((c.tMs - _calibrationCommits.first.tMs) / 1000).round())
              .toList(),
    );

    // Fleet pipeline (Part 1): enqueue a summary payload for the
    // backend uploader. Fire-and-forget — never block the summary
    // screen on this. The worker drains the queue in the background
    // and survives offline / app-restart windows via SQLite. Skipped
    // entirely for non-meaningful trips (the upload path has its own
    // empty-trip guard too, but gating here avoids the wasted call).
    if (meaningful) {
      unawaited(_enqueueForFleetUpload(result));
    }

    return result;
  }

  Future<void> _loadActiveScoringConfig() async {
    try {
      final identity = await loadFleetIdentity();
      _activeScoringConfig =
          scoringConfigForVehicleClass(identity.vehicleClass);
    } catch (e) {
      // Fall back to the default car profile on any error reading
      // prefs — better than silently dropping into garbage scoring.
      debugPrint('TripEngine: vehicle class load failed: $e');
      _activeScoringConfig = carScoringConfig;
    }
  }

  /// Post one heartbeat to the `active_trips` table. Identity was
  /// resolved at trip start; this just reads the current distance
  /// accumulator + last-known position from sensor controller fields.
  Future<void> _postActiveTripHeartbeat() async {
    final driverId = _activeTripDriverId;
    final fleetId = _activeTripFleetId;
    final startedAt = _activeTripStartedAt;
    if (driverId == null || fleetId == null || startedAt == null) return;
    final pos = sensor.currentPosition;
    await ActiveTripClient.instance.heartbeat(
      driverId: driverId,
      fleetId: fleetId,
      startedAt: startedAt,
      distanceKm: totalDistanceKm,
      lastLat: pos?.latitude,
      lastLng: pos?.longitude,
    );
  }

  Future<void> _enqueueForFleetUpload(TripStopResult result) async {
    String status = 'unknown';
    try {
      // ── Empty-trip guard ─────────────────────────────────────────
      // Skip upload when the trip carries literally nothing useful:
      // no sensor samples AND less than ~100 m of GPS distance. 100 m
      // is roughly 5× a healthy fix's horizontal accuracy (~20 m), so
      // anything under that could plausibly be receiver noise around
      // a stationary phone — not a real trip.
      //
      // We DO upload trips with > 100 m of distance even when sensor
      // samples are empty: 200 m of accumulated GPS distance is real
      // movement; the manager (or driver via the deletion-request
      // flow) decides whether to count it.
      //
      // Duration is a final tiebreaker — a trip that's silent on
      // every signal (no sensors, no distance, very short clock) is
      // almost certainly an accidental Start/Stop and isn't worth a
      // backend row.
      final isObvioslyEmpty =
          result.sensorLog.isEmpty && result.distanceKm < 0.1;
      final isAccidentalStart = result.sensorLog.isEmpty &&
          result.distanceKm < 0.05 &&
          result.seconds < 30;
      if (isObvioslyEmpty || isAccidentalStart) {
        status = 'skipped: empty trip '
            '(dist=${result.distanceKm.toStringAsFixed(2)}km '
            'samples=${result.sensorLog.length} '
            'sec=${result.seconds})';
        debugPrint('TripEngine: $status');
        return;
      }

      final identity = await loadFleetIdentity();
      if (!identity.isReadyForUpload) {
        // No fleet_id assigned yet (rideshare-only user, or pre-onboarding).
        // Don't insert — there's nowhere to send this and we don't want
        // an unbounded queue of orphaned rows. Surface the skip so the
        // dev tile can show it instead of looking like a silent success.
        status = 'skipped: fleet_id not set';
        return;
      }
      final info = await PackageInfo.fromPlatform();
      final tripId = const Uuid().v4();
      final payload = buildTripPayload(
        result: result,
        tripId: tripId,
        driverId: identity.driverId,
        fleetId: identity.fleetId!,
        vehicleClass: identity.vehicleClass,
        appVersion: '${info.version}+${info.buildNumber}',
      );
      await DatabaseHelper.instance.insertPendingUpload(
        tripId: tripId,
        payloadJson: encodeTripPayload(payload),
      );
      status = 'queued (trip_id=${tripId.substring(0, 8)}…)';
      // Kick the worker so a connected device uploads immediately. The
      // worker no-ops if it's already running, offline, or unconfigured.
      unawaited(UploadWorker.instance.runOnce());
      // ALSO schedule a one-off Workmanager drain task — this is the
      // path that fires when the app is force-closed before connectivity
      // returns. The OS holds the task until NetworkType.connected is
      // satisfied, then wakes a fresh background isolate to drain the
      // queue. Fire-and-forget; failure leaves us in the same place as
      // before workmanager was wired (queue drains on next app open).
      unawaited(scheduleBackgroundDrainOneOff());
    } catch (e, st) {
      status = 'error: $e';
      debugPrint('TripEngine: enqueue for fleet upload failed: $e\n$st');
    } finally {
      // Best-effort write so the dev tile can render the outcome. If
      // even THIS fails (somehow), nothing else we can do — the user
      // would still see the SnackBar reading from a stale value.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          kLastEnqueueStatusPref,
          '${DateTime.now().toIso8601String()}: $status',
        );
      } catch (_) {}
    }
  }

  // ── Internal analysis (mirrors the pre-refactor methods) ─────────────────

  void _stampEvent(String label) {
    _currentTickEvent =
        _currentTickEvent.isEmpty ? label : '$_currentTickEvent+$label';
  }

  /// Updates the adaptive highway-mode flag from the latest GPS speed.
  /// Called once per 1 Hz tick from [_tickSpeeding]. State machine:
  ///   - speed ≥ [_highwayDetectSpeedKmh] (70): increment counter; flip
  ///     to highway once it hits [_highwayDetectWindowSec] (30 s).
  ///   - speed < [_highwayExitSpeedKmh] (50): reset counter and flag —
  ///     a clear non-highway signal (red light, traffic jam, off-ramp).
  ///   - dead zone (50-70): leave state unchanged so a brief slowdown
  ///     on the highway doesn't bounce the flag.
  /// GPS road-class cross-check (lookup the actual road type) is a
  /// planned follow-up — would make the false-positive case (a quiet
  /// avenue sustained at 70+ for 30 s) properly rare. Deferred until
  /// SpeedLimitProvider is wired into the live engine, at which point
  /// the fallback heuristic largely stops mattering anyway.
  void _updateHighwayDetection() {
    if (currentSpeedKmh < _highwayExitSpeedKmh) {
      _highwayDetectSeconds = 0;
      _isOnHighway = false;
      return;
    }
    if (currentSpeedKmh >= _highwayDetectSpeedKmh) {
      _highwayDetectSeconds++;
      if (_highwayDetectSeconds >= _highwayDetectWindowSec) {
        _isOnHighway = true;
      }
    }
  }

  /// Computes the effective speed limit (km/h) the engine would apply at
  /// the current tick. Centralised so the per-sample CSV logger and
  /// [_tickSpeeding] use exactly the same value — without this they
  /// could drift if either path's logic is tweaked. Caller side-effects
  /// (the OSM/fallback tick counters) live in [_tickSpeeding] only.
  int _effectiveSpeedLimit() {
    final cfg = _activeScoringConfig;
    final int? osmLimit = _currentSpeedLimitKmh;
    if (osmLimit != null) {
      final int withTolerance = osmLimit + cfg.speedLimitToleranceKmh;
      return withTolerance < _speedLimitMinFloorKmh
          ? _speedLimitMinFloorKmh
          : withTolerance;
    }
    return _isOnHighway ? cfg.highwayFallbackKmh : cfg.speedLimitFallbackKmh;
  }

  void _tickSpeeding() {
    _updateHighwayDetection();
    // Effective speed limit, in order of preference:
    //   1. OSM per-point limit + tolerance buffer, floored. Real-world
    //      enforcement allows 10-15 km/h over posted limits and OSM
    //      tagging often reflects strict legal values rather than how
    //      traffic actually flows. The tolerance buffer makes the
    //      score line up with what drivers expect to get away with;
    //      the floor stops mis-tagged 10-15 km/h "service" roads from
    //      tanking the score.
    //   2. Heuristic urban/highway fallback (80/120) when no OSM data
    //      is cached for the current GPS point yet, when the network
    //      lookup failed, or when no provider is wired. Already set
    //      generously so doesn't get further padding.
    final double limit = _effectiveSpeedLimit().toDouble();
    if (_currentSpeedLimitKmh != null) {
      _speedLimitOsmTicks++;
    } else {
      _speedLimitFallbackTicks++;
    }
    final double over = currentSpeedKmh - limit;
    if (over <= 0) {
      _speedingSecondsContinuous = 0;
      return;
    }
    _speedingSecondsContinuous++;
    _speedingSecondsTotal++;
    if (_speedingSecondsContinuous % 5 != 0) return;

    final int baseDeduction = speedingBaseDeduction(over);
    final int applied =
        (baseDeduction * _contextMultiplier * _weatherMultiplier).round();
    _rawSpeedDeduction += baseDeduction;
    _speedingDeductionTotal += applied;
    speedingCount++;
    score = (score - applied).clamp(0, 100);
    betaScoreNotifier.value = score;
    voice.triggerVoiceFeedback('speeding', speedingCount);
  }

  // Minimum speed (km/h) for brake/accel detection was previously the
  // private constant `_minBrakeAccelSpeedKmh = 10.0`. Now lives on
  // [ScoringConfig.minBrakeAccelSpeedKmh] so the bus profile can lower
  // it to 5 km/h (buses' "slow" carries more kinetic energy than a
  // car's "slow"). See lib/core/scoring.dart for the rationale and
  // class-by-class values.

  /// Severity tier for forward-axis deceleration (braking).
  /// 0 = below all thresholds, 1 = moderate, 2 = hard, 3 = severe.
  /// The legacy single threshold was 15 m/s² ≈ tier 2; tier 1 catches
  /// events that used to fall just below that cliff, tier 3 captures
  /// emergency stops that used to score the same as a firm brake.
  /// Returns 0 below [_minBrakeAccelSpeedKmh] — see field doc.
  ///
  /// Tier thresholds (11/16/22 m/s²) are scaled by
  /// [ScoringConfig.harshEventSensitivity] so smaller / larger
  /// vehicles use class-appropriate sensitivity. A bus (sensitivity
  /// 0.7) reads 7.7/11.2/15.4 as the tier 1/2/3 boundaries instead.
  int _brakeSeverity(double forwardAccel, double speedKmh) {
    final cfg = _activeScoringConfig;
    if (speedKmh < cfg.minBrakeAccelSpeedKmh) return 0;
    final s = cfg.harshEventSensitivity;
    if (forwardAccel >= 22 * s) return 3;
    if (forwardAccel >= 16 * s) return 2;
    if (forwardAccel >= 11 * s) return 1;
    return 0;
  }

  /// Severity tier for forward-axis acceleration. Symmetric to brake
  /// thresholds, just on the negative side of the forward axis (the
  /// projection convention is brake-positive / accel-negative).
  /// Returns 0 below [_minBrakeAccelSpeedKmh] — see field doc.
  /// Scaled by [ScoringConfig.harshEventSensitivity] — see [_brakeSeverity].
  int _accelSeverity(double forwardAccel, double speedKmh) {
    final cfg = _activeScoringConfig;
    if (speedKmh < cfg.minBrakeAccelSpeedKmh) return 0;
    final s = cfg.harshEventSensitivity;
    if (forwardAccel <= -22 * s) return 3;
    if (forwardAccel <= -16 * s) return 2;
    if (forwardAccel <= -11 * s) return 1;
    return 0;
  }

  /// Severity tier for a sharp turn. Requires both yaw rate (gyroZ) and
  /// lateral acceleration to clear the band — a phone tilting on the
  /// dashboard alone shouldn't count. Suppressed entirely below 25 km/h
  /// because intersection turns, U-turns, and parking-lot maneuvers
  /// trip the gyro all the time without representing safety-relevant
  /// driver behaviour. Raised from 15 → 25 km/h on 2026-05-17 after
  /// the 13:41 beta trip logged 5 TURN1 events of which 4 were urban
  /// intersection turns at 17-27 km/h (only the 53 km/h cornering was
  /// a real sharp turn). Lateral g-force from cornering is what
  /// matters for safety, and it scales with speed² / radius — at <25
  /// km/h even tight radii produce modest forces.
  int _turnSeverity(double gyroZAbs, double sideAccelAbs, double speedKmh) {
    if (speedKmh <= 25) return 0;
    if (gyroZAbs > 2.5 && sideAccelAbs > 12) return 3;
    if (gyroZAbs > 1.5 && sideAccelAbs > 8) return 2;
    if (gyroZAbs > 1.0 && sideAccelAbs > 5) return 1;
    return 0;
  }

  /// Per-spike point deductions by severity tier (before the time-of-day
  /// context multiplier). Tier 2 matches the legacy flat 2 points/spike
  /// so historical baseline trips score similarly; tier 1 catches the
  /// previously-missed band with a smaller hit; tier 3 doubles the cost
  /// so emergency events stand out in the score.
  static const Map<int, int> _severityDeduction = {0: 0, 1: 1, 2: 2, 3: 4};

  /// Refreshes [_currentSpeedLimitKmh] from [speedLimitProvider] when the
  /// GPS has moved beyond [_speedLimitRefreshMeters] from the last lookup
  /// or when [_speedLimitRefreshMs] has passed since the last lookup.
  /// No-op when no provider is wired or when a fetch is already in flight
  /// (the in-flight guard prevents request pile-up on slow networks).
  /// Failures (null result, exception) leave the cached value alone — a
  /// stale real-road limit is still better than the fallback during a
  /// transient lookup hiccup.
  void _maybeRefreshSpeedLimit(LatLng pos) {
    if (speedLimitProvider == null) return;
    if (_speedLimitFetchInFlight) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final lastPos = _lastSpeedLimitLookupPos;
    final timeStale = nowMs - _lastSpeedLimitLookupMs >= _speedLimitRefreshMs;
    final distStale = lastPos == null ||
        Geolocator.distanceBetween(
              lastPos.latitude,
              lastPos.longitude,
              pos.latitude,
              pos.longitude,
            ) >=
            _speedLimitRefreshMeters;
    if (!timeStale && !distStale) return;
    _speedLimitFetchInFlight = true;
    _lastSpeedLimitLookupPos = pos;
    _lastSpeedLimitLookupMs = nowMs;
    speedLimitProvider!
        .getSpeedLimitKmh(pos.latitude, pos.longitude)
        .then((limit) {
      _speedLimitFetchInFlight = false;
      if (_disposed || !isTripActive) return;
      if (limit != null) _currentSpeedLimitKmh = limit;
      // limit == null → no mapped road for this point. Leave the cached
      // value alone; if we have a previous lookup it's likely still
      // representative, and if we don't, _tickSpeeding falls back.
    }).catchError((Object e) {
      _speedLimitFetchInFlight = false;
      debugPrint('TripEngine: speed-limit lookup failed: $e');
    });
  }

  /// Severity tier for the GPS-bearing rate of change over [_bearingWindowMs].
  /// Used to corroborate gyro-detected turns: a real turn changes the car's
  /// heading-over-ground; a phone wobble in the holder doesn't. Thresholds
  /// (15 / 25 / 40 deg/s) are calibrated to match the gyro tiers' steady-
  /// state cornering equivalents at typical urban radii.
  int _bearingTurnSeverity(double rateAbsDegPerSec) {
    if (rateAbsDegPerSec >= 40.0) return 3;
    if (rateAbsDegPerSec >= 25.0) return 2;
    if (rateAbsDegPerSec >= 15.0) return 1;
    return 0;
  }

  /// Pushes a GPS heading sample into [_bearingBuffer] and prunes any
  /// samples older than [_bearingBufferMaxAgeMs]. Cheap because the
  /// buffer is small (~6-12 entries depending on GPS rate).
  void _pushBearingSample(int tMs, double bearingDeg) {
    _bearingBuffer.add(_BearingSample(tMs, bearingDeg));
    final cutoff = tMs - _bearingBufferMaxAgeMs;
    while (_bearingBuffer.isNotEmpty && _bearingBuffer.first.tMs < cutoff) {
      _bearingBuffer.removeAt(0);
    }
  }

  /// Severity-weighted sum of OTHER events within a context window
  /// around [target], using a fixed [_contextWindowBudgetMs] budget that
  /// borrows from the side that has data when [target] is near a trip
  /// edge. Per-event weights mirror the deduction tiers (1, 2, 4) so a
  /// single tier-3 emergency in the window "uses" more smoothness budget
  /// than a tier-1 nudge — same intuition as the live deduction map.
  int _contextSeveritySum(
    _DetectedEvent target,
    List<_DetectedEvent> all,
    int tripStartMs,
    int tripEndMs,
  ) {
    const half = _contextWindowBudgetMs ~/ 2;
    final timeBefore = target.tMs - tripStartMs;
    final timeAfter = tripEndMs - target.tMs;
    final desiredBefore = timeBefore < half ? timeBefore : half;
    final desiredAfter = timeAfter < half ? timeAfter : half;
    final shortBefore = half - desiredBefore;
    final shortAfter = half - desiredAfter;
    final lookBefore = (desiredBefore + shortAfter) < timeBefore
        ? (desiredBefore + shortAfter)
        : timeBefore;
    final lookAfter = (desiredAfter + shortBefore) < timeAfter
        ? (desiredAfter + shortBefore)
        : timeAfter;
    final windowStart = target.tMs - lookBefore;
    final windowEnd = target.tMs + lookAfter;

    int sum = 0;
    for (final other in all) {
      if (identical(other, target)) continue;
      if (other.tMs < windowStart || other.tMs > windowEnd) continue;
      sum += _severityDeduction[other.severity] ?? 0;
    }
    return sum;
  }

  /// Multiplier applied to an event's [_DetectedEvent.liveDeduction] at
  /// trip end, based on the severity-weighted sum of nearby events.
  /// Matches the user-agreed scale: isolated reactions get a discount
  /// (defensive driving in chaotic traffic), clustered bursts get a
  /// surcharge (sustained aggression).
  double _contextWindowMultiplier(int severitySum) {
    if (severitySum == 0) return 0.5;
    if (severitySum <= 2) return 0.75;
    if (severitySum <= 5) return 1.0;
    return 1.25;
  }

  /// Minimum speed change (km/h) over the [_eventConfirmationDelay]
  /// window for a brake/accel event to be considered "confirmed" by GPS.
  /// A real hard brake at any speed drops the vehicle by well more than
  /// this within 2 s (the deceleration that triggered the threshold
  /// implies an integrated velocity change much larger than 3 km/h); a
  /// pothole-induced phantom brake leaves the speed essentially
  /// unchanged. Tuned low enough that genuine mild brakes near
  /// stop-and-go traffic still confirm.
  static const double _eventSpeedConfirmDeltaKmh = 3.0;

  /// Delay before sampling post-event speed to validate the detected
  /// accel direction. 2 s is long enough for GPS to register the speed
  /// change from a real brake (GPS speed is OS-smoothed, so sub-second
  /// changes aren't reliably observable) but short enough that the
  /// driver hasn't done anything else in between that would muddy the
  /// reading.
  static const Duration _eventConfirmationDelay = Duration(seconds: 2);

  /// Schedules the post-event speed sample that [_isPhantom] later
  /// reads. Captured into a list so [stop] / [dispose] can cancel
  /// pending timers — if a trip ends mid-window, the event keeps a
  /// null postEventSpeedKmh and is kept as-is (we don't discard real
  /// events on missing data).
  void _scheduleEventConfirmation(_DetectedEvent event) {
    final timer = Timer(_eventConfirmationDelay, () {
      if (_disposed || !isTripActive) return;
      event.postEventSpeedKmh = currentSpeedKmh;
    });
    _pendingEventConfirmTimers.add(timer);
  }

  /// True when the post-event speed change disconfirms the detected
  /// accel direction. Only applies to brake/accel events — turn-only
  /// events skip this check (a turn doesn't have to change speed, and
  /// turns already get a GPS-bearing-rate corroboration at detection
  /// time). Compound events (e.g. brake+turn from the same spike) are
  /// disconfirmed if the primary brake/accel direction fails — the
  /// implicit assumption is that a pothole-induced spike that happens
  /// to coincide with a real turn is rare enough that splitting the
  /// event isn't worth the complexity.
  bool _isPhantom(_DetectedEvent e) {
    final post = e.postEventSpeedKmh;
    if (post == null) return false;
    final delta = post - e.preEventSpeedKmh;
    if (e.brakeSeverity > 0) return delta > -_eventSpeedConfirmDeltaKmh;
    if (e.accelSeverity > 0) return delta < _eventSpeedConfirmDeltaKmh;
    return false; // turn-only — keep
  }

  /// Identifies events that belong to a "cluster" — tight bursts of
  /// 3+ events within [_clusterRadiusM] AND [_clusterWindowMs] that
  /// cannot physically be produced by real driving (real driving at
  /// any reasonable speed covers >50 m in 10 s, so dispersed real
  /// events span larger distances). Returns a set of indexes into
  /// [events] for events that should be treated as phantom.
  ///
  /// Two-tier rule:
  ///   - All-low-confidence cluster → always filter (calibration
  ///     artifact; orientation was wrong so measurements unreliable).
  ///   - High-confidence or mixed cluster → filter UNLESS there is
  ///     real-driving signal: speed changed by ≥8 km/h between first
  ///     and last event OR GPS heading rotated by ≥20° (real swerve
  ///     or hard brake actually moved the vehicle). This preserves
  ///     legitimate harsh-driving bursts (evasive maneuvers, real
  ///     brake-tests) while filtering high-conf calibration noise
  ///     (the leading edge of a reorientation that fires before the
  ///     low-conf flag latches).
  ///
  /// Verified against beta history 2026-05-18: all 4 known clusters
  /// in the data (2 low-conf, 1 mixed, 1 small high-conf) correctly
  /// filtered; the clean 13:41 trip (8 events, all dispersed) has
  /// zero cluster matches.
  Set<int> _findClusterPhantomIndexes(List<_DetectedEvent> events) {
    final phantomIndexes = <int>{};
    // Group events into clusters via single-pass union-find.
    final clusterRoot = List<int>.generate(events.length, (i) => i);
    int find(int i) {
      while (clusterRoot[i] != i) {
        clusterRoot[i] = clusterRoot[clusterRoot[i]];
        i = clusterRoot[i];
      }
      return i;
    }
    void union(int i, int j) {
      final ri = find(i), rj = find(j);
      if (ri != rj) clusterRoot[ri] = rj;
    }
    for (int i = 0; i < events.length; i++) {
      final e = events[i];
      if (e.lat == null || e.lng == null) continue;
      for (int j = i + 1; j < events.length; j++) {
        final other = events[j];
        if (other.lat == null || other.lng == null) continue;
        if ((other.tMs - e.tMs).abs() > _clusterWindowMs) continue;
        final distM = Geolocator.distanceBetween(
            e.lat!, e.lng!, other.lat!, other.lng!);
        if (distM <= _clusterRadiusM) union(i, j);
      }
    }
    // Group indexes by cluster root
    final clusters = <int, List<int>>{};
    for (int i = 0; i < events.length; i++) {
      if (events[i].lat == null) continue;
      clusters.putIfAbsent(find(i), () => []).add(i);
    }
    for (final group in clusters.values) {
      if (group.length < _clusterMinSize) continue;
      final groupEvents = group.map((i) => events[i]).toList()
        ..sort((a, b) => a.tMs.compareTo(b.tMs));
      final allLowConf = groupEvents.every((e) => e.lowConfidence);
      if (allLowConf) {
        phantomIndexes.addAll(group);
        continue;
      }
      // High-conf or mixed: check real-driving signals.
      final dv = (groupEvents.last.preEventSpeedKmh -
              groupEvents.first.preEventSpeedKmh)
          .abs();
      final h0 = groupEvents.first.gpsHeading;
      final h1 = groupEvents.last.gpsHeading;
      double dh = 0.0;
      if (h0 != null && h1 != null) {
        // Wraparound-safe heading delta: ((d + 540) % 360) - 180.
        dh = ((h1 - h0 + 540.0) % 360.0 - 180.0).abs();
      }
      if (dv >= _clusterRealDrivingSpeedDeltaKmh ||
          dh >= _clusterRealDrivingHeadingDeltaDeg) {
        // Real driving — keep the cluster.
        continue;
      }
      phantomIndexes.addAll(group);
    }
    return phantomIndexes;
  }

  /// Per-trip multiplier on confirmed-event deductions, based on how
  /// many phantom events fired per km of trip. High phantom rate is a
  /// proxy for road roughness: the more spikes the speed-drop check
  /// disqualified as not-real-braking, the noisier the road, and the
  /// more likely that even the surviving "confirmed" events carry road
  /// noise on top of the driver's actual input. Drivers in pothole-
  /// heavy regions shouldn't be penalised for their environment, so we
  /// soften the per-event hit proportionally. Returns 1.0 (no discount)
  /// Tolerance (radians, ~10°) for the gravity-fingerprint match in
  /// [_postTripReEvaluateLowConfEvents]. When a low-conf event's
  /// recorded gravity EMA is within this angle of a later commit's
  /// baseline gravity, we treat the post-commit basis as the right
  /// projection for that event. 10° is loose enough to absorb the EMA
  /// being mid-convergence at event time but tight enough that a
  /// completely different orientation (say a 30°+ rotation that never
  /// converged before re-rotating away) doesn't accidentally match.
  static const double _reEvalGravityMatchAngleRad = 0.175;

  /// Half-window (ms) around a low-conf event in which to look for a
  /// "quiet moment" sample to derive orientation from when no
  /// matching post-event calibration commit exists. Cap chosen so we
  /// only consider samples close enough that the phone is plausibly
  /// in the same orientation as at event time.
  static const int _reEvalQuietSearchHalfMs = 1500;

  /// Gyro magnitude threshold (rad/s) below which a sample is
  /// considered "quiet" enough that its raw accel approximates gravity
  /// (modulo small driving noise). 0.5 rad/s is well below normal
  /// driving-turn rates but above the gyroscope's white noise floor.
  static const double _reEvalQuietGyroThreshold = 0.5;

  /// Tolerance (m/s²) around 9.8 for a "quiet" sample's accel magnitude
  /// to count as a clean gravity measurement. Driving micro-noise is
  /// well within this; a sample mid-brake is well outside.
  static const double _reEvalQuietAccelMagTolerance = 1.5;

  /// Post-trip re-evaluation of low-confidence events. Layered logic
  /// per the user-agreed plan (2026-05-20 session):
  ///
  ///   1. **Matching post-event calibration commit.** For each low-conf
  ///      event, walk forward through [_calibrationCommits] looking for
  ///      a commit whose baseline gravity vector is within ~10° of the
  ///      event's recorded gravity-EMA fingerprint. If found, that
  ///      commit's forward/side basis is the right one to project the
  ///      event under — pull the relevant raw accel from [_sensorLog]
  ///      and re-compute severity.
  ///
  ///   2. **Quiet pre-event sample.** No matching commit? Look ±1.5 s
  ///      around the event in [_sensorLog] for a sample where gyro
  ///      magnitude is low AND raw accel magnitude is near 9.8. That
  ///      sample's accel direction is effectively gravity. Derive a
  ///      basis from it via [computeOrientationAxes] and re-project.
  ///
  ///   3. **Fall through.** Neither (1) nor (2) → leave at half
  ///      deduction (current behaviour preserved).
  ///
  /// Returns the set of event indexes (into [events]) that should be
  /// "rescued": their projection was wrong live but the re-evaluation
  /// confirms a real severity tier ≥1. Caller applies a 2× scaling to
  /// these events' liveDeduction in the final composition (undoing the
  /// halving that was applied at detection time for low-conf).
  ///
  /// Speed-drop / cluster filters take precedence: events filtered by
  /// those mechanisms are NOT re-evaluated here.
  Set<int> _postTripReEvaluateLowConfEvents(
    List<_DetectedEvent> events,
    Set<int> alreadyExcluded,
  ) {
    final rescued = <int>{};
    for (int i = 0; i < events.length; i++) {
      if (alreadyExcluded.contains(i)) continue;
      final e = events[i];
      if (!e.lowConfidence) continue;

      // Find samples near the event in the sensor log (used by both
      // strategies). Linear scan is fine — sensor log size is bounded
      // by trip length × ~20 Hz, and we walk only the windowed slice.
      final winStart = e.tMs - _reEvalQuietSearchHalfMs;
      final winEnd = e.tMs + _reEvalQuietSearchHalfMs;

      // Strategy 1: matching post-event calibration commit.
      final commit = _findMatchingPostEventCommit(e);
      if (commit != null) {
        final ratedSev =
            _reProjectAndScoreEventWithCommit(e, commit, winStart, winEnd);
        if (ratedSev > 0) rescued.add(i);
        continue;
      }

      // Strategy 2: quiet pre-event sample.
      final quietBasis = _findQuietSampleBasis(winStart, winEnd, e.tMs);
      if (quietBasis != null) {
        final ratedSev =
            _reProjectAndScoreEventWithBasis(e, quietBasis, winStart, winEnd);
        if (ratedSev > 0) rescued.add(i);
        continue;
      }
      // Strategy 3: fall through — event stays at halved live deduction.
    }
    return rescued;
  }

  /// Finds a calibration commit AFTER the event whose baseline gravity
  /// matches the event's gravity fingerprint within
  /// [_reEvalGravityMatchAngleRad]. Returns the first such commit (in
  /// time order); a later commit might have an even better match but
  /// the closest-in-time match is the orientation the phone was
  /// actually in at event time, post-EMA-convergence.
  _CalibrationCommit? _findMatchingPostEventCommit(_DetectedEvent e) {
    final eX = e.gravXAtEvent, eY = e.gravYAtEvent, eZ = e.gravZAtEvent;
    final eMag = sqrt(eX * eX + eY * eY + eZ * eZ);
    if (eMag < 1.0) return null; // EMA hadn't initialised at event time
    for (final c in _calibrationCommits) {
      if (c.tMs <= e.tMs) continue;
      final cMag = sqrt(
          c.baselineX * c.baselineX +
              c.baselineY * c.baselineY +
              c.baselineZ * c.baselineZ);
      if (cMag < 1.0) continue;
      final dot = (eX * c.baselineX + eY * c.baselineY + eZ * c.baselineZ) /
          (eMag * cMag);
      final clamped = dot < -1.0 ? -1.0 : (dot > 1.0 ? 1.0 : dot);
      final angle = acos(clamped);
      if (angle <= _reEvalGravityMatchAngleRad) return c;
    }
    return null;
  }

  /// Locates a "quiet" sample in [_sensorLog] within the given time
  /// window — one where gyro magnitude is below
  /// [_reEvalQuietGyroThreshold] AND raw accel magnitude is within
  /// [_reEvalQuietAccelMagTolerance] of 9.8. Returns null if no such
  /// sample exists (phone was constantly moving across the window).
  /// On success returns a basis derived from that sample's accel
  /// vector — the "what would the calibration have been if it had
  /// committed here" reconstruction.
  _CalibrationCommit? _findQuietSampleBasis(int winStart, int winEnd, int eTs) {
    // Iterate sensor log restricted to the window. Prefer samples
    // BEFORE the event over after (pre-event is more likely to be
    // representative — the event itself disturbs gravity in the
    // immediate aftermath).
    SensorRow? bestPre;
    SensorRow? bestPost;
    for (final r in _sensorLog) {
      if (r.tsMs < winStart) continue;
      if (r.tsMs > winEnd) break;
      // Gyro magnitude — we only have gyroZ logged today (gyroX/Y
      // aren't stored), so this is a conservative lower bound. A
      // sample where gyroZ alone is small probably has small total
      // gyro too, but a full 3-axis check would be tighter.
      if (r.gz.abs() > _reEvalQuietGyroThreshold) continue;
      final mag = sqrt(r.ax * r.ax + r.ay * r.ay + r.az * r.az);
      if ((mag - 9.8).abs() > _reEvalQuietAccelMagTolerance) continue;
      if (r.tsMs <= eTs) {
        bestPre = r;
      } else {
        bestPost ??= r;
      }
    }
    final chosen = bestPre ?? bestPost;
    if (chosen == null) return null;
    // Treat the quiet sample's accel as the gravity baseline. Derive
    // forward / side axes the same way calibrate() does.
    final axes = computeOrientationAxes(
      baselineX: chosen.ax,
      baselineY: chosen.ay,
      baselineZ: chosen.az,
    );
    return _CalibrationCommit(
      tMs: chosen.tsMs,
      baselineX: chosen.ax,
      baselineY: chosen.ay,
      baselineZ: chosen.az,
      fwdX: axes.fwdX, fwdY: axes.fwdY, fwdZ: axes.fwdZ,
      sideX: axes.sideX, sideY: axes.sideY, sideZ: axes.sideZ,
    );
  }

  /// Re-projects the event sample plus a small window around it under
  /// the given calibration basis, returns the peak severity. Walks
  /// [_sensorLog] within [winStart, winEnd] (~1 s around the event)
  /// because the live detector fires on the rising edge — the actual
  /// peak is usually 50-150 ms later in the same physical spike.
  int _reProjectAndScoreEventWithCommit(
    _DetectedEvent e,
    _CalibrationCommit c,
    int winStart,
    int winEnd,
  ) {
    int peakSev = 0;
    for (final r in _sensorLog) {
      if (r.tsMs < winStart) continue;
      if (r.tsMs > winEnd) break;
      final relX = r.ax - c.baselineX;
      final relY = r.ay - c.baselineY;
      final relZ = r.az - c.baselineZ;
      final fwd = relX * c.fwdX + relY * c.fwdY + relZ * c.fwdZ;
      final side = relX * c.sideX + relY * c.sideY + relZ * c.sideZ;
      final brakeSev = _brakeSeverity(fwd, r.speedKmh);
      final accelSev =
          brakeSev > 0 ? 0 : _accelSeverity(fwd, r.speedKmh);
      final turnSev =
          _turnSeverity(r.gz.abs(), side.abs(), r.speedKmh);
      final sampleSev = brakeSev > accelSev
          ? (brakeSev > turnSev ? brakeSev : turnSev)
          : (accelSev > turnSev ? accelSev : turnSev);
      if (sampleSev > peakSev) peakSev = sampleSev;
    }
    return peakSev;
  }

  /// Alias of [_reProjectAndScoreEventWithCommit] for the quiet-basis
  /// path. Same math; only differs in where the basis came from.
  int _reProjectAndScoreEventWithBasis(
    _DetectedEvent e,
    _CalibrationCommit basis,
    int winStart,
    int winEnd,
  ) =>
      _reProjectAndScoreEventWithCommit(e, basis, winStart, winEnd);

  /// for trips shorter than [_roughRoadDistanceFloorKm] where the rate
  /// is unreliable.
  double _roughRoadMultiplier(int phantomCount, double distanceKm) {
    if (distanceKm < _roughRoadDistanceFloorKm) return 1.0;
    final perKm = phantomCount / distanceKm;
    if (perKm < _roughRoadPhantomsPerKmTier1) return 1.0;
    if (perKm < _roughRoadPhantomsPerKmTier2) return 0.85;
    if (perKm < _roughRoadPhantomsPerKmTier3) return 0.65;
    return 0.5;
  }

  /// Bearing rate (deg/s, absolute) over the most recent [_bearingWindowMs]
  /// of GPS heading data, or null if we don't have enough samples to trust
  /// the rate. Wraparound-safe via the (`(diff + 540) % 360 - 180`) trick,
  /// which maps any pair of bearings into a [-180, 180] signed delta.
  double? _gpsBearingRateDegPerSec(int nowMs) {
    if (_bearingBuffer.length < 2) return null;
    final windowStart = nowMs - _bearingWindowMs;
    _BearingSample? oldest;
    for (final s in _bearingBuffer) {
      if (s.tMs >= windowStart) {
        oldest = s;
        break;
      }
    }
    oldest ??= _bearingBuffer.first;
    final newest = _bearingBuffer.last;
    final dtMs = newest.tMs - oldest.tMs;
    if (dtMs < 500) return null; // need at least 0.5 s of data
    final dt = dtMs / 1000.0;
    final diff =
        ((newest.bearingDeg - oldest.bearingDeg + 540.0) % 360.0) - 180.0;
    return diff.abs() / dt;
  }

  void _analyzeMotion(double x, double y, double z) {
    if (!isTripActive || sensor.isCalibrating) return;
    _checkCrash(x, y, z);
    // Don't fire harsh-event detection until the vehicle has actually
    // started moving. Putting the phone in a holder produces a big jolt
    // that crosses every threshold but isn't a driving event.
    if (!_hasStartedMoving) return;
    final forwardAccel = sensor.projectForward(x, y, z);
    final sideAccel = sensor.projectSide(x, y, z);

    // Classify this sample into severity tiers. A single sample can be
    // both a forward event (brake or accel) AND a sharp turn — different
    // physical axes; real incidents do combine them. Brake & accel are
    // mutually exclusive (same axis, opposite signs).
    final int brakeSev = _brakeSeverity(forwardAccel, currentSpeedKmh);
    final int accelSev =
        brakeSev > 0 ? 0 : _accelSeverity(forwardAccel, currentSpeedKmh);
    final int gyroTurnSev =
        _turnSeverity(gyroZ.abs(), sideAccel.abs(), currentSpeedKmh);

    // GPS bearing cross-check: a real turn changes the car's heading;
    // a phone wobble in a loose holder doesn't. Take the min of the two
    // independent signals — both must agree before we accept the higher
    // tier. When GPS bearing isn't available (cold receiver, sub-5 km/h
    // recently, missing heading), fall back to gyro-only — better to
    // count a possibly-real turn than miss it.
    int turnSev = gyroTurnSev;
    if (gyroTurnSev > 0) {
      final bearingRate =
          _gpsBearingRateDegPerSec(DateTime.now().millisecondsSinceEpoch);
      if (bearingRate != null) {
        final bearingSev = _bearingTurnSeverity(bearingRate);
        turnSev = gyroTurnSev < bearingSev ? gyroTurnSev : bearingSev;
      }
    }

    final bool sampleHasEvent = brakeSev > 0 || accelSev > 0 || turnSev > 0;

    // Rising-edge debounce. `_eventDetected` flips true on the first
    // sample of a spike and stays true until we see a clean
    // below-threshold sample, so a 200 ms spike at 20 Hz (4 samples)
    // counts and deducts ONCE — not 4 times, and not "every other sample"
    // (the prior implementation toggled the flag in its else-branch,
    // which produced erratic per-sample deductions).
    //
    // Caveat: severity is taken from the FIRST sample of the spike, which
    // can under-rate a slow ramp into an emergency stop. Acceptable for
    // v1 — most spikes peak within 1-2 samples at 20 Hz. Revisit with
    // peak-tracking if beta data shows under-counting of severe events.
    if (sampleHasEvent && !_eventDetected) {
      _eventDetected = true;

      // One deduction per spike, sized by the worst-axis severity. A
      // simultaneous hard brake + sharp turn deducts at the higher of
      // the two tiers, not the sum, so the score doesn't double-dip on
      // a single physical incident.
      final int peakSev = brakeSev > accelSev
          ? (brakeSev > turnSev ? brakeSev : turnSev)
          : (accelSev > turnSev ? accelSev : turnSev);
      // Calibration confidence: when the basis has been drifting for
      // several seconds, the projected forward/side accels we just
      // classified are computed against the wrong axes — the event
      // could be drift, not behavior. Halve the deduction and tag the
      // CSV stamp with '?'. Counter still increments (the event is
      // recorded; we just trust it less for scoring), so beta analysis
      // can compute "low-confidence event share" per trip.
      final bool lowConf = sensor.isLowConfidence;
      // Compose multipliers: time-of-day risk × weather risk. Both
      // default to 1.0 (no effect) until set; weather is async and
      // refines after the first GPS sample resolves.
      int deduction = (_severityDeduction[peakSev]! *
              _contextMultiplier *
              _weatherMultiplier)
          .round();
      if (lowConf) deduction = (deduction / 2).round();
      score = (score - deduction).clamp(0, 100);
      betaScoreNotifier.value = score;

      // Retain for end-of-trip context-window analysis. The live score
      // already reflects [deduction]; at stop() we recompute the
      // contextualized total by scaling each event by its surrounding
      // smoothness, then rate-normalize on top.
      //
      // Per-axis severities + pre-event speed are stored so the trip-end
      // phantom filter ([_isPhantom]) can disambiguate a pothole-induced
      // phantom brake (no actual speed drop in the next 2 s) from a real
      // hard brake (clear speed drop). Post-event speed is sampled by
      // the timer below; events fired in the last ~2 s of a trip will
      // have postEventSpeedKmh==null and are kept as-is. GPS coordinates
      // and heading are captured for the trip-end cluster filter — see
      // `_findClusterPhantoms` in stop().
      final pos = sensor.currentPosition;
      final double? evtHeading =
          sensor.currentHeading.isFinite ? sensor.currentHeading : null;
      final event = _DetectedEvent(
        DateTime.now().millisecondsSinceEpoch,
        peakSev,
        deduction,
        lowConf,
        brakeSev,
        accelSev,
        turnSev,
        currentSpeedKmh,
        pos?.latitude,
        pos?.longitude,
        evtHeading,
        sensor.gravityEmaX,
        sensor.gravityEmaY,
        sensor.gravityEmaZ,
      );
      _detectedEvents.add(event);
      _scheduleEventConfirmation(event);

      // Counters + voice still fire on rising edge so the trip summary
      // reads "1 harsh brake" per physical incident regardless of
      // sampling rate. Brake/accel mutually exclusive on the forward
      // axis; turn is independent and can co-occur. Severity tier is
      // appended to the CSV stamp (BRAKE1/BRAKE2/BRAKE3) so beta data
      // analysis can see the distribution; '?' suffix marks events that
      // fired during a low-confidence calibration window.
      final String suffix = lowConf ? '?' : '';
      // Voice coaching is suppressed during low-confidence windows. A
      // low-confidence event almost always traces back to the driver
      // physically handling the phone (reorientation, mount adjust) —
      // they are aware their phone is being moved and don't need to
      // hear "hard brake!" cues for it. Counts and CSV stamps still
      // fire so the trip-end phantom filter can evaluate them. Closes
      // the 12-voice-cue burst observed on the 2026-05-18 10:28 trip
      // when the driver moved the phone from flat to vertical mid-drive.
      if (brakeSev > 0) {
        harshBrakingCount++;
        _stampEvent('BRAKE$brakeSev$suffix');
        if (!lowConf) voice.triggerVoiceFeedback('braking', harshBrakingCount);
      } else if (accelSev > 0) {
        harshAccelerationCount++;
        _stampEvent('ACCEL$accelSev$suffix');
        if (!lowConf) {
          voice.triggerVoiceFeedback('acceleration', harshAccelerationCount);
        }
      }
      if (turnSev > 0) {
        sharpTurnCount++;
        // Don't overwrite an already-stamped BRAKE/ACCEL — keep the
        // dominant axis's label in the CSV row, but still count the turn.
        if (brakeSev == 0 && accelSev == 0) {
          _stampEvent('TURN$turnSev$suffix');
        }
        if (!lowConf) voice.triggerVoiceFeedback('turn', sharpTurnCount);
      }
    } else if (!sampleHasEvent) {
      // Below all thresholds — spike (if any) has ended; arm the
      // next-rising-edge detector.
      _eventDetected = false;
    }
    // else: still inside the same spike — swallow this sample.
  }

  void _checkCrash(double x, double y, double z) {
    if (!isTripActive || sensor.isCalibrating || crashCooldown) {
      _crashConsecutiveSamples = 0;
      return;
    }
    // Real crashes only happen after the vehicle has started moving.
    // Setting the phone down with a jolt before driving off shouldn't
    // trigger a crash + voice alarm — that confused testers into ending
    // their trips early. See `_hasStartedMoving` field doc.
    if (!_hasStartedMoving) {
      _crashConsecutiveSamples = 0;
      return;
    }
    // Speed gate. Below 30 km/h the accel signal is dominated by
    // potholes / curbs / mount slips / benign stops we can't reliably
    // distinguish from real low-energy collisions; and real crashes
    // at this speed are mild enough that the false-positive cost
    // outweighs the detection value. See `_crashMinSpeedKmh` field doc.
    if (currentSpeedKmh < _crashMinSpeedKmh) {
      _crashConsecutiveSamples = 0;
      return;
    }
    // Stricter recent-motion gate. _hasStartedMoving sticks true once
    // the trip has ever moved, so without this an end-of-trip phone-
    // handling shock (speed = 0, but flag still true) registers as a
    // full-deduction crash. Require the car to have been moving within
    // the last [_crashRecentMotionWindowMs]. Rear-end-while-stopped at
    // a red light still passes (recently moving); end-of-trip phone
    // handling rejects (no motion for several minutes by the time the
    // user is putting the phone away).
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_lastMovingMs == 0 ||
        nowMs - _lastMovingMs > _crashRecentMotionWindowMs) {
      _crashConsecutiveSamples = 0;
      return;
    }
    final mag = sensor.residualMagnitude(x, y, z);
    if (mag <= _crashThresholdAccel) {
      _crashConsecutiveSamples = 0;
      return;
    }
    // Sample-width state machine. A real crash sustains ≥150 ms of
    // above-threshold force as crumple zones absorb energy; a pothole
    // / curb / mount slip is a sharp 50-100 ms spike that won't reach
    // 3 consecutive samples at 20 Hz. Wait for confirmation before
    // firing the alarm + deduction.
    _crashConsecutiveSamples++;
    if (_crashConsecutiveSamples < _crashMinConsecutiveSamples) return;
    _crashConsecutiveSamples = 0;
    // Suppress entirely under low-confidence calibration: a high
    // residual can be drift accumulated on top of normal motion, not
    // a real crash. The deduction (-20 × ctxMult) and the spoken
    // alarm are both too loud to half-fire on a possibly-spurious
    // signal — better to miss a borderline crash than to false-
    // trigger one. Stamped as 'CRASH?' so the event still surfaces
    // in the CSV for analysis.
    if (sensor.isLowConfidence) {
      _stampEvent('CRASH?');
      debugPrint(
          'TripEngine: CRASH suppressed (calibration low-confidence)');
      return;
    }
    _stampEvent('CRASH');
    final int deduction =
        (20 * _contextMultiplier * _weatherMultiplier).round();
    _crashDeductionTotal += deduction;
    crashCount++;
    crashCooldown = true;
    score = (score - deduction).clamp(0, 100);
    betaScoreNotifier.value = score;
    voice.crashAlert();
    Future.delayed(const Duration(seconds: 12), () {
      if (_disposed) return;
      crashCooldown = false;
      notifyListeners();
    });
  }

  void _analyzePattern() {
    if (!isTripActive) return;
    final total =
        harshBrakingCount + harshAccelerationCount + sharpTurnCount + speedingCount;
    if (total == 0) {
      drivingPattern = 'Smooth';
      patternAdvice = 'Excellent control. Keep it up.';
    } else if (speedingCount > 3 && sharpTurnCount > 3) {
      drivingPattern = 'Reckless';
      patternAdvice = 'Slow down. You are a risk to others.';
    } else if (harshAccelerationCount > harshBrakingCount &&
        harshAccelerationCount > 3) {
      drivingPattern = 'Aggressive';
      patternAdvice = 'Ease off the accelerator. Smooth inputs.';
    } else if (harshBrakingCount > harshAccelerationCount &&
        harshBrakingCount > 3) {
      drivingPattern = 'Nervous';
      patternAdvice = 'Anticipate stops earlier. Brake gradually.';
    } else if (score < 70 && secondsElapsed < 120) {
      drivingPattern = 'Distracted';
      patternAdvice = 'Stay focused on the road.';
    } else if (total > 0 && total <= 3) {
      drivingPattern = 'Cautious';
      patternAdvice = 'Good awareness. Minor adjustments needed.';
    }
  }

  RouteQuality _qualityNow() {
    if (!isTripActive || sensor.isCalibrating) return RouteQuality.good;
    final relY = accelY - sensor.baselineY;
    if (currentSpeedKmh > 120 || relY > 12 || relY < -10) {
      return RouteQuality.bad;
    }
    if (relY.abs() > 7 || gyroZ.abs() > 1.5) return RouteQuality.caution;
    return RouteQuality.good;
  }

  void _checkArrival() {
    final dest = destination;
    final pos = sensor.currentPosition;
    if (dest == null || pos == null) return;
    final dist = Geolocator.distanceBetween(
      pos.latitude, pos.longitude, dest.latitude, dest.longitude,
    );
    if (dist > _arrivedRadiusMeters) {
      _slowSecsAtDestination = 0;
      return;
    }
    if (!arrivedAnnounced) {
      arrivedAnnounced = true;
      voice.announceArrival();
    }
    if (currentSpeedKmh < _arrivedSpeedKmh) {
      _slowSecsAtDestination++;
      if (_slowSecsAtDestination >= _autoStopSeconds && isTripActive) {
        // Self-stop. The screen has registered as a listener, so it will pick
        // up isTripActive=false and route the user to the summary via the
        // same path taken when they hit Stop manually — we just need to fire
        // a callback for the navigation.
        onAutoStop?.call();
      }
    } else {
      _slowSecsAtDestination = 0;
    }
  }

  /// Hook the screen sets so it can navigate to the summary when arrival
  /// auto-stops the trip (the engine doesn't have a BuildContext).
  VoidCallback? onAutoStop;

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _orientationCheckTimer?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    _gpsSub?.cancel();
    _eventLatchTimer?.cancel();
    for (final t in _pendingEventConfirmTimers) {
      t.cancel();
    }
    _pendingEventConfirmTimers.clear();
    // Safety release in case stop() wasn't called (e.g. engine torn
    // down mid-trip on app exit). The native side also drops the lock
    // on MainActivity.onDestroy as a second safety net.
    NativeCpuWakeLock.release();
    betaTripActiveNotifier.value = false;
    betaEventNotifier.value = '';
    super.dispose();
  }
}

/// One GPS heading sample captured by the trip-mode position stream.
/// Buffered in [TripEngine._bearingBuffer] for turn corroboration.
class _BearingSample {
  final int tMs;
  final double bearingDeg; // 0..360
  const _BearingSample(this.tMs, this.bearingDeg);
}

/// One detected harsh event, retained on TripEngine until trip end so the
/// context-window analysis in [stop] can scale each event's deduction by
/// the surrounding driving smoothness. [liveDeduction] is the points
/// already taken off the live score (severity × ctxMult, halved if
/// low-confidence) — the context multiplier composes on top of that.
///
/// Per-axis severities ([brakeSeverity], [accelSeverity], [turnSeverity])
/// are retained alongside [severity] (the peak across axes) so that at
/// trip end the public counters can be recomputed from the post-filter
/// set without losing the brake-vs-accel-vs-turn breakdown a single
/// compound event carries.
class _DetectedEvent {
  final int tMs;
  final int severity; // peak severity tier across axes: 1, 2, or 3
  final int liveDeduction;
  final bool lowConfidence;
  final int brakeSeverity;
  final int accelSeverity;
  final int turnSeverity;
  /// GPS speed (km/h) at the instant the event was detected. Used by
  /// the trip-end phantom filter together with [postEventSpeedKmh] to
  /// check whether the detected accel direction was actually borne out
  /// by a real change in vehicle speed. A real hard brake drops the
  /// speed within 2 s; a pothole-induced phantom brake leaves it
  /// unchanged. See `_isPhantom` for the disambiguation rule.
  final double preEventSpeedKmh;
  /// GPS speed (km/h) sampled ~2 s after detection by the confirmation
  /// timer scheduled in [_analyzeMotion]. Null when the trip ended
  /// before the timer fired (events in the last ~2 s of a trip) — in
  /// that case `_isPhantom` returns false (we trust the live detection
  /// rather than discard it on missing post-data).
  double? postEventSpeedKmh;
  /// GPS coordinates at event time. Both null when no fix is available
  /// (cold-start pre-fix window). Used by the trip-end cluster filter
  /// to identify dense bursts of events at the same physical location
  /// — the signature of a phone-handling / calibration artifact rather
  /// than real driving (which inherently covers distance).
  final double? lat;
  final double? lng;
  /// GPS course-over-ground at event time (degrees, 0..360). Null when
  /// the receiver hasn't fitted a course yet. Used alongside speed
  /// change in the high-confidence cluster override: a high-conf
  /// cluster that shows real heading change (≥20°) is preserved as
  /// real bad driving (evasive swerve), not filtered.
  final double? gpsHeading;
  /// Snapshot of the gravity EMA at event time. Together with the raw
  /// accel of nearby _sensorLog samples this is the "fingerprint" used
  /// by [_postTripReEvaluateLowConfEvents] to figure out which post-
  /// event calibration commit (if any) had the same orientation. A
  /// match within ~10° means the commit's forward/side basis is what
  /// SHOULD have projected this event live — and the event can be
  /// re-scored using corrected projection. No match → the event was
  /// in a transitional orientation that never settled enough to
  /// commit; leave it at the live (halved) deduction.
  final double gravXAtEvent;
  final double gravYAtEvent;
  final double gravZAtEvent;
  _DetectedEvent(
    this.tMs,
    this.severity,
    this.liveDeduction,
    this.lowConfidence,
    this.brakeSeverity,
    this.accelSeverity,
    this.turnSeverity,
    this.preEventSpeedKmh,
    this.lat,
    this.lng,
    this.gpsHeading,
    this.gravXAtEvent,
    this.gravYAtEvent,
    this.gravZAtEvent,
  );
}

/// One calibration commit (initial or recalibration) during a trip.
/// Captured via the [CalibrationCommitCallback] threaded through
/// [SensorController.calibrate]. The full forward/side basis is stored
/// so [_postTripReEvaluateLowConfEvents] can re-project a low-conf
/// event's raw sensor reading against the right axes — the basis at
/// event time was wrong (that's why the event was low-conf); the basis
/// committed AFTER may be the right one if its gravity vector matches
/// the event's gravity fingerprint.
class _CalibrationCommit {
  final int tMs;
  final double baselineX;
  final double baselineY;
  final double baselineZ;
  final double fwdX;
  final double fwdY;
  final double fwdZ;
  final double sideX;
  final double sideY;
  final double sideZ;
  const _CalibrationCommit({
    required this.tMs,
    required this.baselineX,
    required this.baselineY,
    required this.baselineZ,
    required this.fwdX,
    required this.fwdY,
    required this.fwdZ,
    required this.sideX,
    required this.sideY,
    required this.sideZ,
  });
}

/// Builds platform-specific [LocationSettings] for the trip-mode GPS stream
/// so recording survives screen-off / app-backgrounded states.
///
/// **Android:** opens a foreground service via geolocator's
/// [ForegroundNotificationConfig]. The user sees a sticky notification
/// while a trip is active; the OS keeps the position stream alive even
/// with the screen locked. Required by Android 14+ — without it, the
/// stream pauses on app background and trip recording silently stops.
/// Permissions (`ACCESS_BACKGROUND_LOCATION`, `FOREGROUND_SERVICE`,
/// `FOREGROUND_SERVICE_LOCATION`) are already declared in
/// AndroidManifest.xml.
///
/// **iOS:** flips [AppleSettings.allowBackgroundLocationUpdates] on. Also
/// requires `UIBackgroundModes: [location]` in Info.plist and the
/// `NSLocationAlwaysAndWhenInUseUsageDescription` string for the
/// permission prompt.
LocationSettings _tripLocationSettings() {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 0,
      foregroundNotificationConfig: const ForegroundNotificationConfig(
        notificationTitle: 'Trip in progress',
        notificationText: 'DriveIn is recording your trip.',
        // Keeps the CPU from sleeping mid-update. Important for accurate
        // event detection — a sleeping CPU misses sensor samples.
        enableWakeLock: true,
      ),
    );
  }
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return AppleSettings(
      accuracy: LocationAccuracy.high,
      activityType: ActivityType.automotiveNavigation,
      distanceFilter: 0,
      pauseLocationUpdatesAutomatically: false,
      allowBackgroundLocationUpdates: true,
      showBackgroundLocationIndicator: true,
    );
  }
  return const LocationSettings(
    accuracy: LocationAccuracy.high,
    distanceFilter: 0,
  );
}
