import 'package:clock/clock.dart';
import 'package:foodsavr_cli/foodsavr_cli.dart';
import 'package:test/test.dart';

void main() {
  final fixedClock = Clock.fixed(DateTime.utc(2026, 4, 15, 10, 0));

  test('splitCommandLine handles quotes and escapes', () {
    expect(
      splitCommandLine(
        'inventory add "Greek Yogurt" --qty 2 --notes \'Plain 10%\'',
      ),
      [
        'inventory',
        'add',
        'Greek Yogurt',
        '--qty',
        '2',
        '--notes',
        'Plain 10%',
      ],
    );
    expect(
      () => splitCommandLine('inventory add "unterminated'),
      throwsFormatException,
    );
  });

  test(
    'empty args on a TTY auto-launches interactive session and runs guided flows',
    () async {
      final io = BufferedCliIo(
        isTty: true,
        inputLines: [
          'help',
          // Guided inventory add
          'add',
          'Avocado',
          '3',
          '2026-04-20',
          'counter',
          // Guided consume batch #1 (Avocado) qty 1
          'consume',
          '1',
          '1',
          // Guided shopping add
          'shop-add',
          'Salsa',
          '2',
          'default',
          // Guided buy item #1 (Salsa)
          'buy',
          '1',
          // Direct subcommand pass-through
          'inventory list',
          'quit',
        ],
      );
      final ctx = FoodSavrCliContext(io: io, clock: fixedClock);
      final runner = FoodSavrCliRunner(context: ctx);

      final code = await runner.run(['--memory']);
      expect(code, CliExitCode.ok);
      expect(io.stderrText, isEmpty);
      expect(io.stdoutText, contains('FoodSavr Text Mode'));
      expect(io.stdoutText, contains('Interactive shortcuts:'));
      expect(io.stdoutText, contains('Added '));
      expect(io.stdoutText, contains('Consumed 1 of Avocado; remaining: 2.'));
      expect(io.stdoutText, contains('Bought Salsa x2 -> added to inventory.'));
      expect(io.stdoutText, contains('Avocado'));
      expect(io.stdoutText, contains('Salsa'));
      expect(io.stdoutText, contains('Goodbye.'));
    },
  );

  test(
    'repl preserves --memory and --seed across dispatched subcommands',
    () async {
      final io = BufferedCliIo(
        isTty: false,
        inputLines: ['status', 'ls', 'quit'],
      );
      final ctx = FoodSavrCliContext(io: io, clock: fixedClock);
      final runner = FoodSavrCliRunner(context: ctx);

      final code = await runner.run(['--memory', '--seed', 'repl']);
      expect(code, CliExitCode.ok);
      expect(io.stderrText, isEmpty);
      expect(io.stdoutText, contains('Storage:         in-memory'));
      expect(
        io.stdoutText,
        contains('In stock:        5 batch(es), 18 unit(s)'),
      );
      expect(io.stdoutText, contains('Whole Milk'));
    },
  );
}
