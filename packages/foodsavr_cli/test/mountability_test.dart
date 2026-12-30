import 'dart:convert';

import 'package:args/command_runner.dart';
import 'package:clock/clock.dart';
import 'package:domain/local.dart';
import 'package:foodsavr_cli/foodsavr_cli.dart';
import 'package:test/test.dart';

class _FakeDevCommand extends Command<int> {
  _FakeDevCommand(this.io);

  final BufferedCliIo io;

  @override
  String get name => 'dev';

  @override
  String get description => 'Companion developer command.';

  @override
  Future<int> run() async {
    io.writeln('dev ok');
    return 0;
  }
}

void main() {
  final fixedClock = Clock.fixed(DateTime.utc(2026, 4, 15, 10, 0));

  test(
    'FoodSavrAppCommand mounts cleanly alongside sibling commands in a host CLI',
    () async {
      final io = BufferedCliIo(isTty: false);
      final ctx = FoodSavrCliContext(io: io, clock: fixedClock);
      final hostRunner = CommandRunner<int>('foodsavr', 'Unified FoodSavr CLI')
        ..addCommand(_FakeDevCommand(io))
        ..addCommand(FoodSavrAppCommand(context: ctx));

      final devCode = await hostRunner.run(['dev']);
      expect(devCode, 0);
      expect(io.stdoutText.trim(), 'dev ok');

      io.clearOutput();
      final appCode = await hostRunner.run([
        'app',
        '--memory',
        '--seed',
        '--json',
        'inventory',
        'list',
      ]);
      expect(appCode, CliExitCode.ok);
      final body = jsonDecode(io.stdoutText) as Map<String, dynamic>;
      expect(body['count'], 5);
    },
  );

  test(
    'registerAppCommands mounts app commands at top level with custom runtime factory',
    () async {
      var factoryCalls = 0;
      final io = BufferedCliIo(isTty: false);
      final ctx = FoodSavrCliContext(
        io: io,
        clock: fixedClock,
        runtimeFactory: (config) async {
          factoryCalls++;
          return AppRuntime.local(
            store: MemoryStateStore(),
            clock: config.clock,
            seedIfEmpty: true,
            seedOwnerId: config.ownerId,
          );
        },
      );
      final hostRunner = CommandRunner<int>('foodsavr', 'Unified FoodSavr CLI');
      registerAppCommands(hostRunner, context: ctx);

      final code = await hostRunner.run(['--json', 'status']);
      expect(code, CliExitCode.ok);
      expect(factoryCalls, 1);
      final body = jsonDecode(io.stdoutText) as Map<String, dynamic>;
      expect(body['inStockEntryCount'], 5);
    },
  );
}
