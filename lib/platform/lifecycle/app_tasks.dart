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
    for (final entry in _orderedEntries()) entry.task,
  ];

  List<({StartupTask task, int priority, String id})> _orderedEntries({
    bool logErrors = false,
  }) {
    final entries = <({StartupTask task, int priority, String id})>[];
    for (final task in List.of(_tasks)) {
      try {
        entries.add((task: task, priority: task.priority, id: task.id));
      } on Object catch (error) {
        if (logErrors) {
          _logger.w(
            'Startup task metadata failed (${task.runtimeType}): '
            '${error.runtimeType}',
          );
        }
      }
    }
    entries.sort(
      (a, b) => a.priority != b.priority
          ? a.priority.compareTo(b.priority)
          : a.id.compareTo(b.id),
    );
    return entries;
  }

  /// Runs the tasks one by one; a failing task (including a throwing
  /// `priority` or `id` getter) is logged and does not stop the remaining ones.
  Future<void> runAll() async {
    for (final entry in _orderedEntries(logErrors: true)) {
      try {
        await entry.task.run();
      } on Object catch (error) {
        _logger.w('Startup task "${entry.id}" failed: ${error.runtimeType}');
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

  /// Replays each task with pending work, one by one; a failing task
  /// (including a throwing `hasPendingWork` or `id` getter) is logged and does
  /// not stop the remaining ones. A task whose previous replay is still in
  /// flight is skipped until that replay finishes.
  Future<void> replayAll() async {
    for (final task in List.of(_tasks)) {
      String? taskId;
      var acquired = false;
      try {
        taskId = task.id;
        if (!task.hasPendingWork) continue;
        if (!_inFlight.add(taskId)) continue;
        acquired = true;
        await task.sync();
      } on Object catch (error) {
        final label = taskId ?? task.runtimeType.toString();
        _logger.w('Offline sync task "$label" failed: ${error.runtimeType}');
      } finally {
        if (acquired && taskId != null) {
          _inFlight.remove(taskId);
        }
      }
    }
  }
}
