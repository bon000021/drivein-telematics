// HomeScreen — the dashboard tab. Composes the lifetime score ring, stats
// row, primary/secondary actions, last-trip card and community snapshot.
//
// Navigation between tabs is delegated to the parent shell via the
// `onNavigateTab` callback instead of `findAncestorStateOfType`, so this
// screen stays decoupled from MainShell and can be unit-rendered in tests.

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/db.dart';
import '../core/flags.dart';
import '../core/menu_button.dart';
import '../core/prefs.dart';
import '../core/theme.dart';
import '../flows/add_vehicle.dart';
import '../intelligence/trends.dart';
import 'progress_pill.dart';

class HomeScreen extends StatefulWidget {
  /// Called with a tab index when Home wants to switch the shell's current
  /// tab (e.g. Start Trip → Drive, Report Hazard → Community). Nullable so
  /// the widget can still be constructed standalone (tests, previews).
  final ValueChanged<int>? onNavigateTab;
  final VoidCallback? onMenuTap;
  const HomeScreen({super.key, this.onNavigateTab, this.onMenuTap});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  Map<String, dynamic> _stats = {};
  Map<String, dynamic>? _lastTrip;
  WeeklyProgress? _weekly;
  bool _loaded = false;
  bool _vehicleVerified = false;
  bool _weeklyHidden = false;
  // Upload-health banner state. `_fleetIdSet` false → trips silently
  // drop (the failure that lost 2 trips on 2026-06-04). `_pendingCount`
  // > 0 → trips queued but not yet uploaded. Both surfaced so the
  // driver never has to wonder whether their data is making it out.
  bool _fleetIdSet = true;
  int _pendingCount = 0;
  // Consecutive safe trips (score >= 80) ending at the latest trip.
  // Rendered as a motivational chip when >= 2.
  int _safeStreak = 0;
  // First name from the registration screen / Profile → Edit Name.
  // Empty when never set — the greeting then omits the name entirely
  // ("Good morning", not "Good morning, X").
  String _firstName = '';
  late AnimationController _ringCtrl;
  late Animation<double> _ringAnim;

