// Beta Testing — lists CSV-logged trip sensor sessions and offers export /
// rename / delete + a full app-data reset. Also hosts the live sensor monitor
// panel that listens to the beta* notifiers while a trip is active.
//
// Reached via AccountScreen -> Beta Testing. Peer to TripScreen: no parent/
// child relationship, so they coordinate through top-level notifiers in
// core/notifiers.dart rather than InheritedWidget plumbing.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../beacon/beacon_constants.dart';
import '../core/db.dart';
import '../core/flags.dart';
import '../core/notifiers.dart';
import '../core/prefs.dart';
import '../core/theme.dart';
import '../services/upload/fleet_identity.dart';
import '../services/upload/upload_worker.dart';
import 'beacon_debug_screen.dart';

class BetaTestingScreen extends StatefulWidget {
  const BetaTestingScreen({super.key});
  @override
  State<BetaTestingScreen> createState() => _BetaTestingScreenState();
}

class _BetaTestingScreenState extends State<BetaTestingScreen> {
  List<Map<String, dynamic>> _sessions = [];
  bool _loaded = false;
  bool _advancedScoringEnabled = false;
  bool _beaconPrototypeEnabled = false;
  // Fleet pipeline identity (dev surface — set manually in beta builds).
  String _driverId = '';
  String _fleetId = '';
  String _vehicleClass = kVehicleClassDefault;
  int _pendingUploadsCount = 0;
  String _lastEnqueueStatus = '';

