// AccountScreen — the Profile tab. Shows avatar + editable name, lifetime
// stats grid, recent trips, vehicle/verification rows, preference toggles
// (including the future WhatsApp Business post-trip summary flag), and
// entry points to Settings and BetaTestingScreen.
//
// All heavy work (trip load, prefs, vehicle flow) delegates to existing
// shared modules; this file is pure presentation + a thin state layer.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/db.dart';
import '../core/flags.dart';
import '../core/menu_button.dart';
import '../core/prefs.dart';
import '../core/theme.dart';
import '../flows/add_vehicle.dart';
import '../intelligence/trends.dart';
import '../services/permissions/native_permission_settings.dart';
import 'beta_testing_screen.dart';
import 'settings_screen.dart';

class AccountScreen extends StatefulWidget {
  final VoidCallback? onMenuTap;
  const AccountScreen({super.key, this.onMenuTap});
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  Map<String, dynamic> _stats = {};
  // Loads up to 30 trips (the on-screen "Recent Trips" list slices the
  // first 5 at render time). The wider window feeds the insights
  // computation in [_loadData] — 30 trips is roughly a month of typical
  // driving, enough for trend/anomaly stats without unbounded memory.
  List<Map<String, dynamic>> _trips = [];
  List<CoachingInsight> _insights = const [];
  bool _loaded = false;
  bool _whatsappSummaries = false;

  // Preference key — read by the future WhatsApp Business API integration to
  // decide whether to send a post-trip summary to this user.
  static const _kWhatsappSummariesPref = 'whatsapp_trip_summaries';

  String? _vehicleType;
  String? _vehicleReg;
  bool _vehicleVerified = false;

  // Dev tools (Beta Testing screen) are hidden on Play-installed
  // builds — the screen exposes fleet-id override / queue flush / raw
  // CSV export. Sideloaded and debug builds keep them. Defaults false
  // so a Play build never flashes the tile while the check resolves.
  bool _showDevTools = false;

  @override
  void initState() {
    super.initState();
    _loadData();
    _loadPrefs();
    NativePermissionSettings.installerSource().then((src) {
      if (!mounted) return;
      setState(() => _showDevTools = src != 'play');
    });
  }