  @override
  void initState() {
    super.initState();
    _ringCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1400));
    _ringAnim =
        CurvedAnimation(parent: _ringCtrl, curve: Curves.easeOutCubic);
    _loadData();
    _loadVehicleState();
  }

  @override
  void dispose() {
    _ringCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final stats = await DatabaseHelper.instance.getStats();
    // Fetch enough trips to cover the 14-day window the weekly card needs.
    // Anything older is ignored by computeWeekly().
    final trips = await DatabaseHelper.instance.getTrips(limit: 50);
    if (!mounted) return;
    // Safe-driving streak from the (newest-first) trip list — pure,
    // no extra query. Surfaced as a chip when >= 2 so a single good
    // trip doesn't render a noisy "1 in a row".
    final streak = computeSafeStreak(
      trips.map((r) => TripSummary.fromRow(r)).toList(growable: false),
    );
    setState(() {
      _stats = stats;
      _lastTrip = trips.isNotEmpty ? trips.first : null;
      _weekly = computeWeekly(trips);
      _safeStreak = streak;
      _loaded = true;
    });
    _ringCtrl.forward(from: 0);
  }

  Future<void> _loadVehicleState() async {
    final prefs = await SharedPreferences.getInstance();
    final fleetId = prefs.getString(kFleetIdPref);
    final pending = await DatabaseHelper.instance.getPendingUploadCount();
    if (!mounted) return;
    setState(() {
      _vehicleVerified = prefs.getBool(kVehicleVerifiedPref) ?? false;
      _weeklyHidden = prefs.getBool(kHideWeeklyProgressPref) ?? false;
      _fleetIdSet = fleetId != null && fleetId.isNotEmpty;
      _pendingCount = pending;
      _firstName =
          (prefs.getString(kUserFirstNamePref) ?? kDefaultFirstName).trim();
    });
  }

  /// Gate the weekly pill on:
  ///   1. user hasn't dismissed it via long-press / Settings
  ///   2. ≥ kProgressPillMinTrips lifetime trips, so the chart has data
  ///      worth rendering (a 1- or 2-point line looks broken)
  bool get _showWeeklyPill {
    if (_weeklyHidden) return false;
    final count = _stats['count'] as int? ?? 0;
    return count >= kProgressPillMinTrips;
  }

  Future<void> _hideWeeklyPill() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kHideWeeklyProgressPref, true);
    if (!mounted) return;
    setState(() => _weeklyHidden = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: cardBg,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        content: Text(
          t('Hidden — re-enable in Settings.'),
          style: TextStyle(color: primaryText),
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _handleAddVehicle() async {
    final added = await showAddVehicleFlow(context);
    if (added) _loadVehicleState();
  }

  /// Upload-health banner. Three states, in priority order:
  ///   1. fleet_id missing → red "trips won't save" warning (this is
  ///      data loss in progress — the highest-severity state).
  ///   2. queued uploads pending → amber "N trips waiting to upload"
  ///      (transient; clears when connectivity returns).
  ///   3. all good → nothing rendered.
  /// Returns null when there's nothing to say, so the caller can skip
  /// it without reserving layout space.
  Widget? _uploadHealthBanner() {
    if (!_fleetIdSet) {
      return _healthBanner(
        color: const Color(0xFFFF453A),
        icon: Icons.cloud_off_rounded,
        text: t('Your trips aren\'t being saved — enter your fleet code.'),
        // Tapping routes to the join screen via the same overlay the
        // app shows on launch; simplest is to point the user at it.
        // We surface it through the menu for now (no direct nav hook
        // here), so the banner is informational + unmissable.
      );
    }
    if (_pendingCount > 0) {
      return _healthBanner(
        color: const Color(0xFFFF9F0A),
        icon: Icons.cloud_sync_rounded,
        text: _pendingCount == 1
            ? t('1 trip waiting to upload — will send when you\'re online.')
            : '$_pendingCount ${t('trips waiting to upload — will send when you\'re online.')}',
      );
    }
    return null;
  }

  Widget _healthBanner({
    required Color color,
    required IconData icon,
    required String text,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border.all(color: color.withValues(alpha: 0.35), width: 0.5),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: GoogleFonts.inter(
                color: const Color(0xFFF2F2F7),
                fontSize: 13,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.1,
                height: 1.3,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Motivational "N safe drives in a row" chip. Green flame; only
  /// rendered for streak >= 2 (gated by the caller). Cheap dopamine
  /// that nudges drivers to protect the run.
  Widget _streakChip(int streak) {
    const green = Color(0xFF30D158);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: green.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: green.withValues(alpha: 0.3), width: 0.5),
      ),
      child: Row(
        children: [
          const Icon(Icons.local_fire_department_rounded,
              color: green, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '$streak ${t('safe drives in a row — keep it going!')}',
              style: GoogleFonts.inter(
                color: const Color(0xFFF2F2F7),
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unverifiedVehicleBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
      decoration: BoxDecoration(
        color: const Color(0xFFFF9500).withValues(alpha: 0.1),
        border: Border.all(
          color: const Color(0xFFFF9500).withValues(alpha: 0.35),
          width: 0.5,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFFF9500).withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.directions_car_rounded,
                color: Color(0xFFFF9500), size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              t('Add your vehicle to get a verified score'),
              style: GoogleFonts.inter(
                color: const Color(0xFFF2F2F7),
                fontSize: 13,
                fontWeight: FontWeight.w500,
                letterSpacing: -0.1,
                height: 1.3,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Material(
            color: const Color(0xFFFF9500),
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              onTap: _handleAddVehicle,
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 8),
                child: Text(
                  t('Add Now'),
                  style: GoogleFonts.inter(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.1,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String get _greeting {
    final h = DateTime.now().hour;
    final base = h < 12
        ? t('Good morning')
        : h < 17
            ? t('Good afternoon')
            : t('Good evening');
    // No name registered → greet without one. Never show a placeholder.
    return _firstName.isEmpty ? base : '$base, $_firstName';
  }

  String _fmtDist(double km) => km >= 1000
      ? '${(km / 1000).toStringAsFixed(1)}k km'
      : '${km.toStringAsFixed(0)} km';

  String _fmtHours(int secs) {
    final h = secs ~/ 3600;
    final m = (secs % 3600) ~/ 60;
    if (h == 0) return '${m}m';
    return '${h}h ${m}m';
  }

  Color _scoreColor(int s) {
    if (s >= 90) return const Color(0xFF30D158);
    if (s >= 70) return accentBlue;
    if (s >= 50) return const Color(0xFFFF9F0A);
    return const Color(0xFFFF453A);
  }

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    context.watch<LocaleNotifier>();
    final avgScore  = _stats['avgScore']    as int?    ?? 0;
    final count     = _stats['count']       as int?    ?? 0;
    final distKm    = _stats['totalDistKm'] as double? ?? 0.0;
    final totalSecs = _stats['totalSecs']   as int?    ?? 0;

    return Scaffold(
      backgroundColor: appBg,
      body: SafeArea(
        child: Stack(children: [
          RefreshIndicator(
          color: accentBlue,
          backgroundColor: cardBg,
          onRefresh: () async {
            await _loadData();
            await _loadVehicleState();
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [

                // ── Header ──────────────────────────────────────────────────
                // Top padding leaves room for the hamburger menu overlay.
                const SizedBox(height: 56),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        driveInLogo(fontSize: 36),
                        const SizedBox(height: 4),
                        Text(_greeting,
                            style: TextStyle(
                                color: primaryText, fontSize: 22,
                                fontWeight: FontWeight.w700)),
                      ],
                    ),
                    GestureDetector(
                      // 5 = Profile. Was 4 (Insurance placeholder) — same
                      // misroute as the old View History button.
                      onTap: () => widget.onNavigateTab?.call(5),
                      child: Container(
                        width: 42, height: 42,
                        decoration: BoxDecoration(
                          color: cardBg,
                          shape: BoxShape.circle,
                          border: Border.all(color: card2Bg),
                        ),
                        child: Icon(Icons.person_rounded,
                            color: labelText, size: 20),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                ?_uploadHealthBanner(),

                if (!kPilotMode && !_vehicleVerified)
                  _unverifiedVehicleBanner(),

                // ── Score ring ───────────────────────────────────────────────
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 32),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(children: [
                    Text(t('LIFETIME AVERAGE'),
                        style: TextStyle(
                            color: labelText, fontSize: 11,
                            letterSpacing: 1.4, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 24),
                    _loaded
                        ? AnimatedBuilder(
                            animation: _ringAnim,
                            builder: (ctx, _) => _ScoreRing(
                              score: avgScore,
                              progress: _ringAnim.value,
                              color: _scoreColor(avgScore),
                            ),
                          )
                        : const _SkeletonCircle(size: 140),
                    const SizedBox(height: 16),
                    _loaded
                        ? Text(
                            count == 0
                                ? t('No trips yet')
                                : avgScore >= 90
                                    ? t('Excellent Driver')
                                    : avgScore >= 70
                                        ? t('Good Driver')
                                        : avgScore >= 50
                                            ? t('Needs Improvement')
                                            : t('Drive Safer'),
                            style: TextStyle(
                                color: count == 0
                                    ? labelText
                                    : _scoreColor(avgScore),
                                fontSize: 14,
                                fontWeight: FontWeight.w600),
                          )
                        : const _SkeletonBox(width: 120, height: 14),
                  ]),
                ),
                const SizedBox(height: 12),

                // ── Safe-streak chip ─────────────────────────────────────────
                if (_loaded && _safeStreak >= 2) ...[
                  _streakChip(_safeStreak),
                  const SizedBox(height: 12),
                ],

                // ── Weekly progress pill ─────────────────────────────────────
                // Hidden until we have meaningful data (3+ lifetime trips —
                // a single-point sparkline doesn't earn the real estate) and
                // until the user hasn't opted out via long-press / Settings.
                if (_loaded && _weekly != null && _showWeeklyPill) ...[
                  WeeklyProgressCard(
                    data: _weekly!,
                    onTap: () =>
                        showWeeklyProgressSheet(context, _weekly!),
                    onHide: _hideWeeklyPill,
                  ),
                  const SizedBox(height: 14),
                ],

                // ── Stats row ────────────────────────────────────────────────
                Row(children: [
                  _StatPill(
                    loaded: _loaded,
                    icon: Icons.route_rounded,
                    label: t('Trips'),
                    value: '$count',
                  ),
                  const SizedBox(width: 10),
                  _StatPill(
                    loaded: _loaded,
                    icon: Icons.straighten_rounded,
                    label: t('Distance'),
                    value: _fmtDist(distKm),
                  ),
                  const SizedBox(width: 10),
                  _StatPill(
                    loaded: _loaded,
                    icon: Icons.schedule_rounded,
                    label: t('Time'),
                    value: _fmtHours(totalSecs),
                  ),
                ]),
                const SizedBox(height: 28),

                // ── Primary action ───────────────────────────────────────────
                // Smaller outlined pill — the saffron fill was visually
                // dominant; making this a thin saffron-bordered chip keeps
                // it as the primary CTA without competing with the score.
                Center(
                  child: OutlinedButton.icon(
                    onPressed: () => widget.onNavigateTab?.call(1),
                    icon: const Icon(Icons.navigation_rounded,
                        size: 16, color: brandSaffron),
                    label: Text(
                      t('Start Trip'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: brandSaffron,
                        letterSpacing: 0.2,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: brandSaffron.withValues(alpha: 0.55),
                        width: 1.2,
                      ),
                      backgroundColor: brandSaffron.withValues(alpha: 0.06),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 11),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999)),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // ── Secondary actions ────────────────────────────────────────
                // Pilot mode: Report Hazard leads to the (hidden)
                // Community placeholder, so only View History shows —
                // and it now correctly targets Profile (5), where trip
                // history lives; it previously misrouted to Insurance.
                Row(children: [
                  if (!kPilotMode) ...[
                    Expanded(
                      child: _SecondaryButton(
                        icon: Icons.warning_amber_rounded,
                        label: t('Report Hazard'),
                        onTap: () => widget.onNavigateTab?.call(3),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: _SecondaryButton(
                      icon: Icons.history_rounded,
                      label: t('View History'),
                      onTap: () => widget.onNavigateTab?.call(5),
                    ),
                  ),
                ]),
                const SizedBox(height: 32),

                // ── Recent trip ──────────────────────────────────────────────
                _SectionLabel(title: t('LAST TRIP')),
                const SizedBox(height: 12),
                _loaded
                    ? (_lastTrip != null
                        ? _RecentTripCard(trip: _lastTrip!)
                        : _EmptyCard(
                            icon: Icons.directions_car_outlined,
                            message: t(
                                'Complete your first trip to see stats here.'),
                          ))
                    : const _SkeletonBox(width: double.infinity, height: 116),
                const SizedBox(height: 28),

                // ── Community snapshot (hidden in pilot) ─────────────────────
                if (!kPilotMode) ...[
                  _SectionLabel(title: t('COMMUNITY ACTIVITY')),
                  const SizedBox(height: 12),
                  _CommunitySnapshotCard(
                    onTap: () => widget.onNavigateTab?.call(3),
                  ),
                  const SizedBox(height: 16),
                ],
              ],
            ),
          ),
          ),
          Positioned(top: 12, left: 12, child: MenuFab(onTap: widget.onMenuTap)),
        ]),
      ),
    );
  }
}

// ── Score ring ────────────────────────────────────────────────────────────────

class _ScoreRing extends StatelessWidget {
  final int score;
  final double progress;
  final Color color;
  const _ScoreRing(
      {required this.score, required this.progress, required this.color});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return CustomPaint(
      size: const Size(140, 140),
      painter: _RingPainter(progress: (score / 100.0) * progress, color: color),
      child: SizedBox(
        width: 140, height: 140,
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              score == 0 ? '—' : '$score',
              style: TextStyle(
                  color: primaryText, fontSize: 44,
                  fontWeight: FontWeight.w700, height: 1.0),
            ),
            Text('/100',
                style: TextStyle(color: labelText, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  final double progress;
  final Color color;
  const _RingPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(10, 10, size.width - 20, size.height - 20);
    canvas.drawArc(rect, -pi / 2, 2 * pi, false,
        Paint()
          ..color = card2Bg
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..strokeCap = StrokeCap.round);
    if (progress > 0) {
      canvas.drawArc(rect, -pi / 2, 2 * pi * progress, false,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 10
            ..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.progress != progress;
}

// ── Dashboard helper widgets ──────────────────────────────────────────────────

class _StatPill extends StatelessWidget {
  final bool loaded;
  final IconData icon;
  final String label;
  final String value;
  const _StatPill(
      {required this.loaded,
      required this.icon,
      required this.label,
      required this.value});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        decoration: BoxDecoration(
            color: cardBg, borderRadius: BorderRadius.circular(16)),
        child: loaded
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(icon, color: accentBlue, size: 18),
                  const SizedBox(height: 10),
                  Text(value,
                      style: TextStyle(
                          color: primaryText,
                          fontSize: 17,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 3),
                  Text(label,
                      style:
                          TextStyle(color: labelText, fontSize: 11)),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _SkeletonBox(width: 18, height: 18),
                  const SizedBox(height: 10),
                  const _SkeletonBox(width: 40, height: 16),
                  const SizedBox(height: 5),
                  const _SkeletonBox(width: 28, height: 10),
                ],
              ),
      ),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  const _SecondaryButton(
      {required this.icon, required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 17),
      label: Text(label,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
      style: OutlinedButton.styleFrom(
        foregroundColor: primaryText,
        side: BorderSide(color: card2Bg),
        padding: const EdgeInsets.symmetric(vertical: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String title;
  const _SectionLabel({required this.title});
  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Text(title,
        style: TextStyle(
            color: labelText,
            fontSize: 11,
            letterSpacing: 1.4,
            fontWeight: FontWeight.w600));
  }
}

class _RecentTripCard extends StatelessWidget {
  final Map<String, dynamic> trip;
  const _RecentTripCard({required this.trip});


  String _fmtDate(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return '—';
    final diff = DateTime.now().difference(d);
    if (diff.inDays == 0) return t('Today');
    if (diff.inDays == 1) return t('Yesterday');
    return '${diff.inDays}d ago';
  }

  String _fmtDuration(int secs) {
    final m = secs ~/ 60;
    final h = m ~/ 60;
    if (h > 0) return '${h}h ${m % 60}m';
    return '${m}m';
  }

  Color _scoreColor(int s) {
    if (s >= 90) return const Color(0xFF30D158);
    if (s >= 70) return accentBlue;
    if (s >= 50) return const Color(0xFFFF9F0A);
    return const Color(0xFFFF453A);
  }

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    context.watch<LocaleNotifier>();
    final score   = trip['score']        as int?    ?? 0;
    final secs    = trip['seconds']      as int?    ?? 0;
    final dist    = trip['distance_km']  as double? ?? 0.0;
    final date    = trip['date']         as String? ?? '';
    final braking = trip['harsh_braking'] as int?   ?? 0;
    final accel   = trip['harsh_accel']  as int?    ?? 0;
    final turns   = trip['sharp_turns']  as int?    ?? 0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          color: cardBg, borderRadius: BorderRadius.circular(20)),
      child: Row(children: [
        Container(
          width: 56, height: 56,
          decoration: BoxDecoration(
            color: _scoreColor(score).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Center(
            child: Text('$score',
                style: TextStyle(
                    color: _scoreColor(score),
                    fontSize: 20,
                    fontWeight: FontWeight.w800)),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Text(_fmtDate(date),
                      style: TextStyle(
                          color: primaryText,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Text('${dist.toStringAsFixed(1)} km',
                      style: TextStyle(
                          color: labelText, fontSize: 13)),
                ]),
                const SizedBox(height: 6),
                Text(_fmtDuration(secs),
                    style: TextStyle(
                        color: labelText, fontSize: 12)),
                const SizedBox(height: 8),
                Row(children: [
                  _EventChip(
                      icon: Icons.arrow_downward_rounded,
                      count: braking,
                      color: const Color(0xFFFF453A)),
                  const SizedBox(width: 6),
                  _EventChip(
                      icon: Icons.arrow_upward_rounded,
                      count: accel,
                      color: const Color(0xFFFF9F0A)),
                  const SizedBox(width: 6),
                  _EventChip(
                      icon: Icons.turn_right_rounded,
                      count: turns,
                      color: const Color(0xFF64D2FF)),
                ]),
              ]),
        ),
      ]),
    );
  }
}

class _EventChip extends StatelessWidget {
  final IconData icon;
  final int count;
  final Color color;
  const _EventChip(
      {required this.icon, required this.count, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 11, color: color),
        const SizedBox(width: 3),
        Text('$count',
            style: TextStyle(
                color: color, fontSize: 11, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class _CommunitySnapshotCard extends StatelessWidget {
  final VoidCallback? onTap;
  const _CommunitySnapshotCard({this.onTap});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    context.watch<LocaleNotifier>();
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
            color: cardBg, borderRadius: BorderRadius.circular(20)),
        child: Row(children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(
              color: const Color(0xFFFF9F0A).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.warning_amber_rounded,
                color: Color(0xFFFF9F0A), size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('Hazard Reports Near You'),
                    style: TextStyle(
                        color: primaryText,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(t('Tap to view community hazard map'),
                    style: TextStyle(color: labelText, fontSize: 12)),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: labelText, size: 20),
        ]),
      ),
    );
  }
}

class _EmptyCard extends StatelessWidget {
  final IconData icon;
  final String message;
  const _EmptyCard({required this.icon, required this.message});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 32),
      decoration: BoxDecoration(
          color: cardBg, borderRadius: BorderRadius.circular(20)),
      child: Column(children: [
        Icon(icon, color: labelText, size: 32),
        const SizedBox(height: 10),
        Text(message,
            textAlign: TextAlign.center,
            style: TextStyle(color: labelText, fontSize: 13)),
      ]),
    );
  }
}

class _SkeletonBox extends StatelessWidget {
  final double width;
  final double height;
  const _SkeletonBox({required this.width, required this.height});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Container(
      width: width == double.infinity ? null : width,
      height: height,
      decoration: BoxDecoration(
          color: card2Bg, borderRadius: BorderRadius.circular(8)),
    );
  }
}

class _SkeletonCircle extends StatelessWidget {
  final double size;
  const _SkeletonCircle({required this.size});

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Container(
      width: size, height: size,
      decoration: BoxDecoration(color: card2Bg, shape: BoxShape.circle),
    );
  }
}
