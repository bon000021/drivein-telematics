// TripScreen: layout shell over SensorController + TripEngine.
//
// All driving-time work — sensor subscriptions, calibration, scoring,
// crash detection, the 1 Hz tick, voice coaching — lives in
// `lib/trip/sensor_controller.dart` and `lib/trip/trip_engine.dart`.
// This file owns only what's intrinsically UI:
//   - the GoogleMap + its overlays
//   - destination/route preview state and the confirm pill
//   - the report picker, marker icons
//   - the auto-detect ("Looks like you're driving") prompt
//   - the camera, the slide-to-end widget, navigation to the summary screen.
//
// The screen rebuilds reactively via a single `ListenableBuilder` over
// `Listenable.merge([_sensor, _engine])` — Flutter elides unchanged subtrees
// so the merged subscription is fine for one screen.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../beacon/beacon_constants.dart';
import '../beacon/beacon_scanner.dart';
import '../core/flags.dart';
import '../core/glass_panel.dart';
import '../core/menu_button.dart';
import '../core/models.dart';
import '../core/notifications.dart';
import '../core/scoring.dart';
import '../core/theme.dart';
import '../services/speed_limit/cached_speed_limit_provider.dart';
import '../services/speed_limit/osm_speed_limit_provider.dart';
import '../services/speed_limit/speed_limit_cache.dart';
import '../services/speed_limit/speed_limit_provider.dart';
import '../services/weather/weather_provider.dart';
import '../trip/csv_export.dart';
import '../trip/destination_search.dart';
import '../trip/hud_widgets.dart';
import '../trip/markers.dart';
import '../trip/places_service.dart';
import '../trip/road_chooser_sheet.dart';
import '../trip/roads_service.dart';
import '../trip/routes_service.dart';
import '../trip/sensor_controller.dart';
import '../trip/slide_to_end.dart';
import '../trip/start_trip_pill.dart';
import '../trip/trip_engine.dart';
import '../trip/voice_coach.dart';
import 'trip_summary_screen.dart';

class TripScreen extends StatefulWidget {
  final VoidCallback? onMenuTap;
  const TripScreen({super.key, this.onMenuTap});
  @override
  State<TripScreen> createState() => _TripScreenState();
}

