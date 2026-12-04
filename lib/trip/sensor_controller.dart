// SensorController: owns the long-lived sensor surface — continuous GPS
// position/heading, calibration baseline + orientation axes, drift detection,
// and the location-permission state machine. Survives the entire screen
// lifetime (idle + trip), so its data is the source of truth for arrival
// detection, the nav arrow, the auto-detect prompt, and the crash/motion
// analysis the TripEngine performs during a trip.
//
// What this class does NOT own:
//   - The trip-mode accelerometer / gyroscope / high-rate GPS subscriptions
//     (TripEngine opens those in `start()` and cancels them in `stop()` so
//     they only run when scoring is active).
//   - The 1 Hz scoring tick, harsh-event counters, score, voice coaching —
//     all on TripEngine.
//
// Listeners (e.g. the screen and the engine) react via ChangeNotifier when
// position, heading, calibration, or permission state change.

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'orientation.dart';

/// Fired after [SensorController.calibrate] commits a new baseline.
/// Carries the timestamp + new baseline + derived forward/side axes so
/// the trip engine can log this commit for post-trip re-evaluation of
/// low-confidence events. Fired ONCE per successful commit; not fired
/// when the commit is skipped (shouldCommit returned false or sample
/// list was empty).
typedef CalibrationCommitCallback = void Function(
  int tMs,
  double baselineX,
  double baselineY,
  double baselineZ,
  double fwdX,
  double fwdY,
  double fwdZ,
  double sideX,
  double sideY,
  double sideZ,
);

class SensorController extends ChangeNotifier {
  // ── Position / continuous tracking ────────────────────────────────────────
  LatLng? currentPosition;

  /// GPS-derived course-over-ground (degrees, 0..360). Reliable while moving;
  /// stale or NaN when stationary. Used for the trip-start camera bearing
  /// where direction-of-travel is the right semantic.
  double currentHeading = 0.0;

  /// Magnetometer-fused device azimuth (degrees, 0..360). Updates whenever
  /// the phone is rotated, even when stationary. Used for the live cursor
  /// rotation so the puck wedge faces wherever the phone is pointing.
  /// Null when the device has no magnetometer or the platform plugin
  /// hasn't returned a fix yet.
  double? compassHeading;

  /// Speed from the continuous-tracking GPS sub, used for the auto-detect
  /// prompt. The trip-mode high-rate sub on TripEngine maintains its own
  /// `currentSpeedKmh` for scoring.
  double continuousSpeedKmh = 0.0;
  bool locationGranted = false;
  StreamSubscription<Position>? _positionSub;
  StreamSubscription<CompassEvent>? _compassSub;

  // ── Calibration ───────────────────────────────────────────────────────────
  double baselineX = 0.0, baselineY = 0.0, baselineZ = 0.0;
  bool isCalibrating = false;
  int driftSeconds = 0;

  /// EMA-tracked gravity vector in the phone's frame. Used to detect
  /// whether the phone has physically rotated in its mount since the
  /// last calibration — when "down" relative to the phone shifts, the
  /// projection axes the harsh-event detector relies on are no longer
  /// aligned with the car. A slow EMA averages out transient linear
  /// accelerations from real driving (braking, cornering) and converges
  /// toward gravity, so the angle between this and the calibrated
  /// baseline is a clean signal for "the mount has moved" rather than
  /// "the driver is being aggressive." That distinction matters for
  /// scoring integrity: a residuals-based detector would let a driver
  /// brake hard for 3 seconds and earn softened deductions on every
  /// subsequent event; an orientation-based detector requires the
  /// driver to physically rotate the phone (visible, distracting, and
  /// re-baselined within ~10 s by [checkDrift]).
  double _gravX = 0.0, _gravY = 0.0, _gravZ = 0.0;
  bool _gravInit = false;

  /// EMA smoothing factor. At 20 Hz sample rate this gives a ~5 s time
  /// constant — long enough that brief lateral g during cornering or
  /// 1-second braking spikes can't drag the EMA past the confidence
  /// threshold, short enough to converge on a new orientation within
  /// ~15 s of an actual mount shift.
  static const double _gravAlpha = 0.01;

  /// Angle threshold (radians, ≈15°) above which projection-based event
  /// detection is considered low-confidence. Picked so real driving
  /// can't push the slow EMA past it, while a noticeable physical
  /// rotation of the holder is caught reliably.
  static const double _gravLowConfThresholdRad = 0.262;

