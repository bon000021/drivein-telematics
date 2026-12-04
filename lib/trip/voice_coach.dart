// VoiceCoach: owns the FlutterTts instance and every spoken-feedback rule
// — the 4-second cooldown, learning-mode gating, harsh-event reactions,
// trip-start/end greetings, smooth-driving praise, junction nudge, and
// hourly break reminder. TripScreen only orchestrates: it constructs one
// instance, calls into it from sensor / timer paths, and disposes it.

import 'package:flutter_tts/flutter_tts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/db.dart';

class VoiceCoach {
  static const _kLearningModePref = 'learning_mode';

  final FlutterTts _tts = FlutterTts();
  DateTime? _lastSpokenTime;
  bool _learningMode = false;
  bool _disposed = false;

  // Learning-mode counters
  int _smoothDrivingSecs = 0;
  bool _smoothPraised = false;
  int _junctionUrbanSecs = 0;
  double _junctionRefSpeed = 0.0;

  bool get learningMode => _learningMode;

  Future<void> loadLearningMode() async {
    final prefs = await SharedPreferences.getInstance();
    _learningMode = prefs.getBool(_kLearningModePref) ?? false;
  }

  Future<void> initTts() async {
    await _tts.setLanguage('en-US');
    await _tts.setSpeechRate(0.5);
    await _tts.setVolume(1.0);
    await _tts.setPitch(1.0);
  }

  /// Resets per-trip learning-mode counters. Call from startTrip.
  void resetForNewTrip() {
    _smoothDrivingSecs = 0;
    _smoothPraised = false;
    _junctionUrbanSecs = 0;
    _junctionRefSpeed = 0.0;
  }

  /// Reacts to a harsh event (braking / acceleration / turn / speeding) with
  /// a coached message. No-op outside learning mode or within the 4-second
  /// cooldown. Resets the smooth-driving streak.
  void triggerVoiceFeedback(String eventType, int count) {
    if (!_learningMode || _disposed) return;

    final now = DateTime.now();
    if (_lastSpokenTime != null &&
        now.difference(_lastSpokenTime!).inSeconds < 4) {
      return;
    }

    // Any harsh event resets the smooth-driving counter.
    _smoothDrivingSecs = 0;
    _smoothPraised = false;

    String message = '';
    if (eventType == 'braking') {
      if (count == 3) {
        message = 'This is a pattern. Focus on following distance';
      } else {
        message = 'Brake earlier, increase following distance';
      }
    } else if (eventType == 'turn') {
      message = 'Slow before the turn, not during';
    } else if (eventType == 'speeding') {
      message = 'You are over the speed limit';
    } else if (eventType == 'acceleration') {
      if (count >= 3) message = 'Ease off the accelerator for smoother driving';
    }

    if (message.isNotEmpty) {
      _lastSpokenTime = now;
      _tts.speak(message);
    }
  }

  /// Spoken status cue when the engine triggers a mid-trip recalibration
  /// (typically after a phone reorientation that the gravity-EMA fast
  /// path has detected and settled on a new orientation). Bypasses
  /// [_learningMode] because this is a system event the driver should
  /// always know about — the visible 'Recalibrating…' badge appears
  /// 5-7 s after the user actually rotates the phone, by which time
  /// they've gone back to looking at the road. The voice cue carries
  /// the information without requiring eyes off the road. Bypasses the
  /// 4 s cooldown for the same reason — informational status, not
  /// coaching feedback. Updates [_lastSpokenTime] so subsequent voice
  /// messages still respect the cooldown.
  void speakRecalibrating() {
    if (_disposed) return;
    _lastSpokenTime = DateTime.now();
    _tts.speak('Recalibrating sensors');
  }

  /// Brief spoken confirmation when a trip is saved. UNLIKE
  /// [speakTripEndComparison] (verbose, learning-mode only), this is
  /// always-on: it's an accessibility win for drivers who don't read
  /// English/Hindi comfortably — they hear their score without looking.
  /// Kept to one short sentence so it doesn't talk over the summary
  /// screen's own affordances.
  void speakTripSaved(int score) {
    if (_disposed) return;
    _lastSpokenTime = DateTime.now();
    _tts.speak('Trip saved. Your score is $score.');
  }

  /// Spoken when a trip was too short to record (tap-Start-tap-Stop).
  /// Always-on for the same accessibility reason — the driver who
  /// can't read the SnackBar still learns the trip didn't count.
  void speakTripTooShort() {
    if (_disposed) return;
    _lastSpokenTime = DateTime.now();
    _tts.speak('Trip too short to record.');
  }

