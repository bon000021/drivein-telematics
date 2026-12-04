// Covers the first-launch onboarding flow. The standalone
// RegistrationScreen was removed 2026-07-13 (name + phone moved into
// the fleet-join gate's one-window form), so the flow is now:
// Language → Intro cinematic → CityZoom → MainShell. These tests pin
// that contract.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:drivein/core/prefs.dart';
import 'package:drivein/core/theme.dart';
import 'package:drivein/main.dart';
import 'package:drivein/screens/intro_screen.dart';
import 'package:drivein/screens/language_selection_screen.dart';

Widget _wrap({required bool firstLaunchComplete}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<ThemeNotifier>.value(value: themeNotifier),
      ChangeNotifierProvider<LocaleNotifier>.value(value: localeNotifier),
    ],
    child: DriveInApp(firstLaunchComplete: firstLaunchComplete),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    // Reset prefs AND the top-level singleton notifiers — the locale
    // notifier persists across tests, so a Hindi pick in one test
    // contaminates the next test's intro-screen render.
    SharedPreferences.setMockInitialValues({});
    await themeNotifier.load();
    await localeNotifier.set(AppLanguage.en);
    await localeNotifier.load();
  });

  testWidgets('first launch lands on language picker', (tester) async {
    await tester.pumpWidget(_wrap(firstLaunchComplete: false));
    await tester.pump();

    expect(find.byType(LanguageSelectionScreen), findsOneWidget);
    expect(find.text('Choose your language'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    expect(find.text('हिंदी'), findsOneWidget);
  });

  testWidgets('picking English advances straight to the cinematic',
      (tester) async {
    await tester.pumpWidget(_wrap(firstLaunchComplete: false));
    await tester.pump();

    await tester.tap(find.text('English'));
    // Don't pumpAndSettle — the cinematic runs a 24.5 s controller.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(find.byType(IntroScreen), findsOneWidget);
    expect(find.byType(LanguageSelectionScreen), findsNothing);
  });

  testWidgets('picking Hindi persists locale and shows the Hindi cinematic',
      (tester) async {
    await tester.pumpWidget(_wrap(firstLaunchComplete: false));
    await tester.pump();

    await tester.tap(find.text('हिंदी'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(localeNotifier.isHindi, isTrue);
    expect(find.byType(IntroScreen), findsOneWidget);
  });

  // Note: the case `firstLaunchComplete=true → MainShell` (i.e. all
  // subsequent launches skip every onboarding screen) is the most
  // important contract but isn't covered as a widget test here, because
  // mounting MainShell in the flutter_test binding trips sqflite (no
  // native plugin). The routing is a 3-line conditional in `main.dart`.

  testWidgets('Skip on the cinematic flips the first-launch pref',
      (tester) async {
    await tester.pumpWidget(_wrap(firstLaunchComplete: false));
    await tester.pump();
    await tester.tap(find.text('English'));
    // Avoid pumpAndSettle — the cinematic runs a 24.5 s
    // AnimationController and pumpAndSettle's 10 s ceiling would expire
    // before it settles. Pump in explicit windows instead.
    await tester.pump(); // mount
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.byType(IntroScreen), findsOneWidget);
    expect(find.text('India is home.'), findsOneWidget);

    // Skip pill is gated behind a 1.5 s reveal + 400 ms AnimatedOpacity
    // fade. Pump past both so it's tappable.
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Skip'), findsOneWidget);

    await tester.tap(find.text('Skip'));
    // Don't settle past the post-skip push — the next route drags in
    // plugins the test binding doesn't have. Just allow the async
    // SharedPreferences write to complete.
    await tester.pump(const Duration(milliseconds: 50));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(kFirstLaunchCompletePref), isTrue);
  });
}