  // Multi-select export: pick any subset of logged trips and share
  // their CSVs in one go (e.g. to send a whole test day at once).
  bool _selectMode = false;
  final Set<int> _selectedIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await DatabaseHelper.instance.getBetaSessions();
    final prefs = await SharedPreferences.getInstance();
    final identity = await loadFleetIdentity();
    final pending = await DatabaseHelper.instance.getPendingUploads(limit: 1000);
    if (!mounted) return;
    setState(() {
      _sessions = rows;
      _advancedScoringEnabled = prefs.getBool(kAdvancedScoringPref) ?? false;
      _beaconPrototypeEnabled =
          prefs.getBool(kBeaconPrototypePref) ?? false;
      _driverId = identity.driverId;
      _fleetId = identity.fleetId ?? '';
      _vehicleClass = identity.vehicleClass;
      _pendingUploadsCount = pending.length;
      _lastEnqueueStatus = prefs.getString(kLastEnqueueStatusPref) ?? '';
      _loaded = true;
    });
  }

  Future<void> _setAdvancedScoring(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kAdvancedScoringPref, enabled);
    if (!mounted) return;
    setState(() => _advancedScoringEnabled = enabled);
  }

  Future<void> _setBeaconPrototype(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kBeaconPrototypePref, enabled);
    if (!mounted) return;
    setState(() => _beaconPrototypeEnabled = enabled);
  }

  Future<void> _rename(Map<String, dynamic> session) async {
    final ctrl = TextEditingController(text: session['name'] as String? ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Rename Session',
            style: TextStyle(color: primaryText, fontSize: 16,
                fontWeight: FontWeight.w600)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: primaryText, fontSize: 14),
          decoration: InputDecoration(
            hintText: 'Session name…',
            hintStyle: TextStyle(color: labelText),
            filled: true,
            fillColor: card2Bg,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel',
                  style: TextStyle(color: labelText))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Save',
                  style: TextStyle(color: accentBlue,
                      fontWeight: FontWeight.w600))),
        ],
      ),
    );
    if (result != null && result.isNotEmpty) {
      await DatabaseHelper.instance
          .updateBetaSessionName(session['id'] as int, result);
      _load();
    }
  }

  Future<void> _delete(Map<String, dynamic> session) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete Session?',
            style: TextStyle(color: primaryText, fontSize: 16,
                fontWeight: FontWeight.w600)),
        content: Text(
            'This will delete the CSV file and its record permanently.',
            style: TextStyle(color: labelText, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel',
                  style: TextStyle(color: labelText))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete',
                  style: TextStyle(color: Color(0xFFFF453A),
                      fontWeight: FontWeight.w600))),
        ],
      ),
    );
    if (confirmed == true) {
      final path = session['file_path'] as String?;
      if (path != null) {
        try { await File(path).delete(); } catch (_) {}
      }
      await DatabaseHelper.instance.deleteBetaSession(session['id'] as int);
      _load();
    }
  }

  Future<void> _resetAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(t('Reset app?'),
            style: TextStyle(color: primaryText, fontSize: 16,
                fontWeight: FontWeight.w600)),
        content: Text(
            t('Deletes all trips, beta sessions, achievements and lesson progress. Your account trip count returns to zero. This cannot be undone.'),
            style: TextStyle(color: labelText, fontSize: 13, height: 1.5)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('Cancel'), style: TextStyle(color: labelText))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('Reset'),
                  style: const TextStyle(
                      color: Color(0xFFFF453A),
                      fontWeight: FontWeight.w600))),
        ],
      ),
    );
    if (confirmed != true) return;
    await DatabaseHelper.instance.resetAllData();
    betaScoreNotifier.value = 100;
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(t('App data reset.')),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 2),
    ));
    _load();
  }

  Future<void> _share(Map<String, dynamic> session) async {
    final path = session['file_path'] as String?;
    if (path == null || !File(path).existsSync()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('CSV file not found on device.')));
      return;
    }
    final name = (session['name'] as String?) ?? 'trip';
    await Share.shareXFiles(
      [XFile(path)],
      subject: 'DriveIn: $name',
    );
  }

  /// Shares the CSVs of every currently-selected session in one share
  /// sheet. Silently skips selected trips whose file is missing from
  /// the device. Exits select mode on success.
  Future<void> _shareSelected() async {
    final files = <XFile>[];
    for (final s in _sessions) {
      if (!_selectedIds.contains(s['id'] as int)) continue;
      final path = s['file_path'] as String?;
      if (path != null && File(path).existsSync()) files.add(XFile(path));
    }
    if (files.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content:
              Text('No CSV files on device for the selected trips.')));
      return;
    }
    await Share.shareXFiles(files, subject: 'DriveIn: ${files.length} trips');
    if (!mounted) return;
    setState(() {
      _selectMode = false;
      _selectedIds.clear();
    });
  }

  String _fmtDate(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return '—';
    return '${d.day.toString().padLeft(2,'0')}/'
        '${d.month.toString().padLeft(2,'0')}/'
        '${d.year}  '
        '${d.hour.toString().padLeft(2,'0')}:'
        '${d.minute.toString().padLeft(2,'0')}';
  }

  String _fmtSize(String path) {
    try {
      final bytes = File(path).lengthSync();
      if (bytes < 1024) return '${bytes}B';
      if (bytes < 1048576) return '${(bytes / 1024).toStringAsFixed(1)}KB';
      return '${(bytes / 1048576).toStringAsFixed(1)}MB';
    } catch (_) { return '—'; }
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
    return Scaffold(
      backgroundColor: appBg,
      appBar: AppBar(
        backgroundColor: appBg,
        foregroundColor: primaryText,
        elevation: 0,
        title: Text(
            _selectMode
                ? '${_selectedIds.length} selected'
                : t('Beta Testing'),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        leading: _selectMode
            ? IconButton(
                icon: const Icon(Icons.close_rounded, size: 22),
                onPressed: () => setState(() {
                  _selectMode = false;
                  _selectedIds.clear();
                }),
              )
            : null,
        actions: _selectMode
            ? [
                IconButton(
                  tooltip: 'Select all',
                  icon: const Icon(Icons.select_all_rounded, size: 22),
                  onPressed: () => setState(() => _selectedIds
                    ..clear()
                    ..addAll(_sessions.map((s) => s['id'] as int))),
                ),
                IconButton(
                  tooltip: 'Export selected',
                  icon: const Icon(Icons.ios_share_rounded, size: 20),
                  onPressed:
                      _selectedIds.isEmpty ? null : _shareSelected,
                ),
              ]
            : [
                if (_sessions.isNotEmpty)
                  IconButton(
                    tooltip: 'Select trips to export',
                    icon: const Icon(Icons.checklist_rounded, size: 20),
                    onPressed: () => setState(() => _selectMode = true),
                  ),
                IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  onPressed: _load,
                ),
                IconButton(
                  tooltip: 'Reset app data',
                  icon: const Icon(Icons.delete_sweep_rounded,
                      size: 20, color: Color(0xFFFF453A)),
                  onPressed: _resetAll,
                ),
              ],
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : Column(
              children: [
                _advancedScoringTile(),
                // Compiled out until the in-car Phase 1 beacon check —
                // see kBeaconInBuild in core/flags.dart.
                if (kBeaconInBuild) _beaconPrototypeTile(),
                _fleetIdentityTile(),
                _liveSensorMonitor(),
                Expanded(
                  child: _sessions.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.science_outlined,
                                  color: labelText, size: 48),
                              const SizedBox(height: 14),
                              Text('No test sessions yet.',
                                  style: TextStyle(color: labelText, fontSize: 15)),
                              const SizedBox(height: 6),
                              Text(
                                  'Complete a trip to auto-log a sensor CSV.',
                                  style: TextStyle(color: labelText, fontSize: 13)),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 16),
                          itemCount: _sessions.length,
                          itemBuilder: (_, i) {
                    final s = _sessions[i];
                    final id       = s['id']        as int;
                    final name     = s['name']      as String?;
                    final date     = s['date']      as String? ?? '';
                    final path     = s['file_path'] as String? ?? '';
                    final score    = s['score']     as int? ?? 0;
                    final secs     = s['seconds']   as int? ?? 0;
                    final rowCount = s['row_count'] as int? ?? 0;
                    final mins     = secs ~/ 60;
                    final fileOk   = File(path).existsSync();
                    final selected = _selectedIds.contains(id);

                    return GestureDetector(
                      onTap: _selectMode
                          ? () => setState(() => selected
                              ? _selectedIds.remove(id)
                              : _selectedIds.add(id))
                          : null,
                      child: Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: selected
                            ? const Color(0xFFBF5AF2).withValues(alpha: 0.12)
                            : cardBg,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: selected
                              ? const Color(0xFFBF5AF2)
                              : fileOk
                                  ? const Color(0xFFBF5AF2)
                                      .withValues(alpha: 0.2)
                                  : const Color(0xFFFF453A)
                                      .withValues(alpha: 0.2),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Row 1 — (checkbox in select mode) + name + score
                          Row(children: [
                            if (_selectMode) ...[
                              Icon(
                                selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: selected
                                    ? const Color(0xFFBF5AF2)
                                    : labelText,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                            ],
                            Expanded(
                              child: Text(
                                name?.isNotEmpty == true
                                    ? name!
                                    : 'Session #$id',
                                style: TextStyle(
                                    color: primaryText,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 3),
                              decoration: BoxDecoration(
                                color: _scoreColor(score)
                                    .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text('$score / 100',
                                  style: TextStyle(
                                      color: _scoreColor(score),
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ]),
                          const SizedBox(height: 6),
                          // Row 2 — date + meta
                          Text(_fmtDate(date),
                              style: TextStyle(
                                  color: labelText, fontSize: 12)),
                          const SizedBox(height: 3),
                          Text(
                            '${mins}m · $rowCount rows'
                            '${fileOk ? ' · ${_fmtSize(path)}' : ' · file missing'}',
                            style: TextStyle(
                                color: fileOk ? labelText : const Color(0xFFFF453A),
                                fontSize: 12),
                          ),
                          // Row 3 — actions (hidden while multi-selecting)
                          if (!_selectMode) ...[
                            const SizedBox(height: 12),
                            Row(children: [
                              _BetaActionChip(
                                icon: Icons.upload_rounded,
                                label: 'Export',
                                color: const Color(0xFFBF5AF2),
                                onTap: fileOk ? () => _share(s) : null,
                              ),
                              const SizedBox(width: 8),
                              _BetaActionChip(
                                icon: Icons.edit_rounded,
                                label: 'Rename',
                                color: accentBlue,
                                onTap: () => _rename(s),
                              ),
                              const SizedBox(width: 8),
                              _BetaActionChip(
                                icon: Icons.delete_outline_rounded,
                                label: 'Delete',
                                color: const Color(0xFFFF453A),
                                onTap: () => _delete(s),
                              ),
                            ]),
                          ],
                        ],
                      ),
                    ),
                    );
                  },
                ),
                ),
              ],
            ),
    );
  }

  // ── Advanced Scoring toggle ────────────────────────────────────────────────
  // Beta-only surface for the ScoringPipeline wiring. When ON, trips run
  // through the new pipeline (weather + speed-limit-aware) end-of-trip and
  // that score becomes the one shown on the summary and stored in
  // `trips.score`. When OFF (the default), the legacy live flat-scoring
  // behaviour is preserved end-to-end. Both scores always land in the
  // CSV's leading comment so testers can diff them per trip.
  Widget _advancedScoringTile() {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFBF5AF2).withValues(alpha: 0.25),
        ),
      ),
      child: Row(children: [
        const Icon(Icons.auto_awesome, color: Color(0xFFBF5AF2), size: 18),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Advanced Scoring',
                  style: TextStyle(
                      color: primaryText,
                      fontSize: 14,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                'Use the new weather + speed-limit pipeline. Both scores are written to the trip CSV for comparison.',
                style: TextStyle(color: labelText, fontSize: 11, height: 1.35),
              ),
            ],
          ),
        ),
        Switch(
          value: _advancedScoringEnabled,
          activeThumbColor: const Color(0xFFBF5AF2),
          onChanged: _setAdvancedScoring,
        ),
      ]),
    );
  }

  // ── Beacon prototype tile ──────────────────────────────────────────────────
  // Dormant feature flag (default OFF — see beacon_constants.dart).
  // When ON: TripScreen runs a foreground low-power scan for DriveIn
  // vehicle beacons and binds the strongest one into the trip record +
  // CSV header. The debug view shows every visible DriveIn beacon with
  // live smoothed RSSI — the data-gathering surface for the Phase 2
  // disambiguation heuristic. Toggle OFF → zero beacon code executes.
  Widget _beaconPrototypeTile() {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFBF5AF2).withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.bluetooth_searching,
                color: Color(0xFFBF5AF2), size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Vehicle beacons (prototype)',
                      style: TextStyle(
                          color: primaryText,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                    'Scan for DriveIn vehicle beacons at trip start and bind the nearest vehicle into the trip. ESP32 test phase.',
                    style: TextStyle(
                        color: labelText, fontSize: 11, height: 1.35),
                  ),
                ],
              ),
            ),
            Switch(
              value: _beaconPrototypeEnabled,
              activeThumbColor: const Color(0xFFBF5AF2),
              onChanged: _setBeaconPrototype,
            ),
          ]),
          if (_beaconPrototypeEnabled)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                      builder: (_) => const BeaconDebugScreen()),
                ),
                child: const Text('Open beacon debug',
                    style: TextStyle(color: Color(0xFFBF5AF2))),
              ),
            ),
        ],
      ),
    );
  }

  // ── Fleet pipeline dev tile ────────────────────────────────────────────────
  // Beta-only surface to paste a `fleet_id` and to inspect the upload queue.
  // `driver_id` is read-only (auto-generated on first launch). Will move
  // into the onboarding flow once the join-code UX is designed.
  Widget _fleetIdentityTile() {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFBF5AF2).withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Icon(Icons.cloud_upload_outlined,
                color: Color(0xFFBF5AF2), size: 18),
            const SizedBox(width: 10),
            Text('Fleet Upload (dev)',
                style: TextStyle(
                    color: primaryText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
            const Spacer(),
            Text('queued: $_pendingUploadsCount',
                style: TextStyle(color: labelText, fontSize: 11)),
          ]),
          const SizedBox(height: 10),
          _kvRow('driver_id', _driverId.isEmpty ? '—' : _driverId),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: _kvRow('fleet_id',
                _fleetId.isEmpty ? '(not set)' : _fleetId)),
            TextButton(
              onPressed: _editFleetId,
              child: const Text('Edit',
                  style: TextStyle(color: accentBlue,
                      fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: _kvRow('vehicle', _vehicleClass)),
            DropdownButton<String>(
              value: _vehicleClass,
              dropdownColor: cardBg,
              underline: const SizedBox.shrink(),
              style: TextStyle(
                  color: primaryText, fontSize: 12,
                  fontFamily: 'monospace'),
              items: kVehicleClassOptions
                  .map((cls) => DropdownMenuItem(
                        value: cls,
                        child: Text(cls),
                      ))
                  .toList(),
              onChanged: _setVehicleClass,
            ),
          ]),
          if (_lastEnqueueStatus.isNotEmpty) ...[
            const SizedBox(height: 8),
            _kvRow('last enqueue', _lastEnqueueStatus),
          ],
          const SizedBox(height: 6),
          Row(children: [
            TextButton(
              onPressed: _flushUploads,
              child: const Text('Flush now',
                  style: TextStyle(color: accentBlue,
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: _clearUploadQueue,
              child: const Text('Clear queue',
                  style: TextStyle(color: Color(0xFFFF453A),
                      fontWeight: FontWeight.w600)),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _kvRow(String k, String v) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(
        width: 80,
        child: Text(k,
            style: TextStyle(color: labelText, fontSize: 11)),
      ),
      Expanded(
        child: Text(v,
            style: TextStyle(
                color: primaryText,
                fontSize: 12,
                fontFamily: 'monospace')),
      ),
    ]);
  }

  Future<void> _editFleetId() async {
    final ctrl = TextEditingController(text: _fleetId);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Set fleet_id',
            style: TextStyle(color: primaryText, fontSize: 16,
                fontWeight: FontWeight.w600)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: TextStyle(color: primaryText, fontSize: 13,
              fontFamily: 'monospace'),
          decoration: InputDecoration(
            hintText: 'paste fleet UUID…',
            hintStyle: TextStyle(color: labelText),
            filled: true,
            fillColor: card2Bg,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel', style: TextStyle(color: labelText))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Save',
                  style: TextStyle(color: accentBlue,
                      fontWeight: FontWeight.w600))),
        ],
      ),
    );
    if (result == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (result.isEmpty) {
      await prefs.remove(kFleetIdPref);
    } else {
      await prefs.setString(kFleetIdPref, result);
    }
    _load();
  }

  Future<void> _setVehicleClass(String? value) async {
    if (value == null || !kVehicleClassOptions.contains(value)) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kVehicleClassPref, value);
    if (!mounted) return;
    setState(() => _vehicleClass = value);
  }

  Future<void> _flushUploads() async {
    final messenger = ScaffoldMessenger.of(context);
    // Bypass backoff in dev so testers don't have to wait the
    // exponential window between attempts while debugging.
    final outcome =
        await UploadWorker.instance.runOnce(ignoreBackoff: true);
    if (!mounted) return;
    // Short toast on the happy path so it doesn't squat on screen.
    // Errors get a long-lived toast with a Copy action so testers can
    // paste the HTTP body straight into chat. Both are dismissable
    // — swipe right or tap Dismiss.
    final isError =
        outcome.failed > 0 || outcome.skipReason != null;
    messenger.clearSnackBars();
    messenger.showSnackBar(SnackBar(
      content: Text('Upload: ${outcome.summary}'),
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: isError ? 12 : 2),
      action: isError
          ? SnackBarAction(
              label: 'Copy',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: outcome.summary));
              },
            )
          : SnackBarAction(
              label: 'OK',
              onPressed: () => messenger.hideCurrentSnackBar(),
            ),
    ));
    _load();
  }

  Future<void> _clearUploadQueue() async {
    // Confirm first — clearing is irreversible and permanently drops
    // any trips still waiting to reach the backend (e.g. queued while
    // Supabase was paused / offline). Surface the pending count so the
    // discard is an informed choice, not an accidental tap.
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('pending_uploads', columns: ['id']);
    final n = rows.length;
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: cardBg,
        title: Text('Clear upload queue?',
            style: TextStyle(color: primaryText)),
        content: Text(
          n == 0
              ? 'The queue is already empty — nothing to clear.'
              : 'This permanently discards $n trip'
                  '${n == 1 ? '' : 's'} still waiting to upload. '
                  'They will NOT reach the backend. This cannot be undone.',
          style: TextStyle(color: labelText),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(n == 0 ? 'OK' : 'Cancel',
                style: const TextStyle(color: accentBlue)),
          ),
          if (n > 0)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Discard',
                  style: TextStyle(
                      color: Color(0xFFFF453A),
                      fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
    if (confirmed != true) return;
    await db.delete('pending_uploads');
    _load();
  }

  // ── Live sensor monitor ────────────────────────────────────────────────────
  Widget _liveSensorMonitor() {
    return ValueListenableBuilder<bool>(
      valueListenable: betaTripActiveNotifier,
      builder: (_, isActive, _) {
        if (!isActive) {
          return Container(
            margin: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFFBF5AF2).withValues(alpha: 0.2),
              ),
            ),
            child: Row(children: [
              const Icon(Icons.sensors, color: Color(0xFFBF5AF2), size: 18),
              const SizedBox(width: 10),
              Text('Start a trip to see live sensor data',
                  style: TextStyle(color: labelText, fontSize: 13)),
            ]),
          );
        }
        return ValueListenableBuilder<Map<String, double>>(
          valueListenable: betaSensorNotifier,
          builder: (_, data, _) => ValueListenableBuilder<String>(
            valueListenable: betaEventNotifier,
            builder: (_, event, _) => Container(
              margin: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFFBF5AF2).withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Color(0xFF30D158),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text('LIVE SENSOR DATA',
                        style: TextStyle(
                          color: Color(0xFFBF5AF2),
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.88,
                          fontFamily: 'monospace',
                        )),
                    const Spacer(),
                    if (event.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF453A).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(event,
                            style: const TextStyle(
                              color: Color(0xFFFF453A),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              fontFamily: 'monospace',
                            )),
                      ),
                  ]),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<int>(
                    valueListenable: betaScoreNotifier,
                    builder: (_, score, _) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(children: [
                        Text('score ',
                            style: TextStyle(
                              color: labelText,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            )),
                        const SizedBox(width: 12),
                        Text('$score',
                            style: TextStyle(
                              color: score >= 80
                                  ? const Color(0xFF30D158)
                                  : score >= 50
                                      ? const Color(0xFFFF9F0A)
                                      : const Color(0xFFFF453A),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              fontFamily: 'monospace',
                            )),
                      ]),
                    ),
                  ),
                  _sensorRow('accelX', data['accelX'] ?? 0),
                  _sensorRow('accelY', data['accelY'] ?? 0),
                  _sensorRow('accelZ', data['accelZ'] ?? 0),
                  _sensorRow('relX  ', data['relX'] ?? 0),
                  _sensorRow('relY  ', data['relY'] ?? 0),
                  _sensorRow('gyroZ ', data['gyroZ'] ?? 0),
                  _sensorRow('speed ', data['speed'] ?? 0),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sensorRow(String label, double value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Text(label,
            style: TextStyle(
              color: labelText,
              fontSize: 12,
              fontFamily: 'monospace',
            )),
        const SizedBox(width: 12),
        Text(value.toStringAsFixed(4),
            style: TextStyle(
              color: value.abs() > 10
                  ? const Color(0xFFFF9F0A)
                  : const Color(0xFF30D158),
              fontSize: 12,
              fontWeight: FontWeight.w600,
              fontFamily: 'monospace',
            )),
      ]),
    );
  }
}

class _BetaActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;
  const _BetaActionChip(
      {required this.icon,
      required this.label,
      required this.color,
      this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1.0,
        child: Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 13, color: color),
            const SizedBox(width: 5),
            Text(label,
                style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}
