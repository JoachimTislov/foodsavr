/// Data portability CLI commands (`export`, `erase`).
library;

import 'dart:convert';
import 'dart:io';

import '../exit_codes.dart';
import 'base_command.dart';

/// Top-level `export` command.
class ExportCommand extends FoodSavrCommand {
  ExportCommand(super.ctx) {
    argParser
      ..addOption(
        'out',
        abbr: 'o',
        valueHelp: 'path',
        help: 'Write exported JSON to this file instead of stdout.',
      )
      ..addOption(
        'domain',
        abbr: 'd',
        valueHelp: 'name',
        help:
            'Export only one domain (catalog, inventory, shopping_lists, history, suggestions).',
      );
  }

  @override
  String get name => 'export';

  @override
  String get description =>
      'Export all portable domain data for the active owner.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final sections = await rt.exportOwnerData(ctx.ownerId);
    final filterDomain = (argResults!['domain'] as String?)?.trim();
    final selected = filterDomain == null || filterDomain.isEmpty
        ? sections
        : sections.where((s) => s.domain == filterDomain).toList();

    if (filterDomain != null && filterDomain.isNotEmpty && selected.isEmpty) {
      final known = [for (final s in sections) s.domain].join(', ');
      throw CliException(
        'Unknown export domain "$filterDomain". Available: $known',
        exitCode: CliExitCode.usage,
        code: 'unknown_domain',
      );
    }

    final exportedAt = rt.clock.now().toUtc().toIso8601String();
    final payload = <String, Object?>{
      'ownerId': ctx.ownerId.value,
      'exportedAt': exportedAt,
      'sections': {for (final s in selected) s.domain: s.data},
    };

    final outPath = (argResults!['out'] as String?)?.trim();
    if (outPath != null && outPath.isNotEmpty) {
      final file = File(outPath);
      await file.parent.create(recursive: true);
      final encoded = const JsonEncoder.withIndent('  ').convert(payload);
      await file.writeAsString('$encoded\n');
      if (ctx.jsonOutput) {
        ctx.writeJson({
          'exported': true,
          'ownerId': ctx.ownerId.value,
          'path': file.path,
          'domains': [for (final s in selected) s.domain],
        });
      } else {
        ctx.io.writeln(
          'Exported ${selected.length} domain(s) for ${ctx.ownerId.value} to ${file.path}.',
        );
      }
      return CliExitCode.ok;
    }

    if (ctx.jsonOutput) {
      ctx.writeJson(payload);
      return CliExitCode.ok;
    }

    ctx.io.writeln('Export summary for ${ctx.ownerId.value} ($exportedAt):');
    ctx.writeTable(
      ['DOMAIN', 'SUMMARY'],
      [
        for (final s in selected) [s.domain, _summarizeSection(s.data)],
      ],
    );
    ctx.io.writeln('Tip: pass --json or --out <file> for the full payload.');
    return CliExitCode.ok;
  }

  static String _summarizeSection(Map<String, dynamic> data) {
    final parts = <String>[];
    for (final MapEntry(:key, :value) in data.entries) {
      if (value is List) {
        parts.add('$key=${value.length}');
      } else if (value is Map) {
        parts.add('$key=${value.length}');
      } else if (value != null) {
        parts.add('$key=$value');
      } else {
        parts.add('$key=none');
      }
    }
    return parts.isEmpty ? '-' : parts.join(', ');
  }
}

/// Top-level `erase` command.
class EraseCommand extends FoodSavrCommand {
  EraseCommand(super.ctx) {
    argParser.addFlag(
      'yes',
      abbr: 'y',
      negatable: false,
      help: 'Confirm permanent erasure of all data for the active owner.',
    );
  }

  @override
  String get name => 'erase';

  @override
  String get description =>
      'Erase all domain data for the active owner (requires --yes).';

  @override
  Future<int> execute() async {
    final confirmed = argResults!['yes'] as bool;
    if (!confirmed) {
      throw CliException(
        'Refusing to erase data for "${ctx.ownerId.value}" without --yes.',
        exitCode: CliExitCode.usage,
        code: 'confirmation_required',
      );
    }

    final rt = await ctx.runtime();
    final sectionsBefore = await rt.exportOwnerData(ctx.ownerId);
    final domains = [for (final s in sectionsBefore) s.domain];
    await rt.eraseOwnerData(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'erased': true,
        'ownerId': ctx.ownerId.value,
        'domains': domains,
      });
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Erased ${domains.length} domain(s) for ${ctx.ownerId.value} '
      '(${domains.join(', ')}).',
    );
    return CliExitCode.ok;
  }
}
