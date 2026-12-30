/// Shared (everyone) GTIN catalog CLI commands (`shared-catalog list|get|upsert`).
library;

import 'package:args/command_runner.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/shared_catalog.dart';
import 'package:contracts/shared_catalog_command.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import 'base_command.dart';

/// Top-level `shared-catalog` command group (alias: `sc`).
class SharedCatalogCommand extends Command<int> {
  SharedCatalogCommand(FoodSavrCliContext ctx) {
    addSubcommand(_SharedCatalogListCommand(ctx));
    addSubcommand(_SharedCatalogGetCommand(ctx));
    addSubcommand(_SharedCatalogUpsertCommand(ctx));
  }

  @override
  String get name => 'shared-catalog';

  @override
  List<String> get aliases => const ['sc'];

  @override
  String get description =>
      'Inspect and upsert GTIN-keyed shared catalog records with provenance.';
}

class _SharedCatalogListCommand extends FoodSavrCommand {
  _SharedCatalogListCommand(super.ctx) {
    argParser.addOption(
      'limit',
      abbr: 'l',
      valueHelp: 'n',
      help: 'Maximum number of records to return.',
    );
  }

  @override
  String get name => 'list';

  @override
  List<String> get aliases => const ['ls'];

  @override
  String get description => 'List GTIN-keyed shared catalog records.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final limitRaw = argResults!['limit'] as String?;
    final limit = limitRaw == null ? null : parsePositiveInt(limitRaw, 'limit');
    final records = await rt.sharedCatalog.list(limit: limit);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'count': records.length,
        'records': [for (final r in records) r.toJson()],
      });
      return CliExitCode.ok;
    }

    if (records.isEmpty) {
      ctx.io.writeln('Shared catalog is empty.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['GTIN', 'NAME', 'BRAND', 'CONTENT', 'SOURCE', 'CONF'],
      [
        for (final r in records)
          [
            r.gtin.value,
            r.name,
            r.brand ?? '-',
            r.netContent == null
                ? '-'
                : '${_formatNumber(r.netContent!)} ${r.unit ?? ''}'.trim(),
            r.provenance.sourceId,
            r.provenance.confidence.toStringAsFixed(2),
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _SharedCatalogGetCommand extends FoodSavrCommand {
  _SharedCatalogGetCommand(super.ctx);

  @override
  String get name => 'get';

  @override
  String get invocation => 'shared-catalog get <gtin>';

  @override
  String get description => 'Fetch one shared catalog record by GTIN.';

  @override
  Future<int> execute() async {
    final raw = requireArg(0, 'gtin');
    final Gtin gtin;
    try {
      gtin = Gtin(raw);
    } on FormatException catch (e) {
      throw CliException(
        e.message,
        exitCode: CliExitCode.usage,
        code: 'invalid_gtin',
      );
    }

    final rt = await ctx.runtime();
    final record = await rt.sharedCatalog.getByGtin(gtin);
    if (record == null) {
      throw CliException(
        'No shared catalog record found for GTIN ${gtin.value}.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    if (ctx.jsonOutput) {
      ctx.writeJson(record.toJson());
      return CliExitCode.ok;
    }

    ctx.io
      ..writeln('GTIN:       ${record.gtin.value}')
      ..writeln('Name:       ${record.name}')
      ..writeln('Brand:      ${record.brand ?? '-'}')
      ..writeln('Category:   ${record.category ?? '-'}')
      ..writeln(
        'Content:    ${record.netContent == null ? '-' : '${_formatNumber(record.netContent!)} ${record.unit ?? ''}'.trim()}',
      )
      ..writeln(
        'Provenance: ${record.provenance.sourceId} (confidence ${record.provenance.confidence.toStringAsFixed(2)})',
      );
    return CliExitCode.ok;
  }
}

class _SharedCatalogUpsertCommand extends FoodSavrCommand {
  _SharedCatalogUpsertCommand(super.ctx) {
    argParser
      ..addOption(
        'name',
        abbr: 'n',
        valueHelp: 'text',
        help: 'Product name (required).',
      )
      ..addOption('brand', valueHelp: 'text', help: 'Brand name.')
      ..addOption('category', abbr: 'c', valueHelp: 'name', help: 'Category.')
      ..addOption(
        'net-content',
        valueHelp: 'number',
        help: 'Positive numeric net content (e.g. 500).',
      )
      ..addOption('unit', abbr: 'u', valueHelp: 'unit', help: 'Content unit.')
      ..addOption(
        'source',
        defaultsTo: 'cli',
        valueHelp: 'id',
        help: 'Provenance sourceId (e.g. openfoodfacts, fixture, cli).',
      )
      ..addOption(
        'confidence',
        defaultsTo: '0.8',
        valueHelp: '0..1',
        help: 'Provenance confidence between 0 and 1.',
      )
      ..addOption('license', valueHelp: 'id', help: 'Optional source license.')
      ..addOption(
        'source-url',
        valueHelp: 'url',
        help: 'Optional URL of the source record.',
      )
      ..addOption(
        'op-id',
        valueHelp: 'id',
        help: 'Optional idempotency operation ID.',
      );
  }

  @override
  String get name => 'upsert';

  @override
  String get invocation =>
      'shared-catalog upsert <gtin> --name <name> [options]';

  @override
  String get description =>
      'Insert or replace a GTIN-keyed shared catalog record.';

  @override
  Future<int> execute() async {
    final rawGtin = requireArg(0, 'gtin');
    final Gtin gtin;
    try {
      gtin = Gtin(rawGtin);
    } on FormatException catch (e) {
      throw CliException(
        e.message,
        exitCode: CliExitCode.usage,
        code: 'invalid_gtin',
      );
    }

    final name = _nonEmptyOrNull(argResults!['name'] as String?);
    if (name == null) {
      throw const CliException(
        'Provide --name for the shared catalog record.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final sourceId = _nonEmptyOrNull(argResults!['source'] as String?);
    if (sourceId == null) {
      throw const CliException(
        'Provide a non-blank --source provenance identifier.',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }

    final confidenceRaw = argResults!['confidence'] as String;
    final confidence = double.tryParse(confidenceRaw);
    if (confidence == null || confidence < 0 || confidence > 1) {
      throw CliException(
        'Invalid --confidence "$confidenceRaw": must be between 0 and 1.',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }

    final netRaw = _nonEmptyOrNull(argResults!['net-content'] as String?);
    double? netContent;
    if (netRaw != null) {
      netContent = double.tryParse(netRaw);
      if (netContent == null || netContent <= 0) {
        throw CliException(
          'Invalid --net-content "$netRaw": must be a positive number.',
          exitCode: CliExitCode.usage,
          code: 'invalid_argument',
        );
      }
    }

    final rt = await ctx.runtime();
    final now = rt.clock.now().toUtc();
    final opId =
        _nonEmptyOrNull(argResults!['op-id'] as String?) ??
        'cli:sc:${now.microsecondsSinceEpoch}';

    final record = SharedCatalogRecord(
      gtin: gtin,
      name: name,
      brand: _nonEmptyOrNull(argResults!['brand'] as String?),
      category: _nonEmptyOrNull(argResults!['category'] as String?),
      netContent: netContent,
      unit: _nonEmptyOrNull(argResults!['unit'] as String?),
      provenance: SharedCatalogProvenance(
        sourceId: sourceId,
        confidence: confidence,
        sourceUrl: _nonEmptyOrNull(argResults!['source-url'] as String?),
        license: _nonEmptyOrNull(argResults!['license'] as String?),
        retrievedAt: now,
      ),
    );

    final outcome = await rt.sharedCatalog.upsert(
      UpsertSharedCatalogCommand(
        operationId: OperationId(opId),
        record: record,
        occurredAt: now,
      ),
    );

    switch (outcome) {
      case SharedCatalogUpserted(:final record, :final created):
        if (ctx.jsonOutput) {
          ctx.writeJson({
            'created': created,
            'operationId': opId,
            'record': record.toJson(),
          });
        } else {
          final verb = created ? 'Created' : 'Updated';
          ctx.io.writeln(
            '$verb shared catalog GTIN ${record.gtin.value}: ${record.name} '
            '(source: ${record.provenance.sourceId})',
          );
        }
        return CliExitCode.ok;
      case SharedCatalogRejected(:final reason):
        throw CliException(
          'Shared catalog upsert rejected: $reason',
          exitCode: CliExitCode.usage,
          code: 'rejected',
        );
    }
  }
}

String? _nonEmptyOrNull(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed;
}

String _formatNumber(double value) => value == value.roundToDouble()
    ? value.round().toString()
    : value.toString();
