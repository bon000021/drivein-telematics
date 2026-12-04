// Permissions explainer shown as a translucent overlay over MainShell.
// Walks through every permission DriveIn requires, lets the user grant
// each inline, and reassures them that location is only recorded while
// a trip is actually running.
//
// **Required steps: Location, Background location, Notifications,
// Battery optimisation.** Continue stays disabled and the overlay
// stays on screen until every one is granted. (The OEM kill-list tile
// was removed 2026-06-20 — see note below the imports.)
//
// **Why battery optimisation is required (added 2026-05-28 after the
// Doze diagnostic from real-driving CSVs):** even with our
// PARTIAL_WAKE_LOCK held during a trip, aggressive OEM kill lists
// (Samsung One UI Never-sleeping, Xiaomi MIUI Auto-start, Oppo/Realme
// ColorOS Startup-apps, Vivo Funtouch Background-startup) will still
// suspend the Dart isolate when the screen locks unless the app is
// explicitly whitelisted. The standard ignoreBatteryOptimizations
// whitelist covers stock Android; Samsung/Xiaomi/Oppo/Vivo get a
// secondary "Open OEM settings" affordance for the separate kill list.
//
// **Background location: Required again as of 2026-06-15 — the fourth
// flip on this permission, and the data is now decisive.** History:
// Optional (pre-2026-05-27) → 9-15 min gaps → Required (2026-05-27) →
// fixed → demoted to whileInUse (2026-06-03, regulatory posture) →
// Android 13 lost ~20 min of EVERY trip (2026-06-15) → Required again.
//
// Why whileInUse fails pre-Android-14: the "foreground service +
// FOREGROUND_SERVICE_LOCATION counts as in-use" rule that justified
// the demotion is an Android 14 (API 34) behaviour. On Android 11-13
// the OS gates background location OUTPUT on ACCESS_BACKGROUND_LOCATION
// regardless of the foreground service running — battery whitelist +
// Unrestricted keep the process alive but the OS still withholds
// location. Verified empirically on an Android 13 One UI 5 device.
//
// Held Required on ALL versions for now. The "Android 14+ doesn't need
// it" hypothesis is plausible but UNVERIFIED — once confirmed on a real
// Android 14 device, gate the requirement on
// NativePermissionSettings.androidSdkInt() < 34 (the bridge is already
// wired). Regulatory posture (DPDP / Play background-location review)
// is handled by consent disclosure, not by dropping the capability —
// trip recording is an approved background-location use case.
//
// **Re-shows on rescindment.** The source of truth is the OS's actual
// permission state, not a "have we shown this once" pref. MainShell
// re-checks on every app resume; if ANY required permission was revoked
// in system settings while the app was backgrounded, the overlay
// re-appears with the missing one re-marked Required.

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../services/battery_optimization/battery_optimization.dart';
import '../services/permissions/native_permission_settings.dart';

// NB: the OEM kill-list tile (Samsung "Never sleeping apps" / Xiaomi
// auto-start / etc.) was removed 2026-06-20. It was unusable on
// sideloaded Samsung builds (the app doesn't appear in the add-list —
// only Play-installed apps do), and background location being Required
// again is the actual Doze fix. The BatteryOptimization service keeps
// its OEM methods (getOemFamily / openOemSettings) for an easy
// re-enable once the pilot ships via the Play Store, where the list is
// addable. Only the standard ignoreBatteryOptimizations whitelist tile
// remains in this screen.

/// Process-wide guard so resume + initState callbacks can't stack two
/// dialogs on top of each other. Flipped true while the dialog is on
/// screen, false after it dismisses.
bool _permissionsDialogShowing = false;

/// True if every REQUIRED permission is currently granted: Location,
/// Background location, Notifications, Battery optimisation.
///
/// **Background location is Required again as of 2026-06-15** after an
/// Android 13 drive lost ~20 min of every trip on whileInUse-only.
/// Held unconditionally for now — the "Android 14+ doesn't need it"
/// hypothesis is unverified; once confirmed on a real Android 14
/// device, gate this on [NativePermissionSettings.androidSdkInt] <
/// [_kAndroid14Sdk] (the bridge is already wired). See file header.
Future<bool> _allRequiredGranted() async {
  final results = await Future.wait([
    Geolocator.checkPermission(),
    Permission.notification.status,
    BatteryOptimization.isWhitelisted(),
    Permission.locationAlways.status,
  ]);
  final loc = results[0] as LocationPermission;
  final notif = results[1] as PermissionStatus;
  final battery = results[2] as bool;
  final bgLoc = results[3] as PermissionStatus;
  final locGranted = loc == LocationPermission.always ||
      loc == LocationPermission.whileInUse;
  return locGranted && bgLoc.isGranted && notif.isGranted && battery;
}