  /// Feed an accel sample into the gravity EMA. Called from the trip-mode
  /// accel listener on every sample. Cheap (3 multiply-adds + 3 stores).
  void updateGravityFromAccel(double x, double y, double z) {
    if (!_gravInit) {
      _gravX = x;
      _gravY = y;
      _gravZ = z;
      _gravInit = true;
      return;
    }
    _gravX += _gravAlpha * (x - _gravX);
    _gravY += _gravAlpha * (y - _gravY);
    _gravZ += _gravAlpha * (z - _gravZ);
  }

  /// Angle (radians) between the calibrated baseline gravity vector and
  /// the EMA-tracked current gravity. Tracks how much the phone has
  /// physically rotated since the last calibration. Returns 0 before
  /// the EMA has initialized (first accel sample of the trip).
  double get gravityVectorAngleRad {
    if (!_gravInit) return 0.0;
    final bMagSq = baselineX * baselineX +
        baselineY * baselineY +
        baselineZ * baselineZ;
    final gMagSq = _gravX * _gravX + _gravY * _gravY + _gravZ * _gravZ;
    if (bMagSq < 1e-6 || gMagSq < 1e-6) return 0.0;
    final dot =
        (baselineX * _gravX + baselineY * _gravY + baselineZ * _gravZ) /
            sqrt(bMagSq * gMagSq);
    // Clamp for floating-point safety — dot can drift slightly outside
    // [-1, 1] due to rounding, which would make acos return NaN.
    final clamped = dot < -1.0 ? -1.0 : (dot > 1.0 ? 1.0 : dot);
    return acos(clamped);
  }

  /// True when the phone has rotated past [_gravLowConfThresholdRad]
  /// since the last calibration. TripEngine halves event deductions and
  /// tags the CSV stamp with '?' when this is true, and suppresses
  /// crash detection entirely. Resistant to gaming: a residuals-based
  /// detector would soften events the moment the driver does anything
  /// aggressive; this one only fires when the actual orientation of
  /// the phone has changed, which is hard to fake while driving.
  bool get isLowConfidence =>
      _gravInit && gravityVectorAngleRad > _gravLowConfThresholdRad;

  /// Public snapshot of the gravity EMA's current estimate. TripEngine
  /// captures this per event so the trip-end post-trip re-evaluation
  /// can match an event against a later calibration commit whose
  /// gravity vector points in the same direction. Returns (0,0,0) when
  /// the EMA hasn't been initialised yet — handled by the caller.
  double get gravityEmaX => _gravX;
  double get gravityEmaY => _gravY;
  double get gravityEmaZ => _gravZ;

  /// Rolling buffer of recent gravity-EMA snapshots, sampled once per
  /// [checkOrientationShift] call (i.e. once per 1 Hz tick from the
  /// TripEngine). Used to determine whether the EMA has *settled* on
  /// a new orientation post-reorientation, which is the trigger for
  /// the fast-path recalibration. Cleared whenever [calibrate] commits
  /// a new basis (the snapshots are stale relative to the new baseline).
  final List<_GravSnap> _gravSnaps = [];

  /// Number of consecutive 1 Hz snapshots that must agree (within
  /// [_gravStableMaxAngleRad]) before the EMA is declared stable on
  /// a new orientation. 2 → ~2 s of agreement after the chaos of the
  /// reorientation has settled. Higher values delay recalibration;
  /// lower values risk firing mid-rotation while the EMA is still
  /// tracking a moving target.
  static const int _gravStableMinSnaps = 2;

  /// Maximum pairwise angle (radians, ~2°) between snapshots in the
  /// stability window. Driving vibration averages well below this at
  /// the EMA's alpha, so a phone sitting in a holder passes; a phone
  /// still being moved around does not.
  static const double _gravStableMaxAngleRad = 0.035;

