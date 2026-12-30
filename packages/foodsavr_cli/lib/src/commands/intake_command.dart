/// Intake domain CLI commands (`intake parse`, `intake ingest`).
library;

import 'package:args/command_runner.dart';
import 'package:contracts/ids.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `intake` command group.
class IntakeCommand extends Command<int> {
  IntakeCommand(FoodSavrCliContext ctx) {
    addSubcommand(_IntakeParseCommand(ctx));
    addSubcommand(_IntakeIngestCommand(ctx));
  }

  @override
  String get name => 'intake';

  @override
  String get description =>
      'Run text through the universal normalization, matching, and shelf-life pipeline.';
}

class _IntakeParseCommand extends FoodSavrCommand {
  _IntakeParseCommand(super.ctx);

  @override
  String get name => 'parse';

  @override
  String get invocation => 'intake parse <text>';

  @override
  String get description =>
      'Parse and match free text against the catalog without writing to inventory.';

  @override
  Future<int> execute() async {
    final rest = argResults!.rest;
    final rawText = rest.join(' ').trim();
    if (rawText.isEmpty) {
      throw const CliException(
        'Provide text to parse, e.g.: intake parse "2x Whole Milk".',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final rt = await ctx.runtime();
    final result = await rt.parseIntakeText(ctx.ownerId, rawText);

    if (ctx.jsonOutput) {
      ctx.writeJson(pipelineResultToJson(result));
      return CliExitCode.ok;
    }

    final matchText = result.match.hasMatch
        ? '${result.match.product!.name} (${result.match.product!.id}, '
              'confidence ${(result.match.confidence * 100).toStringAsFixed(0)}%)'
        : 'none';
    ctx.io
      ..writeln('Raw:        ${result.item.rawName}')
      ..writeln('Normalized: ${result.item.normalizedName}')
      ..writeln('Quantity:   ${result.item.quantity} ${result.item.unit.name}')
      ..writeln('Match:      $matchText')
      ..writeln('Decision:   ${result.decision.name}')
      ..writeln(
        'Shelf life: '
        '${result.shelfLifeDays == null ? '-' : '${result.shelfLifeDays} days'}',
      );
    return CliExitCode.ok;
  }
}

class _IntakeIngestCommand extends FoodSavrCommand {
  _IntakeIngestCommand(super.ctx) {
    argParser
      ..addFlag(
        'commit',
        negatable: false,
        help: 'Commit the parsed item into inventory (dry-run by default).',
      )
      ..addOption(
        'expiry',
        abbr: 'e',
        valueHelp: 'YYYY-MM-DD',
        help: 'Override inferred expiry date.',
      )
      ..addOption(
        'location',
        abbr: 'l',
        valueHelp: 'id',
        help: 'Storage location.',
      )
      ..addOption('op-id', valueHelp: 'id', help: 'Explicit OperationId.');
  }

  @override
  String get name => 'ingest';

  @override
  String get invocation => 'intake ingest <text> [--commit]';

  @override
  String get description =>
      'Run free text through the ingestion pipeline and optionally commit to inventory.';

  @override
  Future<int> execute() async {
    final rest = argResults!.rest;
    final rawText = rest.join(' ').trim();
    if (rawText.isEmpty) {
      throw const CliException(
        'Provide text to ingest, e.g.: intake ingest "2x Whole Milk" --commit.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final commit = argResults!['commit'] as bool;
    final expiryRaw = (argResults!['expiry'] as String?)?.trim();
    final expiryOverride = (expiryRaw != null && expiryRaw.isNotEmpty)
        ? parseIsoDate(expiryRaw)
        : null;
    final location = (argResults!['location'] as String?)?.trim();
    final opRaw = (argResults!['op-id'] as String?)?.trim();

    final rt = await ctx.runtime();
    final result = await rt.ingestText(
      ctx.ownerId,
      rawText,
      commit: commit,
      expiryOverride: expiryOverride,
      locationId: (location == null || location.isEmpty) ? null : location,
      operationId: (opRaw == null || opRaw.isEmpty) ? null : OperationId(opRaw),
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(intakeIngestResultToJson(result));
      return CliExitCode.ok;
    }

    if (result.committed && result.entry != null) {
      final entry = result.entry!;
      ctx.io.writeln(
        'Ingested ${entry.id.value}: ${entry.product.name} x${entry.quantity} '
        '(expiry: ${formatIsoDate(entry.expiryDate) ?? '-'})',
      );
    } else {
      ctx.io.writeln(
        'Dry run: "${result.pipelineResult.item.normalizedName}" '
        'x${result.pipelineResult.item.quantity} '
        '(decision: ${result.pipelineResult.decision.name}, '
        'inferred expiry: ${formatIsoDate(result.inferredExpiryDate) ?? '-'}). '
        'Re-run with --commit to add to inventory.',
      );
    }
    return CliExitCode.ok;
  }
}
