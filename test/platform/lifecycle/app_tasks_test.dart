import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/lifecycle/app_tasks.dart';
import 'package:logger/logger.dart';

class _RecordingOutput extends LogOutput {
  final messages = <String>[];

  @override
  void output(OutputEvent event) => messages.add(event.lines.join(' '));
}

Logger _logger(_RecordingOutput output) =>
    Logger(filter: ProductionFilter(), level: Level.all, output: output);

class _SilentOutput extends LogOutput {
  @override
  void output(OutputEvent event) {}
}

Logger get _silentLogger => Logger(
  filter: ProductionFilter(),
  level: Level.off,
  output: _SilentOutput(),
);

class _FakeStartupTask implements StartupTask {
  _FakeStartupTask(this.id, {this.priority = 0, this.error, this.log});

  @override
  final String id;

  @override
  final int priority;

  final Object? error;

  final List<String>? log;

  final ran = <String>[];

  @override
  Future<void> run() async {
    log?.add(id);
    ran.add(id);
    if (error != null) throw error!;
  }
}

class _FakeSyncTask implements OfflineSyncTask {
  _FakeSyncTask(this.id, {this.pending = true, this.throws = false, this.gate});

  @override
  final String id;

  final bool throws;

  final Completer<void>? gate;

  bool pending;

  final syncStarts = <String>[];

  @override
  bool get hasPendingWork => pending;

  @override
  Future<void> sync() async {
    syncStarts.add(id);
    if (gate != null) await gate!.future;
    if (throws) throw StateError('sync boom');
    pending = false;
  }
}

void main() {
  group('StartupTaskRunner', () {
    test('runs tasks in (priority, id) order', () async {
      final runOrder = <String>[];
      final tasks = [
        _FakeStartupTask('zulu', log: runOrder),
        _FakeStartupTask('alpha', priority: 2, log: runOrder),
        _FakeStartupTask('yankee', priority: 1, log: runOrder),
        _FakeStartupTask('bravo', priority: 1, log: runOrder),
      ];
      final runner = StartupTaskRunner(tasks, _silentLogger);

      await runner.runAll();

      expect(runOrder, ['zulu', 'bravo', 'yankee', 'alpha']);
    });

    test('exposes the deterministic order before running', () {
      final tasks = [
        _FakeStartupTask('beta', priority: 1),
        _FakeStartupTask('alpha', priority: 1),
        _FakeStartupTask('alpha', priority: 0),
      ];
      final runner = StartupTaskRunner(tasks, _silentLogger);

      expect(runner.ordered.map((task) => task.id).toList(), [
        'alpha',
        'alpha',
        'beta',
      ]);
    });

    test('a failing task is logged and the rest still run', () async {
      final logs = _RecordingOutput();
      final tasks = [
        _FakeStartupTask('first', error: StateError('boom')),
        _FakeStartupTask('second'),
      ];
      final runner = StartupTaskRunner(tasks, _logger(logs));

      await runner.runAll();

      expect(tasks[0].ran, ['first']);
      expect(tasks[1].ran, ['second']);
      expect(logs.messages, contains(contains('first')));
      expect(logs.messages, everyElement(contains('StateError')));
    });

    test('a throwing priority getter is logged and skipped', () async {
      final logs = _RecordingOutput();
      final healthy = _FakeStartupTask('healthy');
      final runner = StartupTaskRunner([
        _ThrowingPriorityTask(),
        healthy,
      ], _logger(logs));

      await runner.runAll();

      expect(healthy.ran, ['healthy']);
      expect(logs.messages, contains(contains('StateError')));
    });
  });

  group('OfflineSyncRunner', () {
    test('runs every task with pending work', () async {
      final busy = _FakeSyncTask('busy');
      final idle = _FakeSyncTask('idle', pending: false);
      final runner = OfflineSyncRunner([busy, idle], _silentLogger);

      await runner.replayAll();

      expect(busy.syncStarts, ['busy']);
      expect(idle.syncStarts, isEmpty, reason: 'idle tasks are skipped');
    });

    test('a task in flight is skipped by an overlapping run', () async {
      final gate = Completer<void>();
      final task = _FakeSyncTask('gated', gate: gate);
      final runner = OfflineSyncRunner([task], _silentLogger);

      final first = runner.replayAll();
      // Overlapping trigger, as a resume during a periodic replay.
      final second = runner.replayAll();

      expect(task.syncStarts, ['gated'], reason: 'the second run skips it');

      gate.complete();
      await Future.wait([first, second]);
      expect(task.syncStarts, ['gated']);
    });

    test('a task syncs again on the next run once it finishes', () async {
      final task = _FakeSyncTask('once');
      final runner = OfflineSyncRunner([task], _silentLogger);

      await runner.replayAll();
      task.pending = true;
      await runner.replayAll();

      expect(task.syncStarts, ['once', 'once']);
    });

    test('a failing task is logged and the rest still run', () async {
      final logs = _RecordingOutput();
      final tasks = [
        _FakeSyncTask('broken', throws: true),
        _FakeSyncTask('fine'),
      ];
      final runner = OfflineSyncRunner(tasks, _logger(logs));

      await runner.replayAll();

      expect(tasks[0].syncStarts, ['broken']);
      expect(tasks[1].syncStarts, ['fine']);
      expect(logs.messages, contains(contains('broken')));
      expect(logs.messages, everyElement(contains('StateError')));
    });

    test('a throwing hasPendingWork getter is logged and skipped', () async {
      final logs = _RecordingOutput();
      final fine = _FakeSyncTask('fine');
      final runner = OfflineSyncRunner([
        _ThrowingPendingTask(),
        fine,
      ], _logger(logs));

      await runner.replayAll();

      expect(fine.syncStarts, ['fine']);
      expect(logs.messages, contains(contains('broken-pending')));
      expect(logs.messages, everyElement(contains('StateError')));
    });
  });
}

class _ThrowingPriorityTask implements StartupTask {
  @override
  String get id => 'broken-priority';

  @override
  int get priority => throw StateError('priority boom');

  @override
  Future<void> run() async {}
}

class _ThrowingPendingTask implements OfflineSyncTask {
  @override
  String get id => 'broken-pending';

  @override
  bool get hasPendingWork => throw StateError('pending boom');

  @override
  Future<void> sync() async {}
}
