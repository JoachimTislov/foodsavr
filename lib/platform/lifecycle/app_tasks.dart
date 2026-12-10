/// Multi-bound startup and offline-sync tasks (D13, ADR 0013).
///
/// A plugin registers itself as a `StartupTask` or an `OfflineSyncTask`
/// binding and is picked up by `getIt.getAll` in the composition root; no
/// central service needs to know it. Both runners are fail-soft: one broken
/// plugin is logged and skipped, never blocking the rest.
library;

import 'package:logger/logger.dart';

/// One piece of work to run before the app is usable.
abstract interface class StartupTask {
  /// Identifies the task in logs; no user data.
  String get id;

  /// Lower runs earlier; ties break alphabetically by [id].
  int get priority => 0;

  Future<void> run();
}

/// One kind of work that piles up while offline and replays when a connection
/// returns.
abstract interface class OfflineSyncTask {
  /// Identifies the task in logs; no user data.
  String get id;

  /// Whether the task currently holds queued work; a task without work is
  /// skipped instead of run.
  bool get hasPendingWork;

  Future<void> sync();
}

/// Runs every [StartupTask] in deterministic `(priority, id)` order.
class StartupTaskRunner {
  StartupTaskRunner(Iterable<StartupTask> tasks, this._logger)
    : _tasks = List.of(tasks);

  final List<StartupTask> _tasks;
  final Logger _logger;

  /// The tasks in the order [runAll] executes them.
  List<StartupTask> get ordered => [
    ..._tasks..sort(
      (a, b) => a.priority != b.priority
          ? a.priority.compareTo(b.priority)
          : a.id.compareTo(b.id),
    ),
  ];

  /// Runs the tasks one by one; a failing task is logged and does not stop
  /// the remaining ones.
  Future<void> runAll() async {
    for (final task in ordered) {
      try {
        await task.run();
      } on Object catch (error, stackTrace) {
        _logger.w(
          'Startup task "${task.id}" failed: ${error.runtimeType}: $error',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }
  }
}

/// Replays every [OfflineSyncTask] that has pending work.
class OfflineSyncRunner {
  OfflineSyncRunner(Iterable<OfflineSyncTask> tasks, this._logger)
    : _tasks = List.of(tasks);

  final List<OfflineSyncTask> _tasks;
  final Logger _logger;

  /// The ids of the tasks currently replaying, so an overlapping run skips
  /// them instead of running them twice.
  final Set<String> _inFlight = {};

  /// Replays each task with pending work, one by one; a failing task is
  /// logged and does not stop the remaining ones. A task whose previous
  /// replay is still in flight is skipped until that replay finishes.
  Future<void> replayAll() async {
    for (final task in List.of(_tasks)) {
      if (!task.hasPendingWork) continue;
      if (!_inFlight.add(task.id)) continue;
      try {
        await task.sync();
      } on Object catch (error, stackTrace) {
        _logger.w(
          'Offline sync task "${task.id}" failed: '
          '${error.runtimeType}: $error',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        _inFlight.remove(task.id);
      }
    }
  }
}
