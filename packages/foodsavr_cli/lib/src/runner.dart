/// Standalone CLI runner and mountable command group for FoodSavr's text-mode
/// app interface.
library;

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'cli_context.dart';
import 'commands/catalog_command.dart';
import 'commands/history_command.dart';
import 'commands/insights_command.dart';
import 'commands/intake_command.dart';
import 'commands/inventory_command.dart';
import 'commands/portability_command.dart';
import 'commands/repl_command.dart';
import 'commands/seed_command.dart';
import 'commands/shared_catalog_command.dart';
import 'commands/shopping_command.dart';
import 'commands/status_command.dart';
import 'commands/suggestions_command.dart';
import 'exit_codes.dart';
import 'interactive/interactive_session.dart';

/// Builds the full list of FoodSavr app-logic commands bound to [ctx].
List<Command<int>> buildFoodSavrAppCommands(
  FoodSavrCliContext ctx, {
  required CliCommandDispatcher dispatch,
}) => [
  StatusCommand(ctx),
  InventoryCommand(ctx),
  ShoppingCommand(ctx),
  CatalogCommand(ctx),
  SharedCatalogCommand(ctx),
  IntakeCommand(ctx),
  InsightsCommand(ctx),
  SuggestionsCommand(ctx),
  HistoryCommand(ctx),
  DomainCommand(ctx),
  ExportCommand(ctx),
  EraseCommand(ctx),
  SeedCommand(ctx),
  ReplCommand(ctx, dispatch),
];

/// Registers FoodSavr's app-logic commands directly onto a host
/// [CommandRunner<int>] (for unified CLI binaries that expose app commands at
/// the top level).
///
/// If [addGlobalFlags] is true and the host runner's `argParser` does not
/// already define `--json`, registers the shared app options on [runner].
FoodSavrCliContext registerAppCommands(
  CommandRunner<int> runner, {
  FoodSavrCliContext? context,
  bool addGlobalFlags = true,
}) {
  final ctx = context ?? FoodSavrCliContext();
  if (addGlobalFlags && !runner.argParser.options.containsKey('json')) {
    addFoodSavrGlobalOptions(runner.argParser);
  }
  Future<int> dispatch(List<String> tokens) async {
    return (await runner.run(tokens)) ?? CliExitCode.ok;
  }

  for (final cmd in buildFoodSavrAppCommands(ctx, dispatch: dispatch)) {
    runner.addCommand(cmd);
  }
  return ctx;
}

/// Mountable command group (`foodsavr app <subcommand>`) for embedding
/// FoodSavr's text-mode app logic inside a companion unified `foodsavr` CLI
/// without colliding with developer/ops subcommands.
class FoodSavrAppCommand extends Command<int> {
  FoodSavrAppCommand({
    FoodSavrCliContext? context,
    this.name = 'app',
    this.description =
        'Run FoodSavr core app logic in text mode (inventory, shopping, catalog, insights).',
  }) : ctx = context ?? FoodSavrCliContext() {
    addFoodSavrGlobalOptions(argParser);
    _internalRunner = _SilentCommandRunner('foodsavr $name', description, ctx);
    for (final cmd in buildFoodSavrAppCommands(
      ctx,
      dispatch: _dispatchFromRepl,
    )) {
      addSubcommand(cmd);
    }
    for (final cmd in buildFoodSavrAppCommands(
      ctx,
      dispatch: _dispatchFromRepl,
    )) {
      _internalRunner.addCommand(cmd);
    }
  }

  final FoodSavrCliContext ctx;
  late final _SilentCommandRunner _internalRunner;

  @override
  final String name;

  @override
  final String description;

  @override
  bool get takesArguments => true;

  Future<int> _dispatchFromRepl(List<String> tokens) async {
    try {
      return (await _internalRunner.run(tokens)) ?? CliExitCode.ok;
    } on UsageException catch (e) {
      ctx.io.writeErr(e.message);
      return CliExitCode.usage;
    }
  }

  @override
  Future<int> run() async {
    ctx.configureFromArgs(argResults);
    if (ctx.io.isTty && !ctx.jsonOutput) {
      final session = InteractiveSession(ctx: ctx, dispatch: _dispatchFromRepl);
      return session.run();
    }
    ctx.io.writeln(usage);
    return CliExitCode.ok;
  }
}

