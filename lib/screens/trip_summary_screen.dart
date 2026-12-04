// Post-trip summary — map-first editorial layout.
//
// The route fills the upper portion (460 dp) as a static GoogleMap with
// quality-coloured polyline segments and saffron / red endpoint dots. A
// rounded sheet rises over the map bottom-fade and carries the score in
// editorial type, then a hairline metric strip, three sub-score rows
// (Smoothness · Speed management · Context), an insurance grade row, and
// a single CTA + tertiary text links.
//
// The constructor is unchanged from the previous (ring-based) design so
// `trip_screen.dart`'s push site doesn't need to know.
//
// What's wired to real data:
//   - score, sub-scores, advice, duration, distance, max speed:
//     all from the props the trip engine already passes through.
//   - tripDate eyebrow → "TODAY · TRIP SCORE" / "YESTERDAY · TRIP SCORE"
//     / "DD/MM/YYYY · TRIP SCORE", computed at render time.
//   - Insurance grade derived from score (A ≥ 90, B ≥ 80, C ≥ 70, D ≥ 50,
//     else F) per the prototype contract.
//   - From → To: best-effort reverse-geocode of the route endpoints via
//     Google's Geocoding REST API. Falls back to a time-range chip if
//     the API key is the placeholder, the call fails, or the trip has
//     no route.
//
// What's intentionally dropped from the prior screen:
//   - Animated score-ring expansion on mount (editorial type doesn't
//     need a tick animation).
//   - Personalised "Hi {firstName}," + long buildTripFeedback paragraph
//     (the prototype hands that role to `patternAdvice`).
//   - Saffron-tinted insurance card (now a hairline-divided row).

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/db.dart';
import '../core/flags.dart';
import '../core/models.dart';
import '../core/prefs.dart';
import '../core/secrets.dart';
import '../core/theme.dart';

class TripSummaryScreen extends StatefulWidget {
  final int score;
  final int seconds;
  final int brakingCount;
  final int accelerationCount;
  final int turnCount;
  final double maxSpeed;
  final int speedingCount;
  final List<RoutePoint> routePoints;
  final String? csvPath;
  final double distanceKm;
  final String drivingPattern;
  final String patternAdvice;
  final DateTime tripDate;
  final int smoothnessScore;
  final int speedScore;
  final int contextScore;
  final String contextLabel;
  final int speedingSeconds;
  /// Single-paragraph weighted-issue coaching from `buildTripFeedback`.
  /// Rendered below the sub-scores; complements the short [patternAdvice]
  /// shown in the hero. Empty/null → section is omitted.
  final String? feedback;
  /// Seconds of this trip where the sensor log had a gap while the car
  /// was moving — Doze / battery-throttle data loss. When meaningfully
  /// high, the summary shows an honest "part of this trip wasn't
  /// recorded" note rather than letting a misleading clean score stand.
  /// 0 → no note rendered.
  final double gapSecondsMoving;
  /// Local sqlite row id of this trip. When present, the screen
  /// back-fills the row with a snapshot PNG of the (already rendered,
  /// unmetered) route map + the reverse-geocoded from/to labels, so
  /// the Recent Trips history sheet can show them later at zero
  /// additional API cost. Null → skip persistence (unrecorded trip).
  final int? localTripId;

  const TripSummaryScreen({
    super.key,
    required this.score,
    required this.seconds,
    required this.brakingCount,
    required this.accelerationCount,
    required this.turnCount,
    required this.maxSpeed,
    required this.speedingCount,
    required this.routePoints,
    required this.distanceKm,
    required this.drivingPattern,
    required this.patternAdvice,
    required this.tripDate,
    required this.smoothnessScore,
    required this.speedScore,
    required this.contextScore,
    required this.contextLabel,
    required this.speedingSeconds,
    this.csvPath,
    this.feedback,
    this.gapSecondsMoving = 0,
    this.localTripId,
  });

  @override
  State<TripSummaryScreen> createState() => _TripSummaryScreenState();
}

