// Beacon debug screen — dev surface reached from Beta Testing.
//
// Live view of every DriveIn beacon in sight with smoothed RSSI,
// refreshed as adverts arrive. Exists to gather real-world signal
// data (through-dashboard attenuation, front-seat vs rear-seat gap)
// before anything trusts the strongest-RSSI disambiguation heuristic.
//
// The scanner runs only while this screen is mounted (or TripScreen
// with the toggle ON) — see the scan-mode policy in beacon_scanner.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../beacon/beacon_scanner.dart';
import '../beacon/companion_device.dart';
import '../beacon/vehicle_binder.dart';
import '../core/theme.dart';

class BeaconDebugScreen extends StatefulWidget {
  const BeaconDebugScreen({super.key});

  @override
  State<BeaconDebugScreen> createState() => _BeaconDebugScreenState();
}

class _BeaconDebugScreenState extends State<BeaconDebugScreen> {
  late final BeaconScanner _scanner;

  // CDM pairing state — see companion_device.dart for why this is the
  // One UI keep-alive play, not just attribution.
  List<String> _associations = const [];
  bool _pairingBusy = false;
  String? _pairingError;

  @override
  void initState() {
    super.initState();
    _scanner = BeaconScanner();
    _scanner.start();
    _refreshAssociations();
  }

  Future<void> _refreshAssociations() async {
    final macs = await CompanionDevice.associations();
    if (mounted) setState(() => _associations = macs);
  }

  Future<void> _pair({bool any = false}) async {
    if (_pairingBusy) return;
    setState(() {
      _pairingBusy = true;
      _pairingError = null;
    });
    try {
      final mac =
          any ? await CompanionDevice.associateAny() : await CompanionDevice.associate();
      if (mac == null) {
        // User cancelled or CDM unsupported — not an error state.
      }
    } on PlatformException catch (e) {
      if (mounted) {
        setState(() => _pairingError = e.code == 'not_found'
            ? (any
                ? 'No nearby device found — make sure one is advertising.'
                : 'No DriveIn beacon found — power one within a metre and retry.')
            : 'Pairing failed: ${e.message}');
      }
    } finally {
      if (mounted) setState(() => _pairingBusy = false);
      await _refreshAssociations();
    }
  }