  /// Fast-path recalibration trigger. When the gravity EMA has rotated
  /// past the low-confidence threshold from the calibrated baseline AND
  /// the EMA itself has been stable for [_gravStableMinSnaps] consecutive
  /// 1 Hz samples, recalibrate immediately — regardless of speed.
  ///
  /// Catches the case [checkDrift] misses: a deliberate phone reorientation
  /// looks like a chaotic 3 s spike (during which the 1 Hz drift counter
  /// keeps resetting because individual samples bounce above and below
  /// the residual threshold) followed by a settled new baseline. By
  /// the time [checkDrift]'s 10 s window would otherwise fire, the
  /// harsh-event detector has already counted several bogus spikes —
  /// see the 21:36 trip on 2026-05-10 where 12 ?-flagged events fired
  /// before any recalibration.
  ///
  /// Returns true iff a recalibration was triggered. Called from the
  /// TripEngine 1 Hz tick alongside [checkDrift].
  bool checkOrientationShift({
    required bool Function() shouldCommit,
    CalibrationCommitCallback? onCommit,
  }) {
    if (isCalibrating) return false;
    if (!isLowConfidence) {
      // Drop any in-progress stability window once the EMA has fallen
      // back inside the low-confidence threshold — we only care about
      // stability *while rotated*.
      if (_gravSnaps.isNotEmpty) _gravSnaps.clear();
      return false;
    }
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    _gravSnaps.add(_GravSnap(nowMs, _gravX, _gravY, _gravZ));
    while (_gravSnaps.length > _gravStableMinSnaps) {
      _gravSnaps.removeAt(0);
    }
    if (_gravSnaps.length < _gravStableMinSnaps) return false;
    final ref = _gravSnaps.first;
    for (int i = 1; i < _gravSnaps.length; i++) {
      final s = _gravSnaps[i];
      if (_angleBetween(ref.x, ref.y, ref.z, s.x, s.y, s.z) >
          _gravStableMaxAngleRad) {
        return false;
      }
    }
    // Stable + rotated → re-base the axes on the new orientation.
    // calibrate() will reset _gravSnaps via the post-commit clear below.
    calibrate(shouldCommit: shouldCommit, onCommit: onCommit);
    return true;
  }

  static double _angleBetween(
      double ax, double ay, double az, double bx, double by, double bz) {
    final aMagSq = ax * ax + ay * ay + az * az;
    final bMagSq = bx * bx + by * by + bz * bz;
    if (aMagSq < 1e-6 || bMagSq < 1e-6) return 0.0;
    final dot = (ax * bx + ay * by + az * bz) / sqrt(aMagSq * bMagSq);
    final clamped = dot < -1.0 ? -1.0 : (dot > 1.0 ? 1.0 : dot);
    return acos(clamped);
  }
  // Defaults match the pre-refactor fallback so a trip with no calibration
  // still scores motion sensibly.
  double fwdX = 0.0, fwdY = 1.0, fwdZ = 0.0;
  double sideX = 1.0, sideY = 0.0, sideZ = 0.0;

  bool _disposed = false;

  /// Optional hook the screen sets so it can show the "Allow always" dialog
  /// when only `whileInUse` was granted. Lives on the screen because it
  /// needs a BuildContext for `showDialog`.
  VoidCallback? onPromptAlwaysPermission;

  /// Optional hook fired when a position update arrives during the auto-detect
  /// window (no trip running). The screen owns the auto-detect tick counter +
  /// "Looks like you're driving" prompt; we just feed it speed samples.
  void Function(double speedKmh)? onIdleSpeedSample;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  /// One-time initialization — checks current permission and starts the
  /// continuous tracker if granted. Safe to call from initState.
  Future<void> init() async {
    _startCompass();
    final p = await Geolocator.checkPermission();
    final granted =
        p == LocationPermission.always || p == LocationPermission.whileInUse;
    locationGranted = granted;
    notifyListeners();
    if (granted) {
      _startContinuousTracking();
      if (p == LocationPermission.whileInUse) {
        onPromptAlwaysPermission?.call();
      }
    }
  }

  void _startCompass() {
    _compassSub?.cancel();
    final stream = FlutterCompass.events;
    if (stream == null) return; // no magnetometer / unsupported platform
    _compassSub = stream.listen((event) {
      if (_disposed) return;
      final h = event.heading;
      if (h == null || !h.isFinite) return;
      // CompassEvent.heading is degrees clockwise from magnetic north,
      // ranged -180..180 on iOS. Normalise to 0..360 to match the
      // GoogleMap Marker.rotation contract.
      compassHeading = h < 0 ? h + 360 : h;
      notifyListeners();
    });
  }