  String _firstName = kDefaultFirstName;
  String _lastName = kDefaultLastName;

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _whatsappSummaries = prefs.getBool(_kWhatsappSummariesPref) ?? false;
        _vehicleType = prefs.getString(kVehicleTypePref);
        _vehicleReg = prefs.getString(kVehicleRegPref);
        _vehicleVerified = prefs.getBool(kVehicleVerifiedPref) ?? false;
        _firstName = prefs.getString(kUserFirstNamePref) ?? kDefaultFirstName;
        _lastName = prefs.getString(kUserLastNamePref) ?? kDefaultLastName;
      });
    }
  }

  Future<void> _editName() async {
    final firstCtrl = TextEditingController(text: _firstName);
    final lastCtrl = TextEditingController(text: _lastName);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardBg,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 24, right: 24, top: 24,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t('Edit Name'),
                  style: TextStyle(color: primaryText, fontSize: 20,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 16),
              TextField(
                controller: firstCtrl,
                style: TextStyle(color: primaryText),
                decoration: InputDecoration(
                  labelText: 'First name',
                  labelStyle: TextStyle(color: labelText),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: lastCtrl,
                style: TextStyle(color: primaryText),
                decoration: InputDecoration(
                  labelText: 'Last name',
                  labelStyle: TextStyle(color: labelText),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: accentBlue,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(t('Save'),
                      style: const TextStyle(color: Colors.white,
                          fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (saved == true) {
      final first = firstCtrl.text.trim();
      final last = lastCtrl.text.trim();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          kUserFirstNamePref, first.isEmpty ? kDefaultFirstName : first);
      await prefs.setString(
          kUserLastNamePref, last.isEmpty ? kDefaultLastName : last);
      if (mounted) _loadPrefs();
    }
    firstCtrl.dispose();
    lastCtrl.dispose();
  }

  Future<void> _openVehicleFlow() async {
    final added = await showAddVehicleFlow(context);
    if (added && mounted) {
      _loadPrefs();
    }
  }

  Future<void> _setWhatsappSummaries(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kWhatsappSummariesPref, value);
    if (mounted) setState(() => _whatsappSummaries = value);
  }

  Future<void> _loadData() async {
    final stats = await DatabaseHelper.instance.getStats();
    // Pull a wider window for the insights panel; the on-screen
    // Recent Trips list still slices the first 5 from this list.
    final trips = await DatabaseHelper.instance.getTrips(limit: 30);
    final history =
        trips.map((r) => TripSummary.fromRow(r)).toList(growable: false);
    final insights = summarizeForDriver(
      history,
      hindi: localeNotifier.isHindi,
    );
    if (mounted) {
      setState(() {
        _stats = stats;
        _trips = trips;
        _insights = insights;
        _loaded = true;
      });
    }
  }

  String _fmt(int secs) {
    final m = secs ~/ 60;
    final h = m ~/ 60;
    if (h > 0) { return '${h}h ${m % 60}m'; }
    return '${m}m';
  }

  String _fmtDate(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) { return '—'; }
    final now = DateTime.now();
    final diff = now.difference(d);
    if (diff.inDays == 0) { return 'Today, ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}'; }
    if (diff.inDays == 1) { return 'Yesterday, ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}'; }
    return '${diff.inDays}d ago, ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';
  }

  Color _tripColor(int s) => s >= 80
      ? const Color(0xFF4CD964)
      : s >= 50
          ? const Color(0xFFFF9F0A)
          : const Color(0xFFFF453A);

  /// Bottom sheet showing a single past trip's breakdown. The Recent
  /// Trips rows used to be inert; tapping one now opens this. Reads
  /// straight from the trips-table row map [trip] (same shape getTrips
  /// returns) — no re-fetch. NB: param is `trip`, not `t`, because `t`
  /// is the translation helper used throughout this method.
  void _showTripDetailSheet(Map<String, dynamic> trip) {
    final score = (trip['score'] as int?) ?? 0;
    final color = _tripColor(score);
    final dist =
        ((trip['distance_km'] as num?)?.toDouble() ?? 0).toStringAsFixed(1);
    final dur = _fmt((trip['seconds'] as int?) ?? 0);
    final maxSpd = ((trip['max_speed'] as num?)?.toDouble() ?? 0).round();
    final braking = (trip['harsh_braking'] as int?) ?? 0;
    final accel = (trip['harsh_accel'] as int?) ?? 0;
    final turns = (trip['sharp_turns'] as int?) ?? 0;
    final crashes = (trip['crash_count'] as int?) ?? 0;
    final smoothness = (trip['smoothness_score'] as int?) ?? 100;
    final speedSub = (trip['speed_score'] as int?) ?? 100;
    // Route preview persisted by the summary screen at trip end (DB v8).
    // Pre-v8 trips have neither — the sheet just skips those sections.
    final snapPath = trip['route_snapshot_path'] as String?;
    final snapFile = snapPath != null ? File(snapPath) : null;
    final hasSnapshot = snapFile != null && snapFile.existsSync();
    final fromLabel = trip['from_label'] as String?;
    final toLabel = trip['to_label'] as String?;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: cardBg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36, height: 4,
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: labelText.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_fmtDate(trip['date'] as String),
                            style: TextStyle(
                                color: primaryText,
                                fontSize: 16,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text('$dur · $dist km · $maxSpd km/h ${t('max')}',
                            style: TextStyle(color: labelText, fontSize: 13)),
                      ],
                    ),
                  ),
                  Text('$score',
                      style: TextStyle(
                          color: color,
                          fontSize: 40,
                          fontWeight: FontWeight.bold)),
                ],
              ),
              // From → To (persisted by the summary screen's geocode;
              // absent on pre-v8 trips or geocode failures).
              if (fromLabel != null || toLabel != null) ...[
                const SizedBox(height: 6),
                Row(children: [
                  Icon(Icons.route_rounded, size: 15, color: labelText),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${fromLabel ?? '…'} → ${toLabel ?? '…'}',
                      style: TextStyle(color: labelText, fontSize: 13),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ]),
              ],
              // Route snapshot — the PNG the summary screen captured
              // from its own (unmetered) map render. Zero API cost.
              if (hasSnapshot) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.file(
                    snapFile,
                    width: double.infinity,
                    height: 150,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ],
              const SizedBox(height: 20),
              Row(children: [
                _tripStatBox(t('Smoothness'), '$smoothness'),
                const SizedBox(width: 10),
                _tripStatBox(t('Speed'), '$speedSub'),
              ]),
              const SizedBox(height: 16),
              Text(t('What happened'),
                  style: TextStyle(
                      color: labelText,
                      fontSize: 11,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              _tripEventRow(Icons.trending_down_rounded,
                  t('Hard braking'), braking),
              _tripEventRow(Icons.trending_up_rounded,
                  t('Hard acceleration'), accel),
              _tripEventRow(Icons.turn_sharp_right_rounded,
                  t('Sharp turns'), turns),
              if (crashes > 0)
                _tripEventRow(Icons.warning_amber_rounded,
                    t('Possible impacts'), crashes, alert: true),
              if (braking == 0 && accel == 0 && turns == 0 && crashes == 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(t('Clean trip — no harsh events. Nice driving!'),
                      style: const TextStyle(
                          color: Color(0xFF4CD964),
                          fontSize: 13,
                          fontWeight: FontWeight.w500)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tripStatBox(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: appBg,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(children: [
          Text(value,
              style: TextStyle(
                  color: primaryText,
                  fontSize: 22,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: labelText, fontSize: 11)),
        ]),
      ),
    );
  }

  Widget _tripEventRow(IconData icon, String label, int count,
      {bool alert = false}) {
    final c = alert
        ? const Color(0xFFFF453A)
        : count == 0
            ? labelText
            : const Color(0xFFFF9F0A);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(icon, size: 18, color: c),
        const SizedBox(width: 12),
        Expanded(
          child: Text(label,
              style: TextStyle(color: primaryText, fontSize: 14)),
        ),
        Text('$count',
            style: TextStyle(
                color: c, fontSize: 15, fontWeight: FontWeight.w600)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    // Watch the locale so AccountScreen rebuilds when the user
    // switches Hindi/English — the DRIVING INSIGHTS section needs to
    // re-render with the new language. The `t()` helper reads from
    // `localeNotifier.isHindi` so the watch is what triggers rebuild.
    context.watch<LocaleNotifier>();
    final count   = _stats['count']        as int?    ?? 0;
    final avg     = _stats['avgScore']     as int?    ?? 0;
    final best    = _stats['bestScore']    as int?    ?? 0;
    final distKm  = _stats['totalDistKm']  as double? ?? 0.0;
    final secs    = _stats['totalSecs']    as int?    ?? 0;
    final inc     = _stats['incidents']    as int?    ?? 0;

    return Scaffold(
      backgroundColor: appBg,
      body: SafeArea(
        child: Stack(children: [
          SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 56),
                child: Text(t('Profile'),
                  style: TextStyle(color: primaryText, fontSize: 28,
                      fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 28),

              // ── Avatar + name ───────────────────────────────────────────
              Center(
                child: Column(children: [
                  GestureDetector(
                    onTap: _editName,
                    child: Stack(
                      children: [
                        Container(
                          width: 96, height: 96,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFF9500), Color(0xFF30D158)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: const Icon(Icons.person_rounded,
                              size: 50, color: Colors.white),
                        ),
                        Positioned(
                          bottom: 0, right: 0,
                          child: Container(
                            width: 28, height: 28,
                            decoration: BoxDecoration(
                              color: card2Bg,
                              shape: BoxShape.circle,
                              border: Border.all(color: appBg, width: 2),
                            ),
                            child: Icon(Icons.edit_rounded,
                                size: 14, color: labelText),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  GestureDetector(
                    onTap: _editName,
                    // No name registered → an actionable prompt instead
                    // of a blank line (the tap opens Edit Name).
                    child: Text(
                        '$_firstName $_lastName'.trim().isEmpty
                            ? t('Add your name')
                            : '$_firstName $_lastName'.trim(),
                        style: TextStyle(color: primaryText, fontSize: 22,
                            fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 4),
                  // Badges are hardcoded marketing chips — no driver
                  // verification or licence-class data exists, so pilot
                  // mode drops them rather than show fake credentials.
                  if (!kPilotMode)
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: accentBlue.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: accentBlue.withValues(alpha: 0.35),
                              width: 0.5),
                        ),
                        child: Text(t('Verified Driver'),
                            style: const TextStyle(color: accentBlue,
                                fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF30D158).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: const Color(0xFF30D158)
                                  .withValues(alpha: 0.35),
                              width: 0.5),
                        ),
                        child: const Text('Class A · LMV',
                            style: TextStyle(color: Color(0xFF30D158),
                                fontSize: 11, fontWeight: FontWeight.w600)),
                      ),
                    ]),
                ]),
              ),
              const SizedBox(height: 28),

              // ── Stats grid ──────────────────────────────────────────────
              if (!_loaded)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else ...[
                Row(children: [
                  _statCard('Avg Score',
                      count == 0 ? '—' : '$avg',
                      Icons.speed_rounded, const Color(0xFFFF9500)),
                  const SizedBox(width: 10),
                  _statCard('Total Trips',
                      '$count',
                      Icons.route_rounded, const Color(0xFF30D158)),
                  const SizedBox(width: 10),
                  _statCard('Best Score',
                      count == 0 ? '—' : '$best',
                      Icons.emoji_events_rounded, const Color(0xFFFFD60A)),
                ]),
                const SizedBox(height: 10),
                Row(children: [
                  _statCard('Distance',
                      count == 0 ? '—' : '${distKm.toStringAsFixed(1)} km',
                      Icons.straighten_rounded, const Color(0xFFFF9F0A)),
                  const SizedBox(width: 10),
                  _statCard('Hrs Driven',
                      count == 0 ? '—' : _fmt(secs),
                      Icons.timer_rounded, const Color(0xFF64D2FF)),
                  const SizedBox(width: 10),
                  _statCard('Incidents',
                      '$inc',
                      Icons.warning_amber_rounded, const Color(0xFFFF453A)),
                ]),
                const SizedBox(height: 28),

                // ── Driving Insights ───────────────────────────────────────
                // Rule-based insights computed from the local trip history
                // (lib/intelligence/trends.dart). No model, no cloud — pure
                // analytics over what's in the trips table. Shown only when
                // there's at least one actionable insight; older / shorter
                // histories often produce none, which is fine (the section
                // just hides).
                if (_insights.isNotEmpty) ...[
                  _sectionHeader('DRIVING INSIGHTS'),
                  const SizedBox(height: 10),
                  ..._insights.take(4).map((insight) => Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(14),
                          // Left accent strip — colour-coded by priority so
                          // the eye can rank insights at a glance without
                          // reading every detail.
                          border: Border(
                            left: BorderSide(
                              color: insight.priority >= 100
                                  ? const Color(0xFFFF453A)
                                  : insight.priority >= 60
                                      ? const Color(0xFFFF9F0A)
                                      : const Color(0xFF4CD964),
                              width: 3,
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(insight.headline,
                                style: TextStyle(
                                    color: primaryText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600)),
                            if (insight.detail != null) ...[
                              const SizedBox(height: 4),
                              Text(insight.detail!,
                                  style: TextStyle(
                                      color: labelText,
                                      fontSize: 12,
                                      height: 1.4)),
                            ],
                          ],
                        ),
                      )),
                  const SizedBox(height: 28),
                ],

                // ── Recent Trips ───────────────────────────────────────────
                _sectionHeader('RECENT TRIPS'),
                const SizedBox(height: 10),
                if (_trips.isEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    decoration: BoxDecoration(
                      color: cardBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: Text(t('No trips yet — start your first trip!'),
                          style: TextStyle(color: labelText, fontSize: 13)),
                    ),
                  )
                else
                  ..._trips.take(5).map((t) {
                    final score = t['score'] as int;
                    final c = score >= 80
                        ? const Color(0xFF4CD964)
                        : score >= 50
                            ? const Color(0xFFFF9F0A)
                            : const Color(0xFFFF453A);
                    final dist = (t['distance_km'] as double)
                        .toStringAsFixed(1);
                    final dur = _fmt(t['seconds'] as int);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => _showTripDetailSheet(t),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 14),
                            child: Row(children: [
                              Expanded(child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(_fmtDate(t['date'] as String),
                                      style: TextStyle(color: primaryText,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500)),
                                  const SizedBox(height: 2),
                                  Text('$dur · $dist km',
                                      style: TextStyle(
                                          color: labelText, fontSize: 12)),
                                ],
                              )),
                              Text('$score',
                                  style: TextStyle(color: c, fontSize: 22,
                                      fontWeight: FontWeight.bold)),
                              const SizedBox(width: 8),
                              Icon(Icons.chevron_right_rounded,
                                  color: labelText.withValues(alpha: 0.5),
                                  size: 20),
                            ]),
                          ),
                        ),
                      ),
                    );
                  }),
              ],
              const SizedBox(height: 32),

              // ── Connect Car ─────────────────────────────────────────────
              // Pilot mode keeps only the real vehicle tile (the
              // add/edit flow works); OBD-II connect and RC scan are
              // dead taps, and the whole Identity section (Aadhaar /
              // DigiLocker / fake mobile number) is placeholder.
              _sectionHeader('VEHICLE'),
              const SizedBox(height: 10),
              if (!kPilotMode) ...[
                _accentCard(
                  icon: Icons.directions_car_rounded,
                  color: const Color(0xFFFF9500),
                  title: 'Connect Your Car',
                  subtitle:
                      'Link OBD-II / Bluetooth to get engine diagnostics, '
                      'fuel data and real-time fault codes',
                  actionLabel: 'Connect',
                  onTap: () {},
                ),
                const SizedBox(height: 8),
                _listTile(Icons.qr_code_scanner_rounded, 'Scan Vehicle RC',
                    'Autofill registration details'),
              ],
              _vehicleTile(),
              const SizedBox(height: 28),

              // ── Identity & Verification ─────────────────────────────────
              if (!kPilotMode) ...[
                _sectionHeader('IDENTITY & VERIFICATION'),
                const SizedBox(height: 10),
                _accentCard(
                  icon: Icons.fingerprint_rounded,
                  color: const Color(0xFF30D158),
                  title: 'Aadhaar Verification',
                  subtitle:
                      'Verify your identity to unlock insurance features '
                      'and higher trust score with insurers',
                  actionLabel: 'Verify Now',
                  onTap: () {},
                ),
                const SizedBox(height: 8),
                _listTile(Icons.badge_outlined, 'Driving Licence',
                    'Upload or link via DigiLocker'),
                _listTile(Icons.phone_android_rounded, 'Mobile Number',
                    '+91 98765 XXXXX · Verified'),
                const SizedBox(height: 28),
              ],

              // ── Notifications & Privacy ─────────────────────────────────
              _sectionHeader('PREFERENCES'),
              const SizedBox(height: 10),
              InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const SettingsScreen()),
                ),
                borderRadius: BorderRadius.circular(14),
                child: _listTile(Icons.settings_outlined, 'Settings',
                    'Appearance · language · voice assistant'),
              ),
              // Privacy Settings / Language rows are dead taps (language
              // lives inside Settings) and the WhatsApp toggle has no
              // backend yet — all pilot-hidden.
              if (!kPilotMode) ...[
                _listTile(Icons.lock_outline_rounded, 'Privacy Settings',
                    'Data sharing · Location access'),
                _listTile(Icons.language_rounded, 'Language',
                    'English (India)'),
              ],
              const SizedBox(height: 2),
              // WhatsApp trip summary preference
              // TODO(whatsapp-business): When the WhatsApp Business API is
              // ready, read this preference after each trip and trigger a
              // message from the DriveIn business account to the user.
              if (!kPilotMode)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(children: [
                  const Icon(Icons.chat_rounded, color: Color(0xFF25D366), size: 20),
                  const SizedBox(width: 14),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t('WhatsApp Trip Summaries'),
                          style: TextStyle(color: primaryText, fontSize: 14,
                              fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      Text(t('Receive a summary after each trip'),
                          style: TextStyle(color: labelText, fontSize: 12)),
                    ],
                  )),
                  Switch(
                    value: _whatsappSummaries,
                    onChanged: _setWhatsappSummaries,
                    activeThumbColor: const Color(0xFF25D366),
                  ),
                ]),
              ),
              const SizedBox(height: 28),

              // ── Beta Testing ────────────────────────────────────────────
              // Hidden on Play-installed builds (2026-07-05 hardening):
              // the screen exposes a fleet-id override, manual queue
              // flush, and raw CSV export — dev tools, not driver
              // features. Sideloaded builds (installer != play) keep it
              // so the dev/test workflow is unchanged.
              if (_showDevTools) ...[
              _sectionHeader('DEVELOPER'),
              const SizedBox(height: 10),
              GestureDetector(
                onTap: () => Navigator.push(context,
                    MaterialPageRoute(builder: (_) => const BetaTestingScreen())),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: const Color(0xFFBF5AF2).withValues(alpha: 0.3)),
                  ),
                  child: Row(children: [
                    Container(
                      width: 36, height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFFBF5AF2).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.science_rounded,
                          color: Color(0xFFBF5AF2), size: 18),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(t('Beta Testing'),
                                style: TextStyle(
                                    color: primaryText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500)),
                            const SizedBox(height: 2),
                            Text(t('Sensor logs · Threshold analysis'),
                                style: TextStyle(
                                    color: labelText, fontSize: 12)),
                          ]),
                    ),
                    const Icon(Icons.chevron_right_rounded,
                        color: Color(0xFFBF5AF2), size: 18),
                  ]),
                ),
              ),
              const SizedBox(height: 28),
              ],

              // ── Legal ───────────────────────────────────────────────────
              _sectionHeader('LEGAL'),
              const SizedBox(height: 10),
              // No ToS document exists yet — tile hidden until one does.
              if (!kPilotMode)
                _listTile(Icons.description_outlined, 'Terms of Service',
                    'v1.0 · Last updated April 2026'),
              InkWell(
                onTap: () => launchUrl(
                  Uri.parse('https://example.com/privacy'),
                  mode: LaunchMode.externalApplication,
                ),
                borderRadius: BorderRadius.circular(14),
                child: _listTile(Icons.privacy_tip_outlined, 'Privacy Policy',
                    'How we handle your data'),
              ),
              _listTile(Icons.info_outline_rounded, 'About DriveIn',
                  'Version 1.0.3 · Build 4'),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  // The Pvt-Ltd / CIN / trademark block was placeholder
                  // boilerplate — no such entity is registered yet.
                  kPilotMode
                      ? '© 2026 DriveIn'
                      : '© 2026 DriveIn Technologies Pvt. Ltd.\n'
                          'CIN: U72900DL2026PTC000000\n'
                          'All rights reserved. DriveIn™ is a registered '
                          'trademark.',
                  style: TextStyle(color: labelText, fontSize: 11,
                      height: 1.6),
                ),
              ),
              const SizedBox(height: 28),

              // ── Sign Out ─────────────────────────────────────────────────
              // There is no sign-in, so a Sign Out button is a dead end —
              // pilot-hidden until real auth lands.
              if (!kPilotMode)
              Center(
                child: FractionallySizedBox(
                  widthFactor: 0.55,
                  child: ElevatedButton(
                    onPressed: () {},
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFF453A).withValues(alpha: 0.15),
                      foregroundColor: const Color(0xFFFF453A),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: BorderSide(
                              color: const Color(0xFFFF453A).withValues(alpha: 0.4),
                              width: 0.5)),
                    ),
                    child: Text(t('Sign Out'),
                        style: const TextStyle(fontSize: 15,
                            fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
          ),
          Positioned(top: 12, left: 12, child: MenuFab(onTap: widget.onMenuTap)),
        ]),
      ),
    );
  }

  Widget _sectionHeader(String text) => Text(text,
      style: TextStyle(color: labelText, fontSize: 11,
          letterSpacing: 1.2, fontWeight: FontWeight.w600));

  Widget _statCard(String label, String value, IconData icon, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: color.withValues(alpha: 0.20), width: 0.5),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(height: 8),
          Text(value,
              style: TextStyle(color: color, fontSize: 17,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 2),
          Text(label,
              style: TextStyle(color: labelText, fontSize: 10)),
        ]),
      ),
    );
  }

  Widget _accentCard({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onTap,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.30), width: 0.5),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(
          width: 42, height: 42,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: color, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: TextStyle(color: primaryText, fontSize: 14,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(subtitle,
                style: TextStyle(color: labelText, fontSize: 12, height: 1.4)),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(actionLabel,
                    style: const TextStyle(color: Colors.white, fontSize: 12,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _listTile(IconData icon, String title, String subtitle) {
    return Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Icon(icon, color: labelText, size: 20),
        const SizedBox(width: 14),
        Expanded(child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: TextStyle(color: primaryText, fontSize: 14,
                    fontWeight: FontWeight.w500)),
            const SizedBox(height: 2),
            Text(subtitle,
                style: TextStyle(color: labelText, fontSize: 12)),
          ],
        )),
        Icon(Icons.chevron_right_rounded, color: labelText, size: 18),
      ]),
    );
  }

  Widget _vehicleTile() {
    if (_vehicleVerified &&
        _vehicleType != null &&
        _vehicleReg != null) {
      final opt = findVehicleOption(_vehicleType!);
      return InkWell(
        onTap: _openVehicleFlow,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          margin: const EdgeInsets.only(bottom: 2),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: const Color(0xFF30D158).withValues(alpha: 0.35),
              width: 0.5,
            ),
          ),
          child: Row(children: [
            Text(opt?.emoji ?? '🚗',
                style: const TextStyle(fontSize: 22)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${_vehicleType!} · ${_vehicleReg!}',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            color: primaryText,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF30D158).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_circle_rounded,
                                color: Color(0xFF30D158), size: 12),
                            const SizedBox(width: 3),
                            Text(
                              'Verified',
                              style: GoogleFonts.inter(
                                color: const Color(0xFF30D158),
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(t('Tap to re-verify'),
                      style: GoogleFonts.inter(
                        color: labelText,
                        fontSize: 12,
                      )),
                ],
              ),
            ),
          ]),
        ),
      );
    }
    return InkWell(
      onTap: _openVehicleFlow,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(children: [
          Icon(Icons.directions_car_outlined,
              color: labelText, size: 20),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t('Add Your Vehicle'),
                    style: GoogleFonts.inter(
                      color: primaryText,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    )),
                const SizedBox(height: 2),
                Text(t('Select type and verify registration'),
                    style: GoogleFonts.inter(
                      color: labelText,
                      fontSize: 12,
                    )),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: labelText, size: 18),
        ]),
      ),
    );
  }

}
