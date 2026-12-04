import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/notifications.dart';
import 'core/prefs.dart';
import 'core/theme.dart';
import 'screens/language_selection_screen.dart';
import 'screens/main_shell.dart';
import 'services/upload/background_drain.dart';
import 'services/upload/driver_registration.dart';
import 'services/upload/fleet_identity.dart';
import 'services/upload/upload_worker.dart';

// ── App entry ─────────────────────────────────────────────────────────────────

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Inter is bundled at assets/google_fonts/. Disable runtime fetching so
  // google_fonts never tries fonts.gstatic.com — devices with no network
  // or DNS would otherwise raise SocketException on first text render.
  // If a weight is referenced but not bundled the call now throws a clear
  // "missing asset" error instead of silently going to the network.
  GoogleFonts.config.allowRuntimeFetching = false;
  await initNotifications();
  await themeNotifier.load();
  await localeNotifier.load();
  final prefs = await SharedPreferences.getInstance();
  final firstLaunchComplete =
      prefs.getBool(kFirstLaunchCompletePref) ?? false;
  // Fleet pipeline bootstrap. `loadFleetIdentity` mints a stable
  // driver_id on first launch (does nothing on subsequent launches).
  // Then fire one queue drain in the background so any trip queued
  // while the app was killed gets a chance to upload as soon as the
  // network is up. Both are fire-and-forget so they don't delay first
  // paint. The periodic 5-minute drain is set up inside DriveInApp.
  unawaited(loadFleetIdentity());
  unawaited(UploadWorker.instance.runOnce());
  // Retry the driver self-registration if the join-time POST failed
  // (offline blip, server error). No-op once the success flag is set
  // or when no fleet is joined yet.
  unawaited(ensureDriverRegistered());
  // Native background queue drainer. Schedules a periodic Android
  // JobScheduler task with NetworkType.connected so the OS wakes
  // UploadWorker exactly when connectivity returns — even if the
  // user has force-closed the app. Without this, the queue only
  // drains while the Dart isolate is alive (see comment above).
  // Fire-and-forget; failure just falls back to the in-app schedule.
  unawaited(initializeBackgroundDrain());
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeNotifier>.value(value: themeNotifier),
        ChangeNotifierProvider<LocaleNotifier>.value(value: localeNotifier),
      ],
      child: DriveInApp(
        firstLaunchComplete: firstLaunchComplete,
      ),
    ),
  );
}

class DriveInApp extends StatefulWidget {
  final bool firstLaunchComplete;
  const DriveInApp({
    super.key,
    required this.firstLaunchComplete,
  });

  @override
  State<DriveInApp> createState() => _DriveInAppState();
}

class _DriveInAppState extends State<DriveInApp> {
  // Periodic queue drain while the app is in the foreground. 5-minute
  // cadence per the fleet pipeline spec. Worker is connectivity-gated
  // and singleton-guarded, so this fires cheaply when offline / idle.
  Timer? _uploadTimer;

  @override
  void initState() {
    super.initState();
    _uploadTimer = Timer.periodic(
      const Duration(minutes: 5),
      (_) => UploadWorker.instance.runOnce(),
    );
  }

  @override
  void dispose() {
    _uploadTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.watch<ThemeNotifier>().isDark;
    final brightness = isDark ? Brightness.dark : Brightness.light;
    // Onboarding flow: language → welcome cinematic → CityZoom →
    // MainShell. Name + phone moved into the fleet-join gate (one
    // window with the code, 2026-07-13) — the standalone registration
    // screen is gone. The permissions explainer appears as a
    // translucent overlay on top of MainShell on first mount (handled
    // inside MainShell), so it's a one-shot but the home dashboard sits
    // in the background already.
    final Widget home = widget.firstLaunchComplete
        ? const MainShell()
        : const LanguageSelectionScreen();
    return MaterialApp(
      title: 'DriveIn',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: brightness,
        colorScheme: ColorScheme.fromSeed(
          seedColor: brandSaffron,
          brightness: brightness,
          surface: appBg,
          surfaceContainerHighest: cardBg,
        ),
        scaffoldBackgroundColor: appBg,
        useMaterial3: true,
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: appBg,
          surfaceTintColor: Colors.transparent,
          indicatorColor: brandSaffron.withValues(alpha: 0.15),
          elevation: 0,
          shadowColor: Colors.transparent,
          labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: s.contains(WidgetState.selected) ? brandSaffron : labelText,
          )),
          iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? brandSaffron : labelText,
            size: 22,
          )),
        ),
      ),
      home: home,
    );
  }
}