/// Open the explainer if any required permission is missing. No-op when
/// every required permission is already granted, or when the dialog is
/// already on screen. Call from MainShell on initState (post-frame) and
/// on every app-resume.
Future<void> showPermissionsScreenIfNeeded(BuildContext context) async {
  if (_permissionsDialogShowing) return;
  if (await _allRequiredGranted()) return;
  if (!context.mounted) return;
  _permissionsDialogShowing = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      // Translucent fade between MainShell and the sheet. Not dismissable
      // by tap — the only exit is granting all required permissions.
      barrierColor: Colors.black.withValues(alpha: 0.72),
      barrierDismissible: false,
      barrierLabel: 'Permissions',
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, _, _) => const PermissionsScreen(),
      transitionBuilder: (_, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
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
    );
  } finally {
    _permissionsDialogShowing = false;
  }
}

class PermissionsScreen extends StatefulWidget {
  const PermissionsScreen({super.key});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

enum _PermissionState { unknown, granted, denied, permanentlyDenied }

class _PermissionsScreenState extends State<PermissionsScreen>
    with WidgetsBindingObserver {
  _PermissionState _location = _PermissionState.unknown;
  _PermissionState _backgroundLocation = _PermissionState.unknown;
  _PermissionState _notifications = _PermissionState.unknown;
  _PermissionState _battery = _PermissionState.unknown;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Re-check status when the app returns to foreground. The user almost
  /// certainly went to Settings to flip a denied-forever toggle, and we
  /// want the green check to appear when they come back.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final results = await Future.wait([
      Geolocator.checkPermission(),
      Permission.notification.status,
      BatteryOptimization.isWhitelisted(),
      Permission.locationAlways.status,
    ]);
    if (!mounted) return;
    setState(() {
      _location = _mapGeolocator(results[0] as LocationPermission);
      _notifications = _mapPermission(results[1] as PermissionStatus);
      // Battery whitelist has no "permanently denied" state from the
      // system — it's just a boolean. Mark denied when not whitelisted
      // so the tile renders the Allow button.
      _battery = (results[2] as bool)
          ? _PermissionState.granted
          : _PermissionState.denied;
      _backgroundLocation = _mapPermission(results[3] as PermissionStatus);
    });
  }

  _PermissionState _mapGeolocator(LocationPermission p) {
    switch (p) {
      case LocationPermission.always:
      case LocationPermission.whileInUse:
        return _PermissionState.granted;
      case LocationPermission.denied:
        return _PermissionState.denied;
      case LocationPermission.deniedForever:
        return _PermissionState.permanentlyDenied;
      case LocationPermission.unableToDetermine:
        return _PermissionState.unknown;
    }
  }

  _PermissionState _mapPermission(PermissionStatus s) {
    if (s.isGranted) return _PermissionState.granted;
    if (s.isPermanentlyDenied) return _PermissionState.permanentlyDenied;
    if (s.isDenied) return _PermissionState.denied;
    return _PermissionState.unknown;
  }

  Future<void> _requestLocation() async {
    final current = await Geolocator.checkPermission();
    if (current == LocationPermission.deniedForever) {
      // Land directly on the app's Permissions section via the native
      // deep-link instead of openAppSettings(). Saves a tap on stock
      // Android / Pixel / modern Samsung; falls back to app-info on
      // OEMs that reject the deeper intent.
      await NativePermissionSettings.openLocationPermissionPage();
    } else {
      // First-time grant flow — Geolocator pops the OS's whileInUse
      // dialog. Background ("Allow all the time") is requested as its
      // own step in [_requestBackgroundLocation].
      await Geolocator.requestPermission();
    }
    await _refresh();
  }

  /// Background-location request. Android 10+ requires foreground
  /// location granted first, then "Allow all the time" — which on
  /// Android 11+ can only be granted from Settings, not an in-app
  /// dialog, so we deep-link there. Re-promoted to Required 2026-06-15
  /// after Android 13 lost ~20 min of every trip on whileInUse alone.
  Future<void> _requestBackgroundLocation() async {
    final fg = await Geolocator.checkPermission();
    if (fg == LocationPermission.denied ||
        fg == LocationPermission.deniedForever) {
      await _requestLocation();
    }
    final result = await Permission.locationAlways.request();
    if (result.isPermanentlyDenied || result.isDenied) {
      // Android 11+ never shows the "Allow all the time" upgrade as an
      // in-app dialog — it's settings-only. Deep-link to the app's
      // Permissions page where the user picks it manually.
      await NativePermissionSettings.openLocationPermissionPage();
    }
    await _refresh();
  }

  Future<void> _requestNotifications() async {
    final result = await Permission.notification.request();
    if (result.isPermanentlyDenied) {
      await openAppSettings();
    }
    await _refresh();
  }

  /// Battery-optimisation action: pops the standard Android "Allow
  /// {app} to ignore battery optimisations?" dialog (the
  /// ignoreBatteryOptimizations whitelist). The OEM-specific kill-list
  /// step that used to live alongside this was removed 2026-06-20 —
  /// see the note at the top of the file.
  Future<void> _requestBatteryWhitelist() async {
    await BatteryOptimization.requestWhitelist();
    await _refresh();
  }

  /// True when every required permission is currently granted.
  bool get _allGranted {
    if (_location != _PermissionState.granted) return false;
    if (_backgroundLocation != _PermissionState.granted) return false;
    if (_notifications != _PermissionState.granted) return false;
    if (_battery != _PermissionState.granted) return false;
    return true;
  }

  void _continue() {
    // OS state is the source of truth — the Continue button is gated on
    // `_allGranted`, so by the time we get here every required permission
    // has been granted. No prefs to flip; on next launch the same
    // permission check will short-circuit `showPermissionsScreenIfNeeded`
    // and the overlay won't reappear unless something gets revoked.
    if (!_allGranted) return;
    Navigator.of(context).pop();
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final hi = context.watch<LocaleNotifier>().isHindi;
    // Centered sheet over the dialog's translucent backdrop. We bound
    // the height to ~88% of viewport so MainShell peeks through at the
    // edges — that's the visual cue that you're still inside the app,
    // just looking through a panel.
    final media = MediaQuery.of(context);
    final maxH = media.size.height * 0.88;
    // canPop: false swallows Android system back so the user can't
    // bypass the required-permissions gate. barrierDismissible on
    // showGeneralDialog only handles barrier-tap.
    return PopScope(
      canPop: false,
      child: SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH, maxWidth: 480),
            child: Material(
              color: const Color(0xFF0E1018),
              borderRadius: BorderRadius.circular(24),
              clipBehavior: Clip.antiAlias,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: const Color(0xFF6E93C8).withValues(alpha: 0.18),
                    width: 1,
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        padding:
                            const EdgeInsets.fromLTRB(20, 24, 20, 12),
                        children: [
                          _header(hi),
                          const SizedBox(height: 24),
                          _privacyReassurance(hi),
                          const SizedBox(height: 24),
                          _PermissionTile(
                            icon: Icons.location_on_rounded,
                            title: hi ? 'लोकेशन' : 'Location',
                            description: hi
                                ? 'आपकी यात्रा का रास्ता दर्ज करने और तीखे ब्रेक/मोड़ पकड़ने के लिए ज़रूरी।'
                                : 'Required to record your route and detect harsh braking, acceleration, and turns.',
                            state: _location,
                            onRequest: _requestLocation,
                            hi: hi,
                          ),
                          const SizedBox(height: 10),
                          _PermissionTile(
                            icon: Icons.my_location_rounded,
                            title: hi
                                ? 'बैकग्राउंड लोकेशन'
                                : 'Background location',
                            description: hi
                                ? 'स्क्रीन बंद होने पर भी यात्रा रिकॉर्ड होती रहे — सेटिंग्स में "हमेशा अनुमति दें" चुनें। इसके बिना आधी यात्रा छूट जाती है।'
                                : 'Keeps recording when your screen is off — choose "Allow all the time". Without this, half of each trip is lost on many phones.',
                            state: _backgroundLocation,
                            onRequest: _requestBackgroundLocation,
                            hi: hi,
                          ),
                          const SizedBox(height: 10),
                          _PermissionTile(
                            icon: Icons.notifications_rounded,
                            title: hi ? 'सूचनाएँ' : 'Notifications',
                            description: hi
                                ? 'चलती हुई यात्रा का अलर्ट और यात्रा-समाप्ति की सूचना दिखाने के लिए।'
                                : 'Show the trip-in-progress notification and alert you when a trip ends.',
                            state: _notifications,
                            onRequest: _requestNotifications,
                            hi: hi,
                          ),
                          const SizedBox(height: 10),
                          _PermissionTile(
                            icon: Icons.battery_charging_full_rounded,
                            title: hi
                                ? 'बैटरी ऑप्टिमाइज़ेशन'
                                : 'Battery optimisation',
                            description: hi
                                ? 'फ़ोन के स्टैंडर्ड बैटरी सेविंग से ऐप को बाहर रखें ताकि स्क्रीन बंद होते ही ट्रिप रुक न जाए।'
                                : 'Stop the phone from pausing DriveIn during a trip. Tap Allow to add DriveIn to the standard Android battery-optimisation whitelist.',
                            state: _battery,
                            onRequest: _requestBatteryWhitelist,
                            hi: hi,
                          ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                    Padding(
                      padding:
                          const EdgeInsets.fromLTRB(20, 4, 20, 18),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          // Disabled until every required permission is
                          // granted. The label flips to a gentle prompt
                          // so the user knows why they can't proceed.
                          onPressed: _allGranted ? _continue : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: brandSaffron,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor:
                                brandSaffron.withValues(alpha: 0.18),
                            disabledForegroundColor:
                                Colors.white.withValues(alpha: 0.55),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                                vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(28),
                            ),
                          ),
                          child: Text(
                            _allGranted
                                ? (hi ? 'जारी रखें' : 'Continue')
                                : (hi
                                    ? 'सभी अनुमतियाँ चाहिए'
                                    : 'All permissions required'),
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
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

  Widget _header(bool hi) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          hi ? 'शुरू करने से पहले' : 'Before we start',
          style: GoogleFonts.inter(
            fontSize: 28,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.6,
            color: const Color(0xFFEEEEEE),
            height: 1.1,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          hi
              ? 'DriveIn को आपकी यात्रा स्कोर करने के लिए कुछ अनुमतियाँ चाहिए।'
              : 'A couple of permissions DriveIn needs to score your trips accurately.',
          style: GoogleFonts.inter(
            fontSize: 14,
            color: const Color(0xFF8E8E93),
            height: 1.4,
          ),
        ),
      ],
    );
  }

  /// Privacy reassurance block — load-bearing per the user's ask: "make
  /// sure in the permission information page, that their location will
  /// only be recorded during the trip." Sits ABOVE the permission tiles
  /// so a hesitant user sees the privacy promise before the asks.
  Widget _privacyReassurance(bool hi) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141C2C).withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
          width: 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF30D158).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.shield_rounded,
              color: Color(0xFF30D158),
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hi ? 'आपकी निजता' : 'Your privacy',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFFEEEEEE),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  hi
                      ? 'आपकी लोकेशन सिर्फ़ उसी समय दर्ज होती है जब कोई यात्रा चल रही हो — कभी और नहीं। सारा डेटा इसी फ़ोन में रहता है।'
                      : 'Your location is recorded only while a trip is running — never otherwise. All trip data stays on this device.',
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
    );
  }
}