  Future<void> speakTripStartGreeting() async {
    if (!_learningMode || _disposed) return;
    await Future.delayed(const Duration(milliseconds: 600));
    final lastTrip = await DatabaseHelper.instance.getLastTrip();
    if (_disposed) return;
    String msg;
    if (lastTrip == null) {
      msg = 'Welcome. Lets work on smooth driving today.';
    } else {
      final braking  = lastTrip['harsh_braking']  as int;
      final turns    = lastTrip['sharp_turns']    as int;
      final speeding = lastTrip['speeding_count'] as int;
      if (braking > 0 && braking >= turns && braking >= speeding) {
        msg = 'Last trip, braking was your main challenge. Lets work on that today.';
      } else if (turns > 0 && turns >= speeding) {
        msg = 'Last trip had sharp turns. Remember to slow before, not during.';
      } else if (speeding > 0) {
        msg = 'Watch your speed today. Stay within the limit.';
      } else {
        msg = 'Great last trip. Lets keep up the smooth driving.';
      }
    }
    _lastSpokenTime = DateTime.now();
    _tts.speak(msg);
  }

  void speakTripEndComparison(int curScore, int curBraking, int curAccel, int curTurns) {
    DatabaseHelper.instance.getLastTrip().then((lastTrip) {
      if (_disposed) return;
      String msg;
      if (lastTrip == null) {
        msg = 'Good drive. Keep building your DriveIn score.';
      } else {
        final prevBraking = lastTrip['harsh_braking'] as int;
        final prevTurns   = lastTrip['sharp_turns']   as int;
        final prevScore   = lastTrip['score']         as int;
        if (curBraking < prevBraking && prevBraking > 0) {
          msg = 'Your braking improved today. Keep it up.';
        } else if (curTurns < prevTurns && prevTurns > 0) {
          msg = 'Your cornering was smoother than last trip.';
        } else if (curScore > prevScore) {
          msg = 'Your score improved. Well driven.';
        } else {
          msg = 'Consistent driving. Focus on smooth braking next trip.';
        }
      }
      _tts.speak(msg);
    });
  }

  /// 1 Hz tick from the trip timer. Handles smooth-driving praise (10 min
  /// streak), urban-junction nudge (25 s without slowing in 30–75 km/h band),
  /// and hourly break reminder. No-op outside learning mode.
  void tickLearningMode({
    required int secondsElapsed,
    required double currentSpeed,
  }) {
    if (!_learningMode || _disposed) return;

    // ── Smooth-driving praise (10 minutes without a harsh event) ──────
    _smoothDrivingSecs++;
    if (_smoothDrivingSecs >= 600 && !_smoothPraised) {
      _smoothPraised = true;
      final now = DateTime.now();
      final cooldownOk = _lastSpokenTime == null ||
          now.difference(_lastSpokenTime!).inSeconds >= 4;
      if (cooldownOk) {
        _lastSpokenTime = now;
        _tts.speak('Excellent control, keep this up');
      }
    }

    // ── Junction heuristic: urban speed not reducing ──────────────────
    // Fires if the driver stays at 30–75 km/h for 25 s without slowing.
    if (currentSpeed >= 30 && currentSpeed <= 75) {
      if (_junctionUrbanSecs == 0) _junctionRefSpeed = currentSpeed;
      _junctionUrbanSecs++;
      if (_junctionUrbanSecs >= 25 &&
          (currentSpeed - _junctionRefSpeed).abs() < 8) {
        final now = DateTime.now();
        final cooldownOk = _lastSpokenTime == null ||
            now.difference(_lastSpokenTime!).inSeconds >= 4;
        if (cooldownOk) {
          _lastSpokenTime = now;
          _tts.speak('Ease off, junction ahead');
        }
        // Reset so it can fire again after another 25 s
        _junctionUrbanSecs = 0;
        _junctionRefSpeed = currentSpeed;
      }
    } else {
      _junctionUrbanSecs = 0;
    }

    // ── Hour reminder (learning mode) ─────────────────────────────────
    if (secondsElapsed > 0 && secondsElapsed % 3600 == 0) {
      final hours = secondsElapsed ~/ 3600;
      _tts.speak(
        'You have been driving for '
        '${hours == 1 ? "one hour" : "$hours hours"}. '
        'Consider taking a short break.',
      );
    }
  }

  /// Crash alert always speaks regardless of learning-mode setting.
  void crashAlert() {
    if (_disposed) return;
    _tts.speak(
        'Crash detected. Are you okay? Pull over if it is safe to do so.');
  }

  /// Spoken once on arrival regardless of learning-mode setting. Caller is
  /// responsible for ensuring the announcement only fires a single time per
  /// trip (e.g. by tracking an `_arrivedAnnounced` flag).
  void announceArrival() {
    if (_disposed) return;
    _lastSpokenTime = DateTime.now();
    _tts.speak('You have arrived at your destination.');
  }

  void dispose() {
    _disposed = true;
    _tts.stop();
  }
}