class _TripSummaryScreenState extends State<TripSummaryScreen>
    with SingleTickerProviderStateMixin {
  // Editorial palette — matches the prototype tokens 1:1. The screen is
  // dark-only by design; we don't read themeNotifier here.
  static const Color _bg = Color(0xFF000000);
  static const Color _surface2 = Color(0xFF1C1C1E); // sheet handle, fills
  static const Color _hairline = Color(0xFF1C1C1E);
  static const Color _text = Color(0xFFF2F2F7);
  static const Color _textSec = Color(0xFF636366);
  static const Color _textMute = Color(0xFF48484A);
  static const Color _saffron = Color(0xFFFF9500);
  static const Color _good = Color(0xFF30D158);
  static const Color _warn = Color(0xFFFF9F0A);
  static const Color _bad = Color(0xFFFF453A);

  // Mount fade-in. The prototype's only motion is a soft entry; the editorial
  // numerals deliberately don't tick.
  late final AnimationController _enter;
  late final Animation<double> _enterFade;

  GoogleMapController? _mapController;
  BitmapDescriptor? _startMarker;
  BitmapDescriptor? _endMarker;

  // Reverse-geocoded labels for the From → To pill. Null while loading or
  // if geocoding wasn't possible; the chip falls back to a time-range
  // string in that case.
  String? _fromLabel;
  String? _toLabel;

  // First name only used for the share message (no greeting in the new layout).
  String _firstName = kDefaultFirstName;

  // Beta-only CSV labelling. Hidden unless `csvPath` is non-null.
  final _nameCtrl = TextEditingController();
  bool _nameSaved = false;
  int? _betaSessionId;

  @override
  void initState() {
    super.initState();
    _enter = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _enterFade = CurvedAnimation(parent: _enter, curve: Curves.easeOutCubic);
    _enter.forward();

    _loadMarkers();
    _loadProfileName();
    _loadBetaSession();
    _resolveEndpointLabels();
  }

  Future<void> _loadProfileName() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _firstName =
          prefs.getString(kUserFirstNamePref) ?? kDefaultFirstName;
    });
  }

  Future<void> _loadBetaSession() async {
    if (widget.csvPath == null) return;
    final rows = await DatabaseHelper.instance.getBetaSessions();
    if (!mounted || rows.isEmpty) return;
    final match = rows.firstWhere(
      (r) => r['file_path'] == widget.csvPath,
      orElse: () => {},
    );
    if (match.isNotEmpty) {
      setState(() => _betaSessionId = match['id'] as int?);
    }
  }

  /// Best-effort reverse geocode of the route's first and last points so
  /// the pinned chip reads "Powai → BKC" rather than coordinates. Skipped
  /// silently when:
  ///   - the route has fewer than 2 points (no endpoints to label)
  ///   - the API key is the gitignored placeholder
  ///   - the network call fails or the API returns nothing
  /// On any failure the chip falls back to the trip's clock range.
  Future<void> _resolveEndpointLabels() async {
    final pts = widget.routePoints;
    if (pts.length < 2) return;
    if (kGoogleMapsRestKey.startsWith('PASTE_KEY_')) return;

    final from = pts.first.position;
    final to = pts.last.position;
    final results = await Future.wait<String?>([
      _shortLabelFor(from),
      _shortLabelFor(to),
    ]);
    if (!mounted) return;
    setState(() {
      _fromLabel = results[0];
      _toLabel = results[1];
    });
    // Persist onto the local trips row so the history sheet can show
    // "From → To" without ever re-geocoding. Best-effort.
    final id = widget.localTripId;
    if (id != null && (results[0] != null || results[1] != null)) {
      DatabaseHelper.instance.updateTripExtras(
        id,
        fromLabel: results[0],
        toLabel: results[1],
      );
    }
  }

  Future<String?> _shortLabelFor(LatLng p) async {
    try {
      final uri = Uri.https(
        'maps.googleapis.com',
        '/maps/api/geocode/json',
        {
          'latlng': '${p.latitude},${p.longitude}',
          'key': kGoogleMapsRestKey,
          'result_type':
              'sublocality|locality|neighborhood|administrative_area_level_2',
        },
      );
      final res = await http
          .get(uri, headers: {'User-Agent': 'DriveIn/1.0'})
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return null;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final results = (json['results'] as List?) ?? const [];
      if (results.isEmpty) return null;

      // Walk through the components of the first result and return the
      // most specific neighbourhood-ish label we can find.
      for (final priority in const [
        'sublocality_level_1',
        'sublocality',
        'neighborhood',
        'locality',
      ]) {
        final label = _firstComponent(results.first, priority);
        if (label != null && label.isNotEmpty) return label;
      }
      // Fallback: the first comma-separated chunk of the formatted address.
      final formatted = results.first['formatted_address'] as String?;
      if (formatted != null) return formatted.split(',').first.trim();
      return null;
    } catch (_) {
      return null;
    }
  }

  String? _firstComponent(Map<String, dynamic> result, String type) {
    final comps = (result['address_components'] as List?) ?? const [];
    for (final raw in comps) {
      final c = raw as Map<String, dynamic>;
      final types = (c['types'] as List?) ?? const [];
      if (types.contains(type)) return c['short_name'] as String?;
    }
    return null;
  }

  Future<void> _loadMarkers() async {
    final start = await _createDotMarker(_saffron);
    final end = await _createDotMarker(_bad);
    if (!mounted) return;
    setState(() {
      _startMarker = start;
      _endMarker = end;
    });
  }

  Future<BitmapDescriptor> _createDotMarker(Color color) async {
    // 12 dp dot, 1.5 dp white stroke, 24 dp halo at 25% opacity — per the
    // README spec. Painted at 4× density so the map rendering stays crisp.
    const double size = 96;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const center = Offset(size / 2, size / 2);
    canvas.drawCircle(
      center,
      size / 2,
      Paint()..color = color.withValues(alpha: 0.25),
    );
    canvas.drawCircle(
      center,
      24,
      Paint()..color = color,
    );
    canvas.drawCircle(
      center,
      24,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6,
    );
    final img = await recorder
        .endRecording()
        .toImage(size.toInt(), size.toInt());
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    return BitmapDescriptor.bytes(bytes!.buffer.asUint8List());
  }

  @override
  void dispose() {
    _enter.dispose();
    _nameCtrl.dispose();
    _mapController?.dispose();
    super.dispose();
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  Color _scoreColor(int s) {
    if (s >= 80) return _good;
    if (s >= 50) return _warn;
    return _bad;
  }

  /// Stricter than overall — sub-scores need 85+ to read "good".
  Color _subColor(int s) {
    if (s >= 85) return _good;
    if (s >= 65) return _warn;
    return _bad;
  }

  String _scoreLabel(int s) {
    if (s >= 90) return t('Excellent Driver');
    if (s >= 80) return t('Good Driver');
    if (s >= 70) return t('Fair Driver');
    if (s >= 50) return t('Cautious Driver');
    return t('Needs Improvement');
  }

  String _insuranceGrade(int s) {
    if (s >= 90) return 'A';
    if (s >= 80) return 'B';
    if (s >= 70) return 'C';
    if (s >= 50) return 'D';
    return 'F';
  }

  String _formatDuration(int seconds) {
    final m = seconds ~/ 60;
    if (m >= 60) {
      final h = m ~/ 60;
      return '${h}h ${m % 60}m';
    }
    final s = seconds % 60;
    return s == 0 ? '${m}m' : '${m}m ${s}s';
  }

  String _formatDateEyebrow(DateTime start) {
    final now = DateTime.now();
    final isToday = start.year == now.year &&
        start.month == now.month &&
        start.day == now.day;
    final yesterday = now.subtract(const Duration(days: 1));
    final isYesterday = start.year == yesterday.year &&
        start.month == yesterday.month &&
        start.day == yesterday.day;
    if (isToday) return t('Today').toUpperCase();
    if (isYesterday) return t('Yesterday').toUpperCase();
    return '${start.day}/${start.month}/${start.year}';
  }

  String _formatClock(DateTime dt) {
    final hr24 = dt.hour;
    final hr = hr24 % 12 == 0 ? 12 : hr24 % 12;
    final mm = dt.minute.toString().padLeft(2, '0');
    final ampm = hr24 < 12 ? 'AM' : 'PM';
    return '$hr:$mm $ampm';
  }

  String _formatTimeRange() {
    final start = widget.tripDate;
    final end = start.add(Duration(seconds: widget.seconds));
    return '${_formatClock(start)} → ${_formatClock(end)}';
  }

  Color _qualityColor(RouteQuality q) {
    switch (q) {
      case RouteQuality.good:
        return _good;
      case RouteQuality.caution:
        return _warn;
      case RouteQuality.bad:
        return _bad;
    }
  }

  Set<Polyline> _buildPolylines() {
    final pts = widget.routePoints;
    if (pts.length < 2) return {};
    final out = <Polyline>{};
    var seg = <LatLng>[pts.first.position];
    var q = pts.first.quality;
    var idx = 0;
    for (var i = 1; i < pts.length; i++) {
      if (pts[i].quality == q) {
        seg.add(pts[i].position);
      } else {
        seg.add(pts[i].position);
        out.add(Polyline(
          polylineId: PolylineId('s$idx'),
          points: List.from(seg),
          color: _qualityColor(q),
          width: 5,
        ));
        idx++;
        seg = [pts[i].position];
        q = pts[i].quality;
      }
    }
    if (seg.length >= 2) {
      out.add(Polyline(
        polylineId: PolylineId('s$idx'),
        points: List.from(seg),
        color: _qualityColor(q),
        width: 5,
      ));
    }
    return out;
  }

  LatLngBounds? _routeBounds() {
    final pts = widget.routePoints;
    if (pts.length < 2) return null;
    var minLat = pts.first.position.latitude, maxLat = minLat;
    var minLng = pts.first.position.longitude, maxLng = minLng;
    for (final p in pts) {
      minLat = min(minLat, p.position.latitude);
      maxLat = max(maxLat, p.position.latitude);
      minLng = min(minLng, p.position.longitude);
      maxLng = max(maxLng, p.position.longitude);
    }
    return LatLngBounds(
      southwest: LatLng(minLat, minLng),
      northeast: LatLng(maxLat, maxLng),
    );
  }

  void _fitRoute() {
    final bounds = _routeBounds();
    if (bounds == null || _mapController == null) return;
    _mapController!.animateCamera(
      CameraUpdate.newLatLngBounds(bounds, 40),
    );
    // Snapshot the rendered route for the history sheet. Native map
    // renders are unmetered, so this is a free static image. Delay
    // covers the camera animation + tile fetch; if tiles are still
    // loading the snapshot just shows partially-loaded base map with
    // the route overlay intact — acceptable for a preview thumbnail.
    Future.delayed(const Duration(milliseconds: 1600), _snapshotRoute);
  }

  Future<void> _snapshotRoute() async {
    final id = widget.localTripId;
    final controller = _mapController;
    if (id == null || controller == null || !mounted) return;
    try {
      final bytes = await controller.takeSnapshot();
      if (bytes == null || bytes.isEmpty) return;
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/route_snap_$id.png');
      await file.writeAsBytes(bytes, flush: true);
      await DatabaseHelper.instance.updateTripExtras(
        id,
        routeSnapshotPath: file.path,
      );
    } catch (e) {
      // Preview is a nice-to-have; never surface a failure.
      debugPrint('route snapshot failed: $e');
    }
  }

  // ── Actions ──────────────────────────────────────────────────────────────

  Future<void> _shareTrip() async {
    final msg = "${_firstName.isEmpty ? 'My' : "$_firstName's"} DriveIn trip\n"
        'Score: ${widget.score}/100 · ${_scoreLabel(widget.score)}\n'
        'Duration: ${_formatDuration(widget.seconds)} | '
        'Distance: ${widget.distanceKm.toStringAsFixed(1)} km\n'
        'Max speed: ${widget.maxSpeed.toStringAsFixed(0)} km/h';
    await Share.share(msg, subject: 'DriveIn Trip Summary');
  }

  void _exportPdf() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(t('PDF export coming soon.'))),
    );
  }

  Future<void> _exportCsv() async {
    final path = widget.csvPath;
    if (path == null) return;
    await Share.shareXFiles(
      [XFile(path)],
      subject: 'DriveIn Trip Data — score ${widget.score}/100',
    );
  }

  Future<void> _saveBetaName() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty || _betaSessionId == null) return;
    await DatabaseHelper.instance
        .updateBetaSessionName(_betaSessionId!, name);
    if (!mounted) return;
    setState(() => _nameSaved = true);
    FocusScope.of(context).unfocus();
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    context.watch<LocaleNotifier>();
    return Scaffold(
      backgroundColor: _bg,
      body: FadeTransition(
        opacity: _enterFade,
        child: Stack(
          children: [
            // Scrollable column: map hero on top, sheet pulled up over it.
            SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                children: [
                  _mapHero(),
                  Transform.translate(
                    offset: const Offset(0, -32),
                    child: _sheet(),
                  ),
                  if (widget.csvPath != null)
                    Transform.translate(
                      offset: const Offset(0, -32),
                      child: _betaBlock(),
                    ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
            // Pinned chrome: back chevron + From → To pill, glassy black blur.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(child: _pinnedChrome()),
            ),
          ],
        ),
      ),
    );
  }

  // ── Pinned chrome ────────────────────────────────────────────────────────

  Widget _pinnedChrome() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _glassPill(
            onTap: () => Navigator.of(context).pop(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.arrow_back_ios_new,
                    color: Colors.white, size: 13),
                const SizedBox(width: 4),
                Text(
                  t('Drive'),
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: Colors.white,
                    letterSpacing: -0.2,
                  ),
                ),
              ],
            ),
          ),
          _glassPill(
            child: Text(
              _fromToLabel(),
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: Colors.white,
                letterSpacing: -0.05,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _fromToLabel() {
    if (_fromLabel != null && _toLabel != null) {
      return '$_fromLabel → $_toLabel';
    }
    // Fall back to the trip's clock range so the pill always carries
    // *some* identity even without geocoding.
    return _formatTimeRange();
  }

  Widget _glassPill({required Widget child, VoidCallback? onTap}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(100),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Material(
          color: const Color(0x8C000000), // rgba(0,0,0,0.55)
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  // ── Map hero ─────────────────────────────────────────────────────────────

  Widget _mapHero() {
    final hasRoute = widget.routePoints.length >= 2;
    final start =
        hasRoute ? widget.routePoints.first.position : const LatLng(0, 0);
    return SizedBox(
      height: 460,
      child: Stack(
        children: [
          Positioned.fill(
            child: hasRoute
                ? GoogleMap(
                    initialCameraPosition:
                        CameraPosition(target: start, zoom: 14),
                    style: activeMapStyle,
                    // Static recap — no gestures. Camera fits the route on load.
                    zoomGesturesEnabled: false,
                    scrollGesturesEnabled: false,
                    rotateGesturesEnabled: false,
                    tiltGesturesEnabled: false,
                    myLocationButtonEnabled: false,
                    zoomControlsEnabled: false,
                    compassEnabled: false,
                    mapToolbarEnabled: false,
                    polylines: _buildPolylines(),
                    markers: {
                      if (_startMarker != null)
                        Marker(
                          markerId: const MarkerId('start'),
                          position: start,
                          icon: _startMarker!,
                          anchor: const Offset(0.5, 0.5),
                        ),
                      if (_endMarker != null)
                        Marker(
                          markerId: const MarkerId('end'),
                          position: widget.routePoints.last.position,
                          icon: _endMarker!,
                          anchor: const Offset(0.5, 0.5),
                        ),
                    },
                    onMapCreated: (c) {
                      _mapController = c;
                      Future.delayed(
                        const Duration(milliseconds: 300),
                        _fitRoute,
                      );
                    },
                  )
                : Container(
                    color: const Color(0xFF0A1A2A),
                    alignment: Alignment.center,
                    child: Text(
                      t('No route recorded'),
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: _textMute,
                      ),
                    ),
                  ),
          ),
          // Bottom fade — transparent → black across the last 100 dp so the
          // sheet's rounded corners sit on map pixels, not a hard seam.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 100,
            child: IgnorePointer(
              child: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), _bg],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Sheet ────────────────────────────────────────────────────────────────

  Widget _sheet() {
    return Container(
      decoration: const BoxDecoration(
        color: _bg,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(28),
          topRight: Radius.circular(28),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(0, 14, 0, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sheet handle
          Center(
            child: Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: _surface2,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          _hero(),
          _gapHonestyNote(),
          _metricStrip(),
          _subScores(),
          _coachingParagraph(),
          // "Trip applied to profile" implies an insurer integration
          // that doesn't exist yet — pilot-hidden with the rest of the
          // Insurance surface.
          if (!kPilotMode) _insuranceRow(),
          _actions(),
        ],
      ),
    );
  }

  // ── Editorial hero score ────────────────────────────────────────────────

  Widget _hero() {
    final color = _scoreColor(widget.score);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 36),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${_formatDateEyebrow(widget.tripDate)} · ${t('TRIP SCORE')}',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: _textMute,
              letterSpacing: 1.32, // 11 × 0.12 em
            ),
          ),
          const SizedBox(height: 10),
          // 144 px, weight 200, -0.07 em letter-spacing, 0.85 line-height.
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${widget.score}',
                style: GoogleFonts.inter(
                  fontSize: 144,
                  fontWeight: FontWeight.w200,
                  color: color,
                  letterSpacing: -10.08, // 144 × -0.07 em
                  height: 0.85,
                ),
              ),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  '/ 100',
                  style: GoogleFonts.inter(
                    fontSize: 28,
                    fontWeight: FontWeight.w200,
                    color: _textMute,
                    letterSpacing: -1.12, // 28 × -0.04 em
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 280),
            child: RichText(
              text: TextSpan(
                style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w400,
                  color: _text,
                  letterSpacing: -0.5,
                  height: 1.3,
                ),
                children: [
                  TextSpan(text: '${_scoreLabel(widget.score)}.\n'),
                  TextSpan(
                    text: widget.patternAdvice.isEmpty
                        ? t('Excellent control. Keep it up.')
                        : widget.patternAdvice,
                    style: const TextStyle(color: _textSec),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Hairline metric strip ────────────────────────────────────────────────

  Widget _metricStrip() {
    return Container(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: _hairline, width: 0.5),
          bottom: BorderSide(color: _hairline, width: 0.5),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _metric(t('DURATION'), _formatDuration(widget.seconds)),
          _metric(t('DISTANCE'), '${widget.distanceKm.toStringAsFixed(1)} km'),
          _metric(t('MAX'), '${widget.maxSpeed.round()} km/h'),
        ],
      ),
    );
  }

  Widget _metric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: _textMute,
            letterSpacing: 0.8, // 10 × 0.08 em
          ),
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: 18,
            fontWeight: FontWeight.w500,
            color: _text,
            letterSpacing: -0.45, // 18 × -0.025 em
          ),
        ),
      ],
    );
  }

  // ── Sub-scores ───────────────────────────────────────────────────────────

  Widget _subScores() {
    // The trailing line on Context only adds value when the engine sets a
    // non-default label. "Normal" carries no information, so we suppress
    // it. Result format: "Night Drive", or null when normal. (Rush Hour
    // was muted in TripEngine 2026-05-28; see comment there.)
    final ctxTrailing = widget.contextLabel == 'Normal' || widget.contextLabel.isEmpty
        ? null
        : widget.contextLabel;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
      child: Column(
        children: [
          _subRow(t('Smoothness'), widget.smoothnessScore),
          _subRow(t('Speed management'), widget.speedScore),
          _subRow(t('Context'), widget.contextScore,
              trailing: ctxTrailing, isLast: true),
        ],
      ),
    );
  }

  // ── Gap-honesty note ─────────────────────────────────────────────────────
  /// When the sensor log had a meaningful moving-gap (Doze / battery
  /// throttle ate part of the trip), say so plainly instead of letting
  /// a misleadingly-clean score stand. Threshold: 60 s of moving-gap —
  /// below that is normal GPS jitter / brief stalls and not worth
  /// alarming the driver. Sits right under the hero score so it's the
  /// first thing read after the number it qualifies.
  Widget _gapHonestyNote() {
    if (widget.gapSecondsMoving < 60) return const SizedBox.shrink();
    final mins = (widget.gapSecondsMoving / 60).round();
    final amber = const Color(0xFFFF9F0A);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: amber.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: amber.withValues(alpha: 0.35), width: 0.5),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.warning_amber_rounded, color: amber, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('Part of this trip wasn\'t recorded'),
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFEEEEEE),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${t('Your phone paused DriveIn for about')} $mins ${mins == 1 ? t('minute') : t('minutes')} ${t('mid-trip — this score may be incomplete. Check your battery settings.')}',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: const Color(0xFF8E8E93),
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Coaching paragraph ───────────────────────────────────────────────────
  /// Single weighted-issue paragraph from `buildTripFeedback`. Sits
  /// between the sub-scores and the insurance row — complements the
  /// short [patternAdvice] in the hero by spelling out the dominant
  /// issue. Omitted when the engine didn't produce one (legacy callers,
  /// or when the trip was empty).
  Widget _coachingParagraph() {
    final fb = widget.feedback;
    if (fb == null || fb.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: _hairline, width: 0.5)),
        ),
        padding: const EdgeInsets.only(top: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('COACH'),
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w500,
                color: _textMute,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              fb,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: _textSec,
                height: 1.55,
                letterSpacing: -0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _subRow(String name, int value,
      {String? trailing, bool isLast = false}) {
    final color = _subColor(value);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: isLast
              ? BorderSide.none
              : const BorderSide(color: _hairline, width: 0.5),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w400,
                    color: _text,
                    letterSpacing: -0.32, // 16 × -0.02 em
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    trailing,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: _textMute,
                      letterSpacing: -0.06,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$value',
                style: GoogleFonts.inter(
                  fontSize: 28,
                  fontWeight: FontWeight.w200,
                  color: color,
                  letterSpacing: -1.12, // 28 × -0.04 em
                  height: 1.0,
                  fontFeatures: const [
                    ui.FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '/100',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: _textMute,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Insurance row ────────────────────────────────────────────────────────

  Widget _insuranceRow() {
    return Container(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: _hairline, width: 0.5)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t('INSURANCE'),
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: _textMute,
                    letterSpacing: 0.88, // 11 × 0.08 em
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  t('Trip applied to profile'),
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: _textSec,
                    letterSpacing: -0.065,
                  ),
                ),
              ],
            ),
          ),
          Text(
            _insuranceGrade(widget.score),
            style: GoogleFonts.inter(
              fontSize: 36,
              fontWeight: FontWeight.w200,
              color: _saffron,
              letterSpacing: -1.44, // 36 × -0.04 em
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  // ── Actions ──────────────────────────────────────────────────────────────

  Widget _actions() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 0),
      child: Column(
        children: [
          // Primary CTA: white pill, black text. Just one call to action —
          // the prototype collapsed the older Share / Export / New trip
          // stack into one CTA + tertiary text links underneath.
          _primaryCta(t('New trip'), () => Navigator.of(context).pop()),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _tertiary(t('Share trip'), _shareTrip),
              // Export PDF only shows a "coming soon" snackbar —
              // pilot-hidden until real PDF export exists.
              if (!kPilotMode) _tertiary(t('Export PDF'), _exportPdf),
              _tertiary(
                t('View history'),
                () => Navigator.of(context).popUntil((r) => r.isFirst),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _primaryCta(String label, VoidCallback onTap) {
    return Material(
      color: _text,
      borderRadius: BorderRadius.circular(100),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(100),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Center(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: _bg,
                letterSpacing: -0.4, // 16 × -0.025 em
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tertiary(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: _textSec,
            letterSpacing: -0.065,
          ),
        ),
      ),
    );
  }

  // ── Beta-only block (CSV labelling + share) ──────────────────────────────
  // Sits below the actions — only present when csvPath != null.

  Widget _betaBlock() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 0),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: _hairline,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: _surface2, width: 0.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              t('Beta Data'),
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: _textMute,
                letterSpacing: 0.88,
              ),
            ),
            const SizedBox(height: 16),
            if (_nameSaved)
              Text(
                localeNotifier.isHindi
                    ? 'सत्र "${_nameCtrl.text.trim()}" के रूप में सहेजा गया।'
                    : 'Session saved as "${_nameCtrl.text.trim()}".',
                style: GoogleFonts.inter(fontSize: 13, color: _textSec),
              )
            else
              TextField(
                controller: _nameCtrl,
                style: GoogleFonts.inter(fontSize: 14, color: _text),
                cursorColor: _saffron,
                decoration: InputDecoration(
                  hintText: t('Label this session…'),
                  hintStyle: GoogleFonts.inter(
                    fontSize: 14,
                    color: _textMute,
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.black,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _tertiary(_nameSaved ? t('Saved') : t('Save Name'),
                    _nameSaved ? () {} : _saveBetaName),
                _tertiary(t('Share CSV'), _exportCsv),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