/// Standalone FoodSavr text-mode CLI runner (`bin/foodsavr.dart`).
///
/// - With a subcommand: executes deterministically with structured stdout and
///   exit codes (`0` ok, `1` error, `2` usage, `3` not found, `4` conflict).
/// - With no subcommand on a TTY (and without `--json`): enters interactive
///   REPL/menu mode automatically.
/// - With no subcommand on a non-TTY (pipes/CI/agents): prints usage cleanly
///   and exits `0` without blocking on stdin.
class FoodSavrCliRunner extends CommandRunner<int> {
  FoodSavrCliRunner({
    FoodSavrCliContext? context,
    String executableName = 'foodsavr',
    String description =
        'Text-mode CLI for FoodSavr core app logic (inventory, shopping, catalog, intake, insights).',
  }) : ctx = context ?? FoodSavrCliContext(),
       super(executableName, description) {
    addFoodSavrGlobalOptions(argParser);
    for (final cmd in buildFoodSavrAppCommands(
      ctx,
      dispatch: _dispatchFromRepl,
    )) {
      addCommand(cmd);
    }
  }

  final FoodSavrCliContext ctx;

  @override
  void printUsage() {
    ctx.io.writeln(usage);
  }

  Future<int> _dispatchFromRepl(List<String> tokens) async {
    try {
      final parsed = parse(tokens);
      // Preserve active session config while executing subcommands inside REPL.
      if (parsed.command == null) {
        ctx.io.writeln(usage);
        return CliExitCode.ok;
      }
      return (await runCommand(parsed)) ?? CliExitCode.ok;
    } on UsageException catch (e) {
      ctx.io.writeErr(e.message);
      return CliExitCode.usage;
    }
  }

  @override
  Future<int> run(Iterable<String> args) async {
    final argList = args.toList();
    final wantsJson = argList.contains('--json') || argList.contains('-j');
    try {
      final parsed = parse(argList);
      ctx.configureFromArgs(parsed);

      if (parsed.command == null) {
        if (parsed['help'] as bool? ?? false) {
          ctx.io.writeln(usage);
          return CliExitCode.ok;
        }
        if (parsed.rest.isNotEmpty) {
          throw UsageException(
            'Could not find a command named "${parsed.rest.first}".',
            usage,
          );
        }
        if (ctx.io.isTty && !ctx.jsonOutput) {
          final session = InteractiveSession(
            ctx: ctx,
            dispatch: _dispatchFromRepl,
          );
          return await session.run();
        }
        ctx.io.writeln(usage);
        return CliExitCode.ok;
      }

      return (await runCommand(parsed)) ?? CliExitCode.ok;
    } on UsageException catch (e) {
      if (wantsJson || ctx.jsonOutput) {
        ctx.writeJson({
          'ok': false,
          'error': {'code': 'usage', 'message': e.message},
        });
      } else {
        ctx.io.writeErr(e.message);
        ctx.io.writeErr('');
        ctx.io.writeErr(e.usage);
      }
      return CliExitCode.usage;
    } on CliException catch (e) {
      ctx.writeError(code: e.code, message: e.message, details: e.details);
      return e.exitCode;
    } catch (e) {
      if (wantsJson || ctx.jsonOutput) {
        ctx.writeJson({
          'ok': false,
          'error': {'code': 'internal_error', 'message': e.toString()},
        });
      } else {
        ctx.io.writeErr('error: $e');
      }
      return CliExitCode.error;
    }
  }

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    // Handle `--help` / `-h` through CliIo instead of dart:io stdout directly
    // so BufferedCliIo tests capture help text cleanly.
    if (topLevelResults['help'] as bool? ?? false) {
      ctx.io.writeln(usage);
      return CliExitCode.ok;
    }
    final cmd = topLevelResults.command;
    if (cmd != null && (cmd['help'] as bool? ?? false)) {
      final target = commands[cmd.name];
      ctx.io.writeln(target?.usage ?? usage);
      return CliExitCode.ok;
    }
    return super.runCommand(topLevelResults);
  }
}

class _SilentCommandRunner extends CommandRunner<int> {
  _SilentCommandRunner(super.executableName, super.description, this._ctx);

  final FoodSavrCliContext _ctx;

  @override
  void printUsage() {
    _ctx.io.writeln(usage);
  }
}
