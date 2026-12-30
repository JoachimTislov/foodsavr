/// History domain CLI commands (`history list`, `history purchase-capture`).
library;

import 'package:args/command_runner.dart';
import 'package:domain/history.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `history` command group.
class HistoryCommand extends Command<int> {
  HistoryCommand(FoodSavrCliContext ctx) {
    addSubcommand(_HistoryListCommand(ctx));
    addSubcommand(_HistoryPurchaseCaptureCommand(ctx));
  }

  @override
  String get name => 'history';

  @override
  String get description =>
      'Inspect the append-only domain event log and purchase-capture consent.';
}

class _HistoryListCommand extends FoodSavrCommand {
  _HistoryListCommand(super.ctx) {
    argParser
      ..addOption('limit', abbr: 'n', defaultsTo: '25', help: 'Max events.')
      ..addOption(
        'days',
        abbr: 'd',
        valueHelp: 'int',
        help: 'Only include events from the last N days.',
      )
      ..addMultiOption(
        'type',
        abbr: 't',
        valueHelp: 'eventType',
        help: 'Filter by event type (e.g. stock.added, stock.consumed).',
      );
  }

  @override
  String get name => 'list';

  @override
  List<String> get aliases => const ['ls'];

  @override
  String get description => 'List recorded domain events, newest first.';

  @override
  Future<int> execute() async {
    final limit = parsePositiveInt(argResults!['limit'] as String, 'limit');
    final daysRaw = (argResults!['days'] as String?)?.trim();
    final since = (daysRaw != null && daysRaw.isNotEmpty)
        ? ctx.clock.now().toUtc().subtract(
            Duration(days: parsePositiveInt(daysRaw, 'days')),
          )
        : null;
    final typesList = (argResults!['type'] as List<String>)
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet();

    final rt = await ctx.runtime();
    final events = await rt.history.query(
      HistoryQuery(
        ownerId: ctx.ownerId,
        since: since,
        types: typesList.isEmpty ? null : typesList,
        limit: limit,
      ),
    );

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'count': events.length,
        'events': [for (final e in events) domainEventToJson(e)],
      });
      return CliExitCode.ok;
    }

    if (events.isEmpty) {
      ctx.io.writeln('No history events found.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['WHEN', 'TYPE', 'EVENT ID'],
      [
        for (final e in events)
          [
            e.occurredAt.toUtc().toIso8601String().substring(0, 19),
            e.type,
            e.eventId,
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _HistoryPurchaseCaptureCommand extends FoodSavrCommand {
  _HistoryPurchaseCaptureCommand(super.ctx);

  @override
  String get name => 'purchase-capture';

  @override
  String get invocation => 'history purchase-capture [on|off]';

  @override
  String get description =>
      'Show or toggle opt-in observed purchase capture (ADR 0013 D4).';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final rest = argResults!.rest;
    if (rest.isNotEmpty) {
      final mode = rest.first.trim().toLowerCase();
      if (mode == 'on' || mode == 'true' || mode == 'enable') {
        await rt.history.setPurchaseCaptureEnabled(ctx.ownerId, true);
      } else if (mode == 'off' || mode == 'false' || mode == 'disable') {
        await rt.history.setPurchaseCaptureEnabled(ctx.ownerId, false);
      } else {
        throw CliException(
          'Expected "on" or "off", got "${rest.first}".',
          exitCode: CliExitCode.usage,
          code: 'invalid_argument',
        );
      }
    }

    final enabled = await rt.history.isPurchaseCaptureEnabled(ctx.ownerId);
    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'purchaseCaptureEnabled': enabled,
      });
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Observed purchase capture for ${ctx.ownerId.value}: '
      '${enabled ? 'enabled' : 'disabled'}.',
    );
    return CliExitCode.ok;
  }
}
