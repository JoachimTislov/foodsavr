/// Base command class providing uniform flag propagation and error-to-exit-code
/// mapping across all FoodSavr CLI subcommands.
library;

import 'package:args/command_runner.dart';
import 'package:contracts/domain_lifecycle.dart';

import '../cli_context.dart';
import '../exit_codes.dart';

/// Base class for leaf and branch commands in `foodsavr_cli`.
abstract class FoodSavrCommand extends Command<int> {
  FoodSavrCommand(this.ctx);

  final FoodSavrCliContext ctx;

  /// Configures [ctx] from the nearest parsed options (supports both standalone
  /// runner global flags and mounted [FoodSavrAppCommand] parent flags).
  void syncContext() {
    if (globalResults != null && globalResults!.options.contains('json')) {
      ctx.configureFromArgs(globalResults);
    }
    // If mounted under a parent command that owns the global app flags, those
    // take precedence.
    Command<int>? current = parent;
    while (current != null) {
      final results = current.argResults;
      if (results != null && results.options.contains('json')) {
        ctx.configureFromArgs(results);
        break;
      }
      current = current.parent;
    }
  }

  /// Executes the concrete command body.
  Future<int> execute();

  @override
  Future<int> run() async {
    syncContext();
    try {
      return await execute();
    } on CliException catch (e) {
      ctx.writeError(code: e.code, message: e.message, details: e.details);
      return e.exitCode;
    } on UsageException catch (e) {
      ctx.writeError(code: 'usage', message: e.message);
      return CliExitCode.usage;
    } on DomainPausedException catch (e) {
      ctx.writeError(
        code: 'domain_${e.mode.name}',
        message: 'Domain "${e.domainId}" is ${e.mode.name}.',
        details: {'domainId': e.domainId, 'mode': e.mode.name},
      );
      return CliExitCode.conflict;
    } on FormatException catch (e) {
      ctx.writeError(code: 'invalid_format', message: e.message);
      return CliExitCode.usage;
    } on ArgumentError catch (e) {
      ctx.writeError(
        code: 'invalid_argument',
        message: e.message?.toString() ?? e.toString(),
      );
      return CliExitCode.usage;
    } on StateError catch (e) {
      ctx.writeError(code: 'invalid_state', message: e.message);
      return CliExitCode.notFound;
    }
  }

  /// Parses a required positive integer option/argument.
  int parsePositiveInt(String raw, String fieldName) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed <= 0) {
      throw CliException(
        '$fieldName must be a positive integer, got "$raw".',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }
    return parsed;
  }

  /// Parses a required non-negative integer option/argument.
  int parseNonNegativeInt(String raw, String fieldName) {
    final parsed = int.tryParse(raw.trim());
    if (parsed == null || parsed < 0) {
      throw CliException(
        '$fieldName must be a non-negative integer, got "$raw".',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }
    return parsed;
  }

  /// Returns positional argument [index], throwing a usage [CliException] when
  /// missing.
  String requireArg(int index, String name) {
    final rest = argResults?.rest ?? const [];
    if (index >= rest.length || rest[index].trim().isEmpty) {
      throw CliException(
        'Missing required argument <$name>.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }
    return rest[index].trim();
  }
}
