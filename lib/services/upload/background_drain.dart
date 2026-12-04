// Background drain — wakes the upload queue when the app is closed.
//
// Without this, UploadWorker only runs while the Dart isolate is alive:
//   - app start (one-shot, lib/main.dart)
//   - every 5 minutes via Timer.periodic in DriveInApp.initState
//   - end of every trip (TripEngine.stop)
//   - manual "Flush now" dev button
//
// A driver who finishes a trip offline and then force-closes the app
// before connectivity returns would have the upload sit in SQLite
// indefinitely. Workmanager closes that gap — it schedules a native
// Android JobScheduler task with a NetworkType.connected constraint,
// so the OS wakes a fresh background isolate the moment connectivity
// is available and runs the drain callback.
//
// Two scheduling surfaces:
//   1. [scheduleBackgroundDrainPeriodic] — heartbeat registered once
//      at app start. 15-minute minimum interval (Android floor). Picks
//      up rows orphaned before workmanager was wired, or queued during
//      Doze windows when no trip-end fired.
//   2. [scheduleBackgroundDrainOneOff]  — fires after every trip end
//      via TripEngine.stop. ExistingWorkPolicy.replace means each new
//      trip's task supersedes the prior one's, keeping the queue at
//      most one task deep. Faster latency than the periodic — fires
//      within ~30 seconds of NetworkType.connected being satisfied.
//
// iOS support exists in workmanager but is best-effort
// (BGTaskScheduler is less reliable than Android's JobScheduler).
// For now this is Android-only; iOS users will still drain via the
// in-app 5-minute timer when they next open the app.

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import 'upload_worker.dart';

/// Stable task identifiers — used by both registration and cancellation.
/// Android's WorkManager uses `uniqueName` to dedupe pending work.
const String _kPeriodicDrainTask = 'drivein.drain.periodic';
const String _kOneOffDrainTask = 'drivein.drain.one_off';

/// Friendly task name shown in the WorkManager backend; same string is
/// passed to [Workmanager.executeTask] as `task`. We only run one kind
/// of work so the value doesn't matter much, but a stable string keeps
/// future routing simple.
const String _kDrainTaskName = 'drainUploadQueue';

/// Top-level callback Android's WorkManager hands the background
/// isolate. Must be top-level (or a static) and annotated with
/// `@pragma('vm:entry-point')` so AOT tree-shaking doesn't drop it.
///
/// Returning `true` tells WorkManager the task succeeded; `false`
/// asks for a retry with exponential backoff. We always return true
/// — UploadWorker has its own retry/backoff logic per row, so a "no
/// rows drained this pass" result isn't a task-level failure.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    debugPrint('background_drain: woke up for task=$task');
    try {
      final result = await UploadWorker.instance.runOnce();
      debugPrint('background_drain: ${result.summary}');
    } catch (e, st) {
      debugPrint('background_drain: failed $e\n$st');
    }
    return Future.value(true);
  });
}

/// Call once at app start. Idempotent — workmanager's
/// `registerPeriodicTask` with the same uniqueName replaces the prior
/// schedule rather than stacking.
Future<void> initializeBackgroundDrain() async {
  // workmanager 0.9.x deprecated the `isInDebugMode` parameter; debug
  // surfacing is now done via WorkmanagerDebug handlers if you want it.
  // For shipped builds we don't need it; the package's default silent
  // behaviour is what we want.
  await Workmanager().initialize(callbackDispatcher);
  await scheduleBackgroundDrainPeriodic();
}

/// Register the 15-min heartbeat. Constrained to network-available so
/// the OS doesn't burn battery waking us while offline.
Future<void> scheduleBackgroundDrainPeriodic() async {
  await Workmanager().registerPeriodicTask(
    _kPeriodicDrainTask,
    _kDrainTaskName,
    frequency: const Duration(minutes: 15),
    constraints: Constraints(networkType: NetworkType.connected),
    // workmanager 0.9.x split policies for periodic vs one-off tasks —
    // periodic uses ExistingPeriodicWorkPolicy, one-off uses
    // ExistingWorkPolicy. `keep` means an existing periodic with the
    // same uniqueName stays as-is on re-register; we re-call this on
    // every app start so the no-op is intentional.
    existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    backoffPolicy: BackoffPolicy.linear,
    backoffPolicyDelay: const Duration(minutes: 5),
  );
}

/// Schedule a one-off drain task. Designed to fire moments after the
/// device next has connectivity (or immediately if it already does).
/// Called from TripEngine.stop after the local row is enqueued, so a
/// trip recorded while offline gets a guaranteed wake-up the moment
/// the user's data turns back on — even if the app is force-closed
/// in between.
///
/// `ExistingWorkPolicy.replace` means a fresh trip supersedes any
/// still-queued earlier one-off task; keeps the queue at most one
/// task deep, which is what we want (the drain is idempotent — it
/// always pulls the full pending_uploads list anyway).
Future<void> scheduleBackgroundDrainOneOff() async {
  await Workmanager().registerOneOffTask(
    _kOneOffDrainTask,
    _kDrainTaskName,
    constraints: Constraints(networkType: NetworkType.connected),
    existingWorkPolicy: ExistingWorkPolicy.replace,
    backoffPolicy: BackoffPolicy.linear,
    backoffPolicyDelay: const Duration(minutes: 1),
  );
}

/// Cancel all scheduled drain tasks. Useful for tests + the dev
/// "Reset" button on the beta screen; not used in normal lifecycle.
Future<void> cancelBackgroundDrain() async {
  await Workmanager().cancelByUniqueName(_kPeriodicDrainTask);
  await Workmanager().cancelByUniqueName(_kOneOffDrainTask);
}