  Future<void> _unpair(String mac) async {
    await CompanionDevice.disassociate(mac);
    await _refreshAssociations();
  }

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appBg,
      appBar: AppBar(
        backgroundColor: appBg,
        foregroundColor: primaryText,
        title: const Text('Beacon debug'),
      ),
      body: AnimatedBuilder(
        animation: _scanner,
        builder: (context, _) {
          final sightings = _scanner.sightings;
          final binding = _scanner.currentBinding;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _statusCard(binding),
              const SizedBox(height: 16),
              _companionCard(),
              const SizedBox(height: 16),
              Text('VISIBLE DRIVEIN BEACONS',
                  style: TextStyle(
                      color: labelText,
                      fontSize: 11,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (sightings.isEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Center(
                    child: Text(
                      _scanner.lastError ??
                          'Scanning… power a beacon nearby.',
                      style: TextStyle(color: labelText, fontSize: 13),
                    ),
                  ),
                )
              else
                ...sightings.map(_sightingRow),
              const SizedBox(height: 20),
              Text(
                'Scan mode: LOW_POWER, foreground-only. RSSI values are '
                'EMA-smoothed (α 0.3). Strongest fresh sighting wins the '
                'vehicle binding at trip start.',
                style: TextStyle(color: labelText, fontSize: 12, height: 1.4),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _statusCard(VehicleBinding? binding) {
    final bound = binding != null;
    const green = Color(0xFF30D158);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bound ? green.withValues(alpha: 0.1) : cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: bound
              ? green.withValues(alpha: 0.4)
              : labelText.withValues(alpha: 0.15),
        ),
      ),
      child: Row(
        children: [
          Icon(
            bound ? Icons.directions_car_rounded : Icons.bluetooth_searching,
            color: bound ? green : labelText,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              bound
                  ? 'Would bind: Vehicle ${binding.vehicleId} '
                      '(fleet ${binding.fleetId}, '
                      '${binding.rssi.toStringAsFixed(0)} dBm)'
                  : 'No vehicle would be bound',
              style: TextStyle(
                  color: primaryText,
                  fontSize: 14,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  /// CDM pairing card. Paired = the app holds the companion-device
  /// background-exemption class (the One UI Doze countermeasure).
  Widget _companionCard() {
    final paired = _associations.isNotEmpty;
    const purple = Color(0xFFBF5AF2);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: paired ? purple.withValues(alpha: 0.08) : cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: paired
              ? purple.withValues(alpha: 0.4)
              : labelText.withValues(alpha: 0.15),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(paired ? Icons.verified_rounded : Icons.watch_rounded,
                color: paired ? purple : labelText, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                paired
                    ? 'Companion pairing ACTIVE'
                    : 'Companion pairing (Doze immunity test)',
                style: TextStyle(
                    color: primaryText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Text(
            paired
                ? 'Paired with: ${_associations.join(', ')}. The app now '
                    'holds the smartwatch-class background exemption. '
                    'Verify with a screen-off drive.'
                : 'Pairs the app with a DriveIn beacon via Android\'s '
                    'Companion Device Manager — the exemption class One UI '
                    'honors for smartwatches. One system dialog, once.',
            style: TextStyle(color: labelText, fontSize: 12, height: 1.4),
          ),
          if (_pairingError != null) ...[
            const SizedBox(height: 8),
            Text(_pairingError!,
                style: const TextStyle(
                    color: Color(0xFFFF6961), fontSize: 12)),
          ],
          const SizedBox(height: 12),
          Wrap(spacing: 10, runSpacing: 8, children: [
            ElevatedButton(
              onPressed: _pairingBusy ? null : () => _pair(),
              style: ElevatedButton.styleFrom(
                backgroundColor: purple.withValues(alpha: 0.9),
                foregroundColor: Colors.white,
                elevation: 0,
              ),
              child: Text(_pairingBusy
                  ? 'Scanning…'
                  : paired
                      ? 'Pair another'
                      : 'Pair beacon'),
            ),
            // Debug: pair with any device (Doze-immunity test without a
            // working beacon — see companion_device.dart).
            OutlinedButton(
              onPressed: _pairingBusy ? null : () => _pair(any: true),
              style: OutlinedButton.styleFrom(
                foregroundColor: purple,
                side: BorderSide(color: purple.withValues(alpha: 0.5)),
              ),
              child: const Text('Pair ANY device'),
            ),
            ..._associations.map((mac) => TextButton(
                  onPressed: () => _unpair(mac),
                  child: Text('Unpair ${mac.substring(mac.length - 5)}',
                      style: const TextStyle(
                          color: Color(0xFFFF6961), fontSize: 12)),
                )),
          ]),
        ],
      ),
    );
  }

  Widget _sightingRow(BeaconSighting s) {
    // Rough signal meter: -30 (touching) … -90 (far) → 1.0 … 0.0.
    final strength = ((s.rssi + 90) / 60).clamp(0.0, 1.0);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Vehicle ${s.vehicleId} · Fleet ${s.fleetId}',
                    style: TextStyle(
                        color: primaryText,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: strength,
                    minHeight: 5,
                    backgroundColor: labelText.withValues(alpha: 0.15),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      strength > 0.5
                          ? const Color(0xFF30D158)
                          : strength > 0.25
                              ? const Color(0xFFFF9F0A)
                              : const Color(0xFFFF453A),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Text('${s.rssi.toStringAsFixed(0)} dBm',
              style: TextStyle(
                  color: labelText,
                  fontSize: 13,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ],
      ),
    );
  }
}