  /// Re-checks permission (typically after the user taps "Enable Location")
  /// and starts continuous tracking + centres the map if granted.
  Future<void> requestAndStart(GoogleMapController? mapController) async {
    final granted = await requestLocationPermission();
    locationGranted = granted;
    notifyListeners();
    if (granted) {
      _startContinuousTracking();
      await centerMapOnCurrentLocation(mapController);
    }
  }

  Future<bool> requestLocationPermission() async {
    LocationPermission p = await Geolocator.checkPermission();
    if (p == LocationPermission.denied) {
      p = await Geolocator.requestPermission();
      if (p == LocationPermission.denied) return false;
    }
    if (p == LocationPermission.deniedForever) return false;
    if (p == LocationPermission.whileInUse) onPromptAlwaysPermission?.call();
    return true;
  }

  Future<void> centerMapOnCurrentLocation(
      GoogleMapController? controller) async {
    final granted = await requestLocationPermission();
    locationGranted = granted;
    notifyListeners();
    if (!granted || controller == null) return;

    // Try in order of speed → accuracy:
    //   1. The position we already have from the continuous stream (instant).
    //   2. The OS's last-known position (cached, no GPS lock needed).
    //   3. A fresh GPS fix with a tight timeout so we don't sit on the
    //      world-view tile forever if the receiver is cold.
    LatLng? target = currentPosition;
    if (target == null) {
      try {
        final last = await Geolocator.getLastKnownPosition();
        if (last != null) {
          target = LatLng(last.latitude, last.longitude);
        }
      } catch (_) {}
    }
    if (target == null) {
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 6),
          ),
        );
        target = LatLng(pos.latitude, pos.longitude);
      } catch (_) {}
    }
    if (target != null) {
      controller.animateCamera(CameraUpdate.newLatLngZoom(target, 16));
      return;
    }
    // Cold start with no fix yet — wait for the first stream emission and
    // centre on it. Without this the map sits on (0,0) zoom 2 indefinitely.
    if (_positionSub == null) return;
    final completer = Completer<LatLng>();
    late final StreamSubscription<Position> oneShot;
    oneShot = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high, distanceFilter: 0),
    ).listen((p) {
      if (!completer.isCompleted) {
        completer.complete(LatLng(p.latitude, p.longitude));
      }
      oneShot.cancel();
    });
    final first = await completer.future
        .timeout(const Duration(seconds: 10), onTimeout: () => const LatLng(0, 0));
    if (first.latitude == 0 && first.longitude == 0) return;
    controller.animateCamera(CameraUpdate.newLatLngZoom(first, 16));
  }

  void _startContinuousTracking() {
    _positionSub?.cancel();
    _positionSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high, distanceFilter: 2),
    ).listen((pos) {
      if (_disposed) return;
      currentPosition = LatLng(pos.latitude, pos.longitude);
      currentHeading = pos.heading;
      continuousSpeedKmh = pos.speed * 3.6;
      notifyListeners();
      onIdleSpeedSample?.call(continuousSpeedKmh);
    });
  }

  // ── Calibration ───────────────────────────────────────────────────────────

  /// Samples the accelerometer for 3 s, then commits a new baseline (and
  /// derived orientation axes) iff [shouldCommit] still returns true after
  /// the delay. The callback lets TripEngine cancel the commit if the trip
  /// stopped during calibration.
  Future<void> calibrate({
    required bool Function() shouldCommit,
    CalibrationCommitCallback? onCommit,
  }) async {
    isCalibrating = true;
    notifyListeners();

    final xR = <double>[], yR = <double>[], zR = <double>[];
    final s = accelerometerEventStream().listen((e) {
      xR.add(e.x);
      yR.add(e.y);
      zR.add(e.z);
    });
    await Future.delayed(const Duration(seconds: 3));
    await s.cancel();
    if (_disposed) return;
    if (!shouldCommit() || xR.isEmpty) {
      isCalibrating = false;
      notifyListeners();
      return;
    }

    baselineX = xR.reduce((a, b) => a + b) / xR.length;
    baselineY = yR.reduce((a, b) => a + b) / yR.length;
    baselineZ = zR.reduce((a, b) => a + b) / zR.length;
    final axes = computeOrientationAxes(
      baselineX: baselineX,
      baselineY: baselineY,
      baselineZ: baselineZ,
    );
    fwdX = axes.fwdX;
    fwdY = axes.fwdY;
    fwdZ = axes.fwdZ;
    sideX = axes.sideX;
    sideY = axes.sideY;
    sideZ = axes.sideZ;
    // Reset the gravity EMA to the new baseline. Without this, the EMA
    // would continue tracking the OLD gravity for ~5 s after a
    // recalibration, making `isLowConfidence` falsely report true
    // immediately post-calibrate even though the basis is now correct.
    _gravX = baselineX;
    _gravY = baselineY;
    _gravZ = baselineZ;
    _gravInit = true;
    // Drop any pending stability snapshots — they were taken against
    // the OLD baseline and are meaningless after a re-commit.
    _gravSnaps.clear();
    isCalibrating = false;
    driftSeconds = 0;
    notifyListeners();
    // Notify the caller (TripEngine) of the new baseline so it can log
    // this calibration commit for post-trip re-evaluation of low-conf
    // events. Fired AFTER state is updated + listeners notified, so
    // the callback can rely on `baselineX/Y/Z`, `fwd*`, `side*`
    // reflecting the freshly-committed values.
    onCommit?.call(
      DateTime.now().millisecondsSinceEpoch,
      baselineX, baselineY, baselineZ,
      fwdX, fwdY, fwdZ,
      sideX, sideY, sideZ,
    );
  }

  /// Re-runs calibration if the live accel reading has drifted from the
  /// baseline for ≥10 s while the vehicle is moving. Called by TripEngine
  /// from its 1 Hz timer with the latest accel sample.
  void checkDrift(
    double x, double y, double z, {
    required bool isTripActive,
    required double currentSpeedKmh,
    required bool Function() shouldCommit,
    CalibrationCommitCallback? onCommit,
  }) {
    if (!isTripActive || isCalibrating) return;
    // Walking / idling can easily exceed the threshold without representing a
    // mounting shift, so skip drift detection below real driving speeds.
    if (currentSpeedKmh < 15) {
      driftSeconds = 0;
      return;
    }
    final isDrifting = (x - baselineX).abs() > 3.0 ||
        (y - baselineY).abs() > 3.0 ||
        (z - baselineZ).abs() > 3.0;
    if (isDrifting) {
      driftSeconds++;
      if (driftSeconds >= 10) {
        calibrate(shouldCommit: shouldCommit, onCommit: onCommit);
      }
    } else {
      driftSeconds = 0;
    }
  }

  // ── Projection helpers (used by TripEngine for motion + crash analysis) ──

  /// Projects a raw accel sample onto the calibrated forward axis.
  /// Positive = pushed toward the windshield (braking); negative = pushed
  /// back into the seat (harsh acceleration).
  double projectForward(double x, double y, double z) =>
      (x - baselineX) * fwdX + (y - baselineY) * fwdY + (z - baselineZ) * fwdZ;

  /// Projects onto the calibrated lateral axis. Sign indicates left/right.
  double projectSide(double x, double y, double z) =>
      (x - baselineX) * sideX +
      (y - baselineY) * sideY +
      (z - baselineZ) * sideZ;

  /// Magnitude of the residual acceleration vector — used by crash detection.
  double residualMagnitude(double x, double y, double z) {
    final rx = x - baselineX;
    final ry = y - baselineY;
    final rz = z - baselineZ;
    return sqrt(rx * rx + ry * ry + rz * rz);
  }

  /// Open the OS app-settings page (for the "Allow all the time" upgrade).
  /// Exposed here so the screen's permission dialog doesn't need a separate
  /// import of permission_handler.
  Future<void> openAppLocationSettings() => openAppSettings();

  @override
  void dispose() {
    _disposed = true;
    _positionSub?.cancel();
    _compassSub?.cancel();
    super.dispose();
  }
}

/// One snapshot of the gravity EMA, taken at a 1 Hz tick by
/// [SensorController.checkOrientationShift]. Buffered so the fast-path
/// recalibrator can decide whether the EMA has settled on a new
/// orientation (small pairwise angles across the window) versus is
/// still being moved around (large pairwise angles).
class _GravSnap {
  final int tMs;
  final double x, y, z;
  const _GravSnap(this.tMs, this.x, this.y, this.z);
}