class _PermissionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final _PermissionState state;
  final Future<void> Function() onRequest;
  final bool hi;

  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.description,
    required this.state,
    required this.onRequest,
    required this.hi,
  });

  @override
  Widget build(BuildContext context) {
    final granted = state == _PermissionState.granted;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: granted
            ? const Color(0xFF30D158).withValues(alpha: 0.06)
            : const Color(0xFF141C2C).withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: granted
              ? const Color(0xFF30D158).withValues(alpha: 0.55)
              : const Color(0xFF6E93C8).withValues(alpha: 0.18),
          width: granted ? 1.4 : 1.0,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: granted
                  ? const Color(0xFF30D158).withValues(alpha: 0.18)
                  : const Color(0xFF6EA8FF).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              icon,
              color: granted
                  ? const Color(0xFF30D158)
                  : const Color(0xFF6EA8FF),
              size: 22,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFFEEEEEE),
                        ),
                      ),
                    ),
                    _statusBadge(),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: const Color(0xFF8E8E93),
                    height: 1.4,
                  ),
                ),
                if (!granted) ...[
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: onRequest,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: brandSaffron,
                      side: BorderSide(
                        color: brandSaffron.withValues(alpha: 0.55),
                        width: 1.0,
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                    child: Text(
                      _actionLabel(),
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _actionLabel() {
    // "Open Settings" when the system won't show the prompt anymore
    // (denied-forever or, for background location on Android, ever).
    final settingsBound = state == _PermissionState.permanentlyDenied;
    if (settingsBound) return hi ? 'सेटिंग्स खोलें' : 'Open Settings';
    return hi ? 'अनुमति दें' : 'Allow';
  }

  Widget _statusBadge() {
    if (state == _PermissionState.granted) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.check_circle_rounded,
              color: Color(0xFF30D158), size: 18),
          const SizedBox(width: 4),
          Text(
            hi ? 'मिल गया' : 'Granted',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF30D158),
            ),
          ),
        ],
      );
    }
    // Required pill — small all-caps amber chip. Stays visible until
    // the permission flips to granted, so a rescinded permission
    // re-marks itself the moment the user comes back from system
    // Settings.
    const pillColor = Color(0xFFFF9F0A);
    const pillTextColor = Color(0xFFFFB860);
    final label = hi ? 'ज़रूरी' : 'REQUIRED';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: pillColor.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: pillColor.withValues(alpha: 0.55),
          width: 0.6,
        ),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.6,
          color: pillTextColor,
        ),
      ),
    );
  }
}
