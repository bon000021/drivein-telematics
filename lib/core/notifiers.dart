// Global ValueNotifiers shared between the runtime trip screen and the beta
// testing screen. Kept as top-level singletons rather than passed through
// widget constructors because the beta panel is a peer, not a child, of the
// trip screen — so InheritedWidget-style plumbing would require lifting state
// higher than either. For V1 this is pragmatic; revisit when we need cross-
// widget state in more than one place.

import 'package:flutter/foundation.dart';

final ValueNotifier<Map<String, double>> betaSensorNotifier =
    ValueNotifier<Map<String, double>>({
  'accelX': 0.0,
  'accelY': 0.0,
  'accelZ': 0.0,
  'gyroZ': 0.0,
  'speed': 0.0,
  'relX': 0.0,
  'relY': 0.0,
});

final ValueNotifier<bool> betaTripActiveNotifier = ValueNotifier<bool>(false);
final ValueNotifier<String> betaEventNotifier = ValueNotifier<String>('');
final ValueNotifier<int> betaScoreNotifier = ValueNotifier<int>(100);
