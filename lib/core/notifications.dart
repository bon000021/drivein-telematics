// Local-notification plumbing. Owns the single shared
// FlutterLocalNotificationsPlugin instance and its one-time init hook.
//
// Kept in core/ so both main() (for bootstrap) and TripScreen (for the
// "looks like you're driving" prompt) can reach it without creating a
// cycle through main.dart.

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Process-wide plugin instance. Safe to access after [initNotifications]
/// has awaited in main().
final FlutterLocalNotificationsPlugin notifPlugin =
    FlutterLocalNotificationsPlugin();

Future<void> initNotifications() async {
  const android = AndroidInitializationSettings('@mipmap/ic_launcher');
  const ios = DarwinInitializationSettings(
    requestAlertPermission: false,
    requestBadgePermission: false,
    requestSoundPermission: false,
  );
  await notifPlugin
      .initialize(const InitializationSettings(android: android, iOS: ios));
}
