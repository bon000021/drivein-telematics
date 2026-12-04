import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:drivein/core/theme.dart';
import 'package:drivein/main.dart';
import 'package:drivein/screens/language_selection_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await themeNotifier.load();
    await localeNotifier.load();
  });

  testWidgets('DriveIn smoke test', (WidgetTester tester) async {
    // First-launch state lands on LanguageSelectionScreen, which is
    // plugin-free (no sqflite, no permissions, no maps). MainShell
    // would pull in sqflite via the home dashboard and the
    // flutter_test binding has no native sqflite plugin.
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeNotifier>.value(value: themeNotifier),
          ChangeNotifierProvider<LocaleNotifier>.value(value: localeNotifier),
        ],
        child: const DriveInApp(
          firstLaunchComplete: false,
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(LanguageSelectionScreen), findsOneWidget);
  });
}