class _TripScreenState extends State<TripScreen>
    with SingleTickerProviderStateMixin {

  late final VoiceCoach _voice;
  late final SensorController _sensor;
  late final TripEngine _engine;
  late final Listenable _merged;

  // Beta advanced-scoring providers. Wired here (not inside TripEngine) so
  // the engine stays constructible in tests without HTTP/DB. Cache is
  // shared across trips so repeated drives along the same roads hit sqlite
  // instead of Overpass.
  late final SpeedLimitProvider _speedLimitProvider;
  late final WeatherProvider _weatherProvider;

  // ── UI-only state (everything else lives on _sensor / _engine) ───────────

  GoogleMapController? _mapController;
  BitmapDescriptor? _arrowMarker;

  /// Last known reliable GPS course-over-ground (degrees, 0..360),
  /// captured during a trip and gated to samples where speed is high
  /// enough that GPS heading is meaningful (~5 km/h — below that the
  /// receiver fits a course to noise). Used to lock the camera bearing
  /// AND the cursor rotation to direction-of-travel during a trip, so
  /// the map "faces forward" the way Google Maps navigation does. Held
  /// across red-light stops so the map doesn't spin while stationary.
  /// Reset on each [_startTrip]; not used while no trip is active
  /// (cursor falls back to magnetometer-fused compass heading then,
  /// which is the right semantic for an idle map view).
  double? _lastTripBearing;

  /// Most recent zoom level reported by the map, tracked via
  /// [GoogleMap.onCameraMove]. We need this because animating to a
  /// new bearing during a trip uses [CameraUpdate.newCameraPosition],
  /// which requires a full CameraPosition (target + zoom + bearing).
  /// Without preserving the user's current zoom, every position update
  /// would yank the camera back to a fixed default and override pinch
  /// gestures. Defaults to the trip-start zoom (17) until the first
  /// move callback fires.
  double _currentMapZoom = 17.0;

  // Destination + planned route preview. Owned here because the search /
  // confirm flow is purely a UI surface; the engine only needs to know the
  // destination at start time.
  LatLng? _destination;
  String? _destinationLabel;
  List<TrafficSegment> _plannedRouteSegments = [];
  int? _plannedRouteDistanceMeters;
  int? _plannedRouteDurationSeconds;
  bool _fetchingRoute = false;

  // Report picker state.
  bool _showReportPicker = false;
  final List<ReportPlacement> _reportPlacements = [];
  final Map<int, BitmapDescriptor> _reportIcons = {};

  // Auto-detect ("Looks like you're driving") UI state. Driven by the
  // sensor's continuous-tracking callback.
  int _autoDetectTicks = 0;
  bool _showDrivingPrompt = false;

  // Beacon prototype scanner — non-null ONLY when the beta toggle is
  // ON (constructed in initState after the pref read). Null means the
  // feature is dormant and no beacon code runs on this screen.
  BeaconScanner? _beaconScanner;

  // ── Lifecycle ─────────────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();

    _voice = VoiceCoach();
    _sensor = SensorController();
    _speedLimitProvider = CachedSpeedLimitProvider(
      // Pass the road-class defaults from ScoringConfig so the OSM provider
      // can return a per-class fallback (motorway 100, primary 80,
      // residential 40, etc.) when a matched way has no parseable
      // `maxspeed` tag. Without this, ~all Indian roads return null
      // because OSM lacks per-road maxspeed tagging in most areas, and
      // the engine falls back to its hardcoded 80/120 — which is way too
      // lax for residential streets and ignores the whole reason we
      // built the provider.
      upstream: OsmSpeedLimitProvider(
        fallbackByHighwayClass:
            defaultScoringConfig.roadClassSpeedDefaultsKmh,
      ),
      cache: SqliteSpeedLimitCache(),
    );
    _weatherProvider = OpenMeteoWeatherProvider();
    _engine = TripEngine(
      sensor: _sensor,
      voice: _voice,
      speedLimitProvider: _speedLimitProvider,
      weatherProvider: _weatherProvider,
    );
    _merged = Listenable.merge([_sensor, _engine]);

    // Background-location nudge is owned by PermissionsScreen, which
    // requires Always upfront and re-shows on rescindment. The legacy
    // in-trip dialog (_promptAlwaysPermission) was redundant.
    _sensor.onIdleSpeedSample = _handleIdleSpeedSample;
    _engine.onTripPositionUpdate = (latLng) {
      final c = _mapController;
      if (c == null) return;
      // Outside a trip we just pan the camera. During a trip we ALSO
      // rotate the camera bearing to match direction-of-travel, so the
      // map always "faces forward" — same convention as Google Maps
      // navigation. GPS course-over-ground is unreliable below ~5 km/h
      // (receiver fits a course to noise when stationary), so we cache
      // the last good heading and keep using it through stops.
      if (!_engine.isTripActive) {
        c.animateCamera(CameraUpdate.newLatLng(latLng));
        return;
      }
      if (_engine.currentSpeedKmh > 5.0 && _sensor.currentHeading.isFinite) {
        _lastTripBearing = _sensor.currentHeading;
      }
      final bearing = _lastTripBearing ?? 0.0;
      c.animateCamera(
        CameraUpdate.newCameraPosition(
          CameraPosition(
            target: latLng,
            zoom: _currentMapZoom,
            bearing: bearing,
          ),
        ),
      );
    };
    _engine.onTripStarted = _onTripStartedZoom;
    _engine.onAutoStop = _onAutoStopArrived;

    createArrowMarker().then((icon) {
      if (!mounted) return;
      setState(() => _arrowMarker = icon);
    });
    for (var i = 0; i < kReportEvents.length; i++) {
      final idx = i;
      createEmojiMarker(kReportEvents[idx].emoji).then((icon) {
        if (!mounted) return;
        setState(() => _reportIcons[idx] = icon);
      });
    }

    _voice.loadLearningMode();
    _sensor.init();

    // Beacon prototype (feature-flag default OFF). When ON, run a
    // foreground LOW_POWER scan while this tab is mounted so a vehicle
    // can be bound at trip start. Toggle OFF → scanner is never
    // constructed and zero beacon code executes (the acceptance
    // criterion). Scan-mode policy documented in beacon_scanner.dart.
    // kBeaconInBuild compiles the whole hookup out of release builds
    // until the in-car Phase 1 check happens.
    if (kBeaconInBuild) {
      SharedPreferences.getInstance().then((prefs) {
        if (!mounted) return;
        if (prefs.getBool(kBeaconPrototypePref) ?? false) {
          setState(() {
            _beaconScanner = BeaconScanner();
          });
          _beaconScanner!.start();
        }
      });
    }
  }

  @override
  void dispose() {
    // Engine before sensor — engine reads sensor fields in its callbacks.
    _engine.dispose();
    _sensor.dispose();
    _voice.dispose();
    _beaconScanner?.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  // ── Sensor / engine wiring callbacks ──────────────────────────────────────

  /// Called by SensorController on every continuous-tracking sample. Drives
  /// the auto-detect prompt — fires once after 30 sustained-fast samples and
  /// clears once the user slows down.
  void _handleIdleSpeedSample(double kmh) {
    if (_engine.isTripActive) return;
    if (kmh > 20) {
      _autoDetectTicks++;
      if (_autoDetectTicks == 30 && !_showDrivingPrompt) {
        setState(() => _showDrivingPrompt = true);
        _fireDrivingNotification();
      }
    } else if (kmh < 3) {
      _autoDetectTicks = 0;
      if (_showDrivingPrompt) setState(() => _showDrivingPrompt = false);
    }
  }

  void _onTripStartedZoom() {
    Future.delayed(const Duration(milliseconds: 400), () {
      final pos = _sensor.currentPosition;
      if (pos == null || _mapController == null) return;
      // Seed the trip-mode bearing cache so the cursor + camera face
      // forward from the very first frame instead of waiting for the
      // first GPS update inside onTripPositionUpdate.
      if (_sensor.currentHeading.isFinite) {
        _lastTripBearing = _sensor.currentHeading;
      }
      _currentMapZoom = 17;
      _mapController!.animateCamera(
        CameraUpdate.newCameraPosition(CameraPosition(
          target: pos, zoom: 17, bearing: _lastTripBearing ?? 0.0,
        )),
      );
    });
  }

  Future<void> _onAutoStopArrived() async {
    final result = await _engine.stop();
    if (!mounted) return;
    setState(_clearDestinationState);
    _writeCsvAndNavigate(result);
  }

  Future<void> _fireDrivingNotification() async {
    try {
      await notifPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      await notifPlugin.show(
        42,
        "🚗  Looks like you're driving!",
        'Open DriveIn to start tracking your trip.',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'driving_detect', 'Driving Detection',
            channelDescription: 'Shown when driving is auto-detected',
            importance: Importance.high,
            priority: Priority.high,
          ),
        ),
      );
    } catch (_) {}
  }

  // ── Trip control ──────────────────────────────────────────────────────────

  void _startTrip() {
    setState(() {
      _showDrivingPrompt = false;
      _autoDetectTicks = 0;
    });
    // Clear stale heading from any prior trip so the first
    // onTripPositionUpdate seeds from the live GPS, not the value
    // captured at the previous trip's last moving sample.
    _lastTripBearing = null;
    // Beacon prototype: snapshot the strongest fresh DriveIn beacon at
    // the moment of start (null when the toggle is off or nothing in
    // sight — trip proceeds exactly as before).
    final binding = _beaconScanner?.currentBinding;
    _engine.start(
      destination: _destination,
      beaconFleetId: binding?.fleetId,
      beaconVehicleId: binding?.vehicleId,
    );
  }

  Future<void> _stopTrip() async {
    final result = await _engine.stop();
    if (!mounted) return;
    setState(_clearDestinationState);
    _writeCsvAndNavigate(result);
  }

  // ── Destination + planned route ───────────────────────────────────────────

  Future<void> _onPlaceSelected(PlaceDetails details) async {
    final pos = _sensor.currentPosition;
    if (pos == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(
                t('Waiting for your location — try again in a moment.')),
            duration: const Duration(seconds: 2)),
      );
      return;
    }
    setState(() {
      _destination = details.location;
      _destinationLabel = details.displayName.isNotEmpty
          ? details.displayName
          : details.formattedAddress;
      _plannedRouteSegments = [];
      _plannedRouteDistanceMeters = null;
      _plannedRouteDurationSeconds = null;
      _fetchingRoute = true;
    });
    final route = await RoutesService().fetchRoute(
      origin: pos,
      destination: details.location,
    );
    if (!mounted) return;
    if (route == null) {
      setState(() => _fetchingRoute = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(t('Could not fetch route. Try again.')),
            duration: const Duration(seconds: 2)),
      );
      setState(_clearDestinationState);
      return;
    }
    setState(() {
      _plannedRouteSegments = route.segments;
      _plannedRouteDistanceMeters = route.distanceMeters;
      _plannedRouteDurationSeconds = route.durationSeconds;
      _fetchingRoute = false;
    });
    _fitCameraToRoute(route.fullPath);
  }

  void _clearDestinationState() {
    _destination = null;
    _destinationLabel = null;
    _plannedRouteSegments = [];
    _plannedRouteDistanceMeters = null;
    _plannedRouteDurationSeconds = null;
    _fetchingRoute = false;
  }

  void _fitCameraToRoute(List<LatLng> path) {
    if (path.isEmpty || _mapController == null) return;
    double minLat = path.first.latitude, maxLat = path.first.latitude;
    double minLng = path.first.longitude, maxLng = path.first.longitude;
    for (final p in path) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        80,
      ),
    );
  }

  // ── Report flow ───────────────────────────────────────────────────────────

  Future<void> _placeReport(int idx) async {
    final pos = _sensor.currentPosition;
    if (pos == null) return;
    setState(() => _showReportPicker = false);

    String? chosenPlaceId;
    LatLng pinLocation = pos;
    try {
      final roads = await RoadsService()
          .nearestRoads(pos)
          .timeout(const Duration(milliseconds: 600));
      if (!mounted) return;
      if (roads.length == 1) {
        chosenPlaceId = roads.first.placeId;
        pinLocation = roads.first.snapped;
      } else if (roads.length > 1) {
        final picked = await showRoadChooserSheet(
          context: context,
          candidates: roads,
          tapLocation: pos,
          reportLabel: kReportEvents[idx].label,
          reportEmoji: kReportEvents[idx].emoji,
          currentSpeedKmh: _engine.currentSpeedKmh,
        );
        if (!mounted) return;
        if (picked == null) return;
        chosenPlaceId = picked.placeId;
        pinLocation = picked.snapped;
      }
    } on TimeoutException {
      // Roads API too slow — drop the pin at the GPS fix.
    } catch (_) {
      // Other failures non-fatal.
    }

    final placement = ReportPlacement(
      'r_${DateTime.now().millisecondsSinceEpoch}',
      pinLocation,
      idx,
      roadPlaceId: chosenPlaceId,
    );

    if (_reportIcons.containsKey(idx)) {
      setState(() => _reportPlacements.add(placement));
    } else {
      final icon = await createEmojiMarker(kReportEvents[idx].emoji);
      if (!mounted) return;
      setState(() {
        _reportIcons[idx] = icon;
        _reportPlacements.add(placement);
      });
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
          '${kReportEvents[idx].emoji}  ${kReportEvents[idx].label} reported'),
      duration: const Duration(seconds: 2),
      backgroundColor: kReportEvents[idx].color.withValues(alpha: 0.92),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
    ));
  }

  void _onReportButtonTap() {
    if (_sensor.currentPosition == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(t('Waiting for location…')),
        duration: const Duration(seconds: 2),
        backgroundColor: Colors.black.withValues(alpha: 0.85),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      ));
      return;
    }
    setState(() => _showReportPicker = !_showReportPicker);
  }

  // ── Trip-end navigation ───────────────────────────────────────────────────

  Future<void> _writeCsvAndNavigate(TripStopResult r) async {
    // Non-meaningful trip (tap-Start-tap-Stop, no real driving) — the
    // engine already skipped the DB insert + upload. Don't write a CSV
    // or push the summary screen; just tell the driver it was too short
    // and drop them back on the map. Keeps lifetime stats + streak clean.
    if (!r.recorded) {
      _voice.speakTripTooShort();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: cardBg,
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          content: Text(
            t('Trip too short to record — drive a bit further next time.'),
            style: TextStyle(color: primaryText),
          ),
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }
    final csvPath = await writeTripCsv(
      log: r.sensorLog,
      displayScore: r.score,
      legacyScore: r.legacyScore,
      advancedScore: r.advancedScore,
      seconds: r.seconds,
      eventsRaw: r.eventsRaw,
      eventsClusterFiltered: r.eventsClusterFiltered,
      eventsPhantomFiltered: r.eventsPhantomFiltered,
      eventsRescued: r.eventsRescued,
      eventsFinal: r.eventsFinal,
      permissionStamp: r.permissionStamp,
      beaconFleetId: r.beaconFleetId,
      beaconVehicleId: r.beaconVehicleId,
      batteryStartPct: r.batteryStartPct,
      batteryEndPct: r.batteryEndPct,
      batteryChargingAtEnd: r.batteryChargingAtEnd,
      calibrationCount: r.calibrationCount,
      calibrationTimesSec: r.calibrationTimesSec,
    );
    if (!mounted) return;
    // Always-on spoken confirmation (accessibility — drivers who don't
    // read comfortably still hear their score). Separate from the
    // learning-mode coaching comparison the engine already fires.
    _voice.speakTripSaved(r.score);
    Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 400),
        pageBuilder: (_, _, _) => TripSummaryScreen(
          score: r.score,
          seconds: r.seconds,
          brakingCount: r.braking,
          accelerationCount: r.acceleration,
          turnCount: r.turns,
          maxSpeed: r.maxSpeedKmh,
          speedingCount: r.speeding,
          routePoints: r.route,
          csvPath: csvPath,
          distanceKm: r.distanceKm,
          drivingPattern: r.pattern,
          patternAdvice: r.advice,
          tripDate: r.tripDate,
          smoothnessScore: r.smoothness,
          speedScore: r.speedSub,
          contextScore: r.contextSub,
          contextLabel: r.contextLabel,
          speedingSeconds: r.speedingSeconds,
          feedback: r.feedback,
          gapSecondsMoving: computeGapStats(r.sensorLog).gapSecondsMoving,
          localTripId: r.localTripId,
        ),
        transitionsBuilder: (_, animation, _, child) {
          final curved =
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: curved,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.04),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    context.watch<LocaleNotifier>();
    return ListenableBuilder(
      listenable: _merged,
      builder: (context, _) => _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final isTripActive = _engine.isTripActive;
    final isCalibrating = _sensor.isCalibrating;
    final locationGranted = _sensor.locationGranted;
    final currentPosition = _sensor.currentPosition;
    final currentSpeedKmh = _engine.currentSpeedKmh;
    final arrivedAnnounced = _engine.arrivedAnnounced;

    return PopScope(
      canPop: !isTripActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isTripActive) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(t('Stop the trip before going back.')),
              behavior: SnackBarBehavior.floating,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      },
      child: Scaffold(
        backgroundColor: appBg,
        body: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: Stack(children: [

                // ── Map ──────────────────────────────────────────────────
                GoogleMap(
                  initialCameraPosition:
                      const CameraPosition(target: LatLng(0, 0), zoom: 2),
                  style: activeMapStyle,
                  myLocationEnabled: false,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                  markers: {
                    if (currentPosition != null && _arrowMarker != null)
                      Marker(
                        markerId: const MarkerId('nav_arrow'),
                        position: currentPosition,
                        icon: _arrowMarker!,
                        anchor: const Offset(0.5, 0.5),
                        // `flat` = lay the icon on the map; `rotation`
                        // spins the wedge around the anchor.
                        //
                        // During a trip we use the cached GPS course-
                        // over-ground (direction of travel). The camera
                        // bearing is locked to the same value, so the
                        // wedge appears pointing UP the screen — same
                        // convention as Google Maps navigation.
                        //
                        // Outside a trip the map isn't rotated, so we
                        // use the magnetometer-fused compass heading —
                        // the wedge points wherever the phone is
                        // facing (useful as a "where am I looking"
                        // indicator on the idle map view).
                        flat: true,
                        rotation: isTripActive
                            ? (_lastTripBearing ??
                                (_sensor.currentHeading.isFinite
                                    ? _sensor.currentHeading
                                    : 0.0))
                            : (_sensor.compassHeading ??
                                (_sensor.currentHeading.isFinite
                                    ? _sensor.currentHeading
                                    : 0)),
                        zIndexInt: 2,
                      ),
                    if (_destination != null)
                      Marker(
                        markerId: const MarkerId('destination'),
                        position: _destination!,
                        icon: BitmapDescriptor.defaultMarkerWithHue(
                            BitmapDescriptor.hueRed),
                        zIndexInt: 3,
                      ),
                    ..._reportPlacements
                        .where((r) => _reportIcons.containsKey(r.eventIndex))
                        .map((r) => Marker(
                              markerId: MarkerId(r.id),
                              position: r.position,
                              icon: _reportIcons[r.eventIndex]!,
                              anchor: const Offset(0.5, 0.5),
                              zIndexInt: 1,
                            )),
                  },
                  polylines: {
                    for (var i = 0; i < _plannedRouteSegments.length; i++)
                      Polyline(
                        polylineId: PolylineId('plan_$i'),
                        points: _plannedRouteSegments[i].points,
                        color: _plannedRouteSegments[i].color,
                        width: 6,
                        zIndex: 0,
                      ),
                    // Driven path — drawn as two stacked polylines so the
                    // blue line reads as "the lane you took" with a darker
                    // edge, rather than a thin stripe over the road. Width
                    // tuned to roughly match a single road lane at the
                    // typical street-level zoom (17).
                    if (_engine.routePoints.length > 1) ...{
                      Polyline(
                        polylineId: const PolylineId('route_casing'),
                        points: _engine.routePoints
                            .map((p) => p.position)
                            .toList(),
                        // Darker outer casing.
                        color: const Color(0xFF0B57D0),
                        width: 16,
                        zIndex: 1,
                        startCap: Cap.roundCap,
                        endCap: Cap.roundCap,
                        jointType: JointType.round,
                      ),
                      Polyline(
                        polylineId: const PolylineId('route'),
                        points: _engine.routePoints
                            .map((p) => p.position)
                            .toList(),
                        // Google-Maps navigation blue.
                        color: const Color(0xFF1A73E8),
                        width: 12,
                        zIndex: 2,
                        startCap: Cap.roundCap,
                        endCap: Cap.roundCap,
                        jointType: JointType.round,
                      ),
                    },
                  },
                  onMapCreated: (c) {
                    _mapController = c;
                    _sensor.centerMapOnCurrentLocation(c);
                  },
                  // Tracks the user's current zoom so trip-mode camera
                  // updates (which use newCameraPosition to set bearing)
                  // can preserve it instead of yanking back to a fixed
                  // default and overriding pinch gestures.
                  onCameraMove: (pos) => _currentMapZoom = pos.zoom,
                ),

                // ── Location denied overlay ───────────────────────────────
                if (!locationGranted)
                  Positioned.fill(
                    child: Container(
                      color: const Color.fromARGB(210, 0, 0, 0),
                      child: Center(
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.location_off,
                              color: Colors.white38, size: 64),
                          const SizedBox(height: 20),
                          Text(t('Location Required'),
                              style: const TextStyle(color: Colors.white,
                                  fontSize: 22, fontWeight: FontWeight.bold)),
                          const SizedBox(height: 10),
                          Text(
                            t('DriveIn needs location access\nto track your trips.'),
                            style: const TextStyle(
                                color: Colors.white54, fontSize: 14),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 28),
                          ElevatedButton.icon(
                            onPressed: () =>
                                _sensor.requestAndStart(_mapController),
                            icon: const Icon(Icons.location_on),
                            label: Text(t('Enable Location')),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: accentBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 28, vertical: 14),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(30)),
                            ),
                          ),
                        ]),
                      ),
                    ),
                  ),

                // ── Location pill ─────────────────────────────────────────
                // Amber-glass instead of saffron — saffron is reserved
                // for primary actions (Start Trip, Continue), not for
                // warnings. Same affordance, but the eye now reads
                // "needs attention" instead of "tap to do thing."
                if (!locationGranted)
                  Positioned(
                    top: 18, left: 68,
                    child: GestureDetector(
                      onTap: () => _sensor.requestAndStart(_mapController),
                      child: GlassPanel(
                        tone: GlassTone.warning,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        borderRadius: 100,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.location_off,
                              color: Color(0xFFFF9F0A), size: 15),
                          const SizedBox(width: 6),
                          Text(t('Location Off'),
                              style: const TextStyle(
                                  color: Color(0xFFFFC062),
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                  ),

                // ── Calibrating badge ─────────────────────────────────────
                // Two cases: the initial 3 s calibration that fires at
                // every trip start, and the fast-path recalibration that
                // fires mid-trip when SensorController detects the
                // phone has been reoriented and settled on a new
                // orientation. We differentiate them via secondsElapsed
                // — the initial pass completes well before t=5 s, so
                // anything after that is a mid-trip event. The mid-trip
                // copy is paired with a voice cue from VoiceCoach since
                // the driver typically isn't looking at the screen.
                if (isCalibrating && isTripActive)
                  Positioned(
                    top: 16, left: 0, right: 0,
                    child: Center(
                      child: GlassPanel(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 7),
                        borderRadius: 100,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const SizedBox(
                            width: 11, height: 11,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: accentBlue),
                          ),
                          const SizedBox(width: 8),
                          Text(
                              _engine.secondsElapsed > 5
                                  ? t('Recalibrating…')
                                  : t('Calibrating…'),
                              style: TextStyle(
                                  color: primaryText,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500)),
                        ]),
                      ),
                    ),
                  ),

                // ── Beacon vehicle chip (prototype, toggle-gated) ────────
                // Pre-trip only: shows which vehicle would be bound if
                // the trip started now. Live-updates off the scanner's
                // ChangeNotifier; hidden entirely when the feature is
                // off (_beaconScanner null) or nothing is in sight.
                if (_beaconScanner != null && !isTripActive)
                  Positioned(
                    top: 16, left: 0, right: 0,
                    child: Center(
                      child: ListenableBuilder(
                        listenable: _beaconScanner!,
                        builder: (context, _) {
                          final b = _beaconScanner!.currentBinding;
                          if (b == null) return const SizedBox.shrink();
                          return GlassPanel(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 7),
                            borderRadius: 100,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.directions_car_rounded,
                                    color: Color(0xFF6EA8FF), size: 14),
                                const SizedBox(width: 7),
                                Text(
                                  '${t('Vehicle')} ${b.vehicleId} ${t('detected')}',
                                  style: TextStyle(
                                      color: primaryText,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                // ── Recording indicator ──────────────────────────────────
                // Glanceable reassurance that the trip is actually
                // capturing. Shares the top-center slot with the
                // calibration badge (mutually exclusive — calibration
                // shows while isCalibrating, this shows after). Drivers
                // worried "did the app stop?" get a calm green pulse.
                if (isTripActive && !isCalibrating)
                  const Positioned(
                    top: 16, left: 0, right: 0,
                    child: Center(child: _RecordingBadge()),
                  ),

                // ── Speed sign ────────────────────────────────────────────
                if (isTripActive && !isCalibrating)
                  Positioned(
                    top: 16, right: 16,
                    child: SpeedSign(currentSpeed: currentSpeedKmh),
                  ),

                // ── Driving auto-detect prompt ───────────────────────────
                if (_showDrivingPrompt && !isTripActive)
                  Positioned(
                    top: 16, left: 16, right: 16,
                    child: GlassPanel(
                      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                      child: Row(children: [
                        const Text('🚗', style: TextStyle(fontSize: 22)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t("Looks like you're driving!"),
                                  style: const TextStyle(color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                              Text(t('Start tracking your trip?'),
                                  style: TextStyle(
                                      color: labelText, fontSize: 11)),
                            ],
                          ),
                        ),
                        // Saffron stays here — it's the primary action
                        // inside the prompt, not chrome.
                        GestureDetector(
                          onTap: _startTrip,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                                color: accentBlue,
                                borderRadius: BorderRadius.circular(20)),
                            child: Text(t('Start'),
                                style: const TextStyle(color: Colors.white,
                                    fontSize: 12, fontWeight: FontWeight.w600)),
                          ),
                        ),
                        const SizedBox(width: 4),
                        GestureDetector(
                          onTap: () => setState(() {
                            _showDrivingPrompt = false;
                            _autoDetectTicks = 0;
                          }),
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Icon(Icons.close_rounded,
                                color: labelText, size: 18),
                          ),
                        ),
                      ]),
                    ),
                  ),

                // ── Report picker — dim overlay ───────────────────────────
                if (_showReportPicker)
                  Positioned.fill(
                    child: GestureDetector(
                      onTap: () => setState(() => _showReportPicker = false),
                      child: Container(
                          color: Colors.black.withValues(alpha: 0.45)),
                    ),
                  ),

                // ── Report picker — frosted glass panel ───────────────────
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 350),
                  curve: Curves.easeOutCubic,
                  bottom: _showReportPicker ? 88 : -380,
                  left: 16, right: 16,
                  child: IgnorePointer(
                    ignoring: !_showReportPicker,
                    child: GestureDetector(
                      onTap: () {},
                      child: GlassPanel(
                        padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                        borderRadius: 24,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 36, height: 4,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.30),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Text(t('Report an incident'),
                                style: const TextStyle(color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600)),
                            const SizedBox(height: 16),
                            Row(
                              mainAxisAlignment:
                                  MainAxisAlignment.spaceEvenly,
                              children: List.generate(
                                4,
                                (i) => ReportEmojiButton(
                                  event: kReportEvents[i],
                                  onTap: () => _placeReport(i),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment:
                                  MainAxisAlignment.spaceEvenly,
                              children: List.generate(
                                4,
                                (i) => ReportEmojiButton(
                                  event: kReportEvents[i + 4],
                                  onTap: () => _placeReport(i + 4),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // ── Trip button — slide-to-end after arrival, otherwise the
                // standard start/stop pill. Centred, 55 % width.
                Positioned(
                  bottom: 20, left: 0, right: 0,
                  child: Center(
                    child: FractionallySizedBox(
                      widthFactor:
                          isTripActive && arrivedAnnounced ? 0.72 : 0.55,
                      child: isTripActive && arrivedAnnounced
                          ? SlideToEnd(onConfirmed: _stopTrip)
                          : TripActionButton(
                              isTripActive: isTripActive,
                              onPressed: isTripActive
                                  ? _stopTrip
                                  : (locationGranted ? _startTrip : null),
                            ),
                    ),
                  ),
                ),

                // ── Confirm pill ─────────────────────────────────────────
                if (!isTripActive &&
                    _destination != null &&
                    _plannedRouteSegments.isNotEmpty &&
                    !_fetchingRoute)
                  Positioned(
                    bottom: 100, left: 16, right: 16,
                    child: StartTripPill(
                      destinationLabel: _destinationLabel ?? '',
                      distanceMeters: _plannedRouteDistanceMeters,
                      durationSeconds: _plannedRouteDurationSeconds,
                      onConfirm: _startTrip,
                      onCancel: () => setState(_clearDestinationState),
                    ),
                  ),

                // ── Route-loading indicator ───────────────────────────────
                if (!isTripActive && _fetchingRoute)
                  Positioned(
                    bottom: 100, left: 0, right: 0,
                    child: Center(
                      child: GlassPanel(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        borderRadius: 100,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          const SizedBox(
                            width: 14, height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          ),
                          const SizedBox(width: 10),
                          Text(t('Fetching route…'),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ),
                  ),

                // ── Report button — bottom-left ───────────────────────────
                Positioned(
                  bottom: 36, left: 20,
                  child: ReportButton(
                    showPicker: _showReportPicker,
                    onTap: _onReportButtonTap,
                  ),
                ),

                // ── Hamburger menu ────────────────────────────────────────
                Positioned(
                  top: 12, left: 12,
                  child: MenuFab(onTap: widget.onMenuTap),
                ),

                // ── Search bar ────────────────────────────────────────────
                if (!isTripActive && _destination == null)
                  Positioned(
                    top: 12, left: 68, right: 12,
                    child: DestinationSearch(
                      userLocation: currentPosition,
                      onPlaceSelected: _onPlaceSelected,
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small pulsing "Recording" pill shown top-center while a trip is
/// actively capturing (and calibration has finished). Pure
/// reassurance — gives the driver a glanceable "yes, it's working"
/// signal so they don't worry the app silently stopped. The green
/// dot breathes via a 1.4 s opacity loop; calm, not attention-grabbing.
class _RecordingBadge extends StatefulWidget {
  const _RecordingBadge();

  @override
  State<_RecordingBadge> createState() => _RecordingBadgeState();
}

class _RecordingBadgeState extends State<_RecordingBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF30D158);
    return GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      borderRadius: 100,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: 0.35, end: 1.0).animate(
              CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
            ),
            child: Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                color: green,
                shape: BoxShape.circle,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            t('Recording'),
            style: TextStyle(
              color: primaryText,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
