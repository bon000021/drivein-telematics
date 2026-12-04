// Mandatory-update gate. On app start and on every resume, MainShell
// calls [showUpdateGateIfNeeded] BEFORE the fleet-join and permission
// gates. If the backend's `min_supported_build` (migration 019,
// app_config table) is above this build's versionCode, a full-screen
// non-dismissible overlay blocks the app — same hard-gate pattern as
// the fleet-code screen (no back button, no barrier tap) — offering
// only "Update on Google Play".
//
// Fail-open by design: no network / timeout / missing config row →
// the gate silently passes. A driver in a dead zone must never be
// locked out of recording because a config fetch failed. The gate is
// for *deliberate* force-upgrades (breaking backend change, bad
// build), flipped by raising min_supported_build in SQL.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/secrets.dart';
import '../core/theme.dart';

/// Mirrors the overlay guards on the join-fleet / permissions gates.
bool _updateDialogShowing = false;

String _normalizedSupabaseBase() {
  var s = kSupabaseUrl.trim();
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.endsWith('/rest/v1')) {
    s = s.substring(0, s.length - '/rest/v1'.length);
  }
  return s;
}

/// Fetches `min_supported_build` from app_config. Returns null on ANY
/// failure (offline, timeout, table missing pre-019, row missing,
/// malformed) — null means "don't gate".
Future<int?> fetchMinSupportedBuild({http.Client? client}) async {
  if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) return null;
  final c = client ?? http.Client();
  try {
    final url = Uri.parse(
      '${_normalizedSupabaseBase()}/rest/v1/app_config'
      '?select=value&key=eq.min_supported_build',
    );
    final resp = await c.get(url, headers: {
      'apikey': kSupabaseAnonKey,
      'Authorization': 'Bearer $kSupabaseAnonKey',
    }).timeout(const Duration(seconds: 6));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
    final parsed = jsonDecode(resp.body);
    if (parsed is! List || parsed.isEmpty) return null;
    final value = (parsed.first as Map<String, dynamic>)['value'];
    return int.tryParse(value as String? ?? '');
  } catch (e) {
    debugPrint('fetchMinSupportedBuild: $e — failing open');
    return null;
  } finally {
    if (client == null) c.close();
  }
}

/// Blocks the app behind the update overlay when this build is below
/// the backend floor. Resolves immediately (without showing anything)
/// in the normal up-to-date / fail-open cases.
Future<void> showUpdateGateIfNeeded(BuildContext context) async {
  if (_updateDialogShowing) return;
  final minBuild = await fetchMinSupportedBuild();
  if (minBuild == null) return;
  final info = await PackageInfo.fromPlatform();
  final current = int.tryParse(info.buildNumber) ?? 0;
  if (current >= minBuild) return;
  if (!context.mounted) return;
  _updateDialogShowing = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.85),
      barrierDismissible: false,
      barrierLabel: 'Update required',
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, _, _) => const UpdateRequiredScreen(),
      transitionBuilder: (_, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(opacity: curved, child: child);
      },
    );
  } finally {
    // Only reachable if the dialog is somehow popped — the screen
    // itself never pops. Kept for symmetry with the other gates.
    _updateDialogShowing = false;
  }
}

class UpdateRequiredScreen extends StatelessWidget {
  const UpdateRequiredScreen({super.key});

  static final Uri _storeUri = Uri.parse(
      'https://play.google.com/store/apps/details?id=app.drivein.driver');

  Future<void> _openStore() async {
    // externalApplication routes market links into the Play app when
    // installed; the https form is a universal fallback either way.
    await launchUrl(_storeUri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final hi = context.watch<LocaleNotifier>().isHindi;
    return PopScope(
      canPop: false,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Material(
                color: const Color(0xFF0E1018),
                borderRadius: BorderRadius.circular(24),
                clipBehavior: Clip.antiAlias,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(24, 30, 24, 26),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: brandSaffron.withValues(alpha: 0.25),
                      width: 1,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.system_update_rounded,
                          color: brandSaffron, size: 34),
                      const SizedBox(height: 14),
                      Text(
                        hi ? 'अपडेट ज़रूरी है' : 'Update required',
                        style: GoogleFonts.inter(
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                          color: const Color(0xFFEEEEEE),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        hi
                            ? 'DriveIn का यह वर्ज़न अब सपोर्टेड नहीं है। जारी रखने के लिए Google Play से अपडेट करें — इसमें बस एक मिनट लगेगा।'
                            : 'This version of DriveIn is no longer '
                                'supported. Update from Google Play to '
                                'continue — it only takes a minute, and '
                                'your trips and settings are kept.',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          color: const Color(0xFF8E8E93),
                          height: 1.45,
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _openStore,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: brandSaffron,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(28),
                            ),
                          ),
                          child: Text(
                            hi ? 'Google Play पर अपडेट करें'
                                : 'Update on Google Play',
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
