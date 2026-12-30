/// Insights domain CLI commands (`insights expiring|waste|activity|spend`).
library;

import 'package:args/command_runner.dart';
import 'package:domain/insights.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `insights` command group.
class InsightsCommand extends Command<int> {
  InsightsCommand(FoodSavrCliContext ctx) {
    addSubcommand(_InsightsExpiringCommand(ctx));
    addSubcommand(_InsightsWasteCommand(ctx));
    addSubcommand(_InsightsActivityCommand(ctx));
    addSubcommand(_InsightsSpendCommand(ctx));
  }

  @override
  String get name => 'insights';

  @override
  String get description =>
      'View expiring stock, waste projections, activity feed, and spend summaries.';
}

class _InsightsExpiringCommand extends FoodSavrCommand {
  _InsightsExpiringCommand(super.ctx) {
    argParser.addOption(
      'days',
      abbr: 'd',
      defaultsTo: '7',
      help: 'Lookahead window in days for expiring-soon items.',
    );
  }

  @override
  String get name => 'expiring';

  @override
  String get description => 'List expired and expiring-soon inventory batches.';

  @override
  Future<int> execute() async {
    final days = parseNonNegativeInt(argResults!['days'] as String, 'days');
    final rt = await ctx.runtime();
    final snapshot = await rt.insights.getExpiringSnapshot(
      ctx.ownerId,
      windowDays: days,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(expiringSnapshotToJson(snapshot));
      return CliExitCode.ok;
    }

    if (snapshot.expired.isEmpty && snapshot.expiringSoon.isEmpty) {
      ctx.io.writeln('No items expired or expiring within $days day(s).');
      return CliExitCode.ok;
    }

    final rows = <List<String>>[
      for (final e in snapshot.expired)
        [
          'EXPIRED',
          e.id.value,
          e.product.name,
          '${e.quantity}',
          formatIsoDate(e.expiryDate) ?? '-',
          e.locationId ?? '-',
        ],
      for (final e in snapshot.expiringSoon)
        [
          'SOON',
          e.id.value,
          e.product.name,
          '${e.quantity}',
          formatIsoDate(e.expiryDate) ?? '-',
          e.locationId ?? '-',
        ],
    ];
    ctx.writeTable([
      'STATUS',
      'ID',
      'PRODUCT',
      'QTY',
      'EXPIRY',
      'LOCATION',
    ], rows);
    ctx.io.writeln(
      'Total at risk: ${snapshot.totalUnitsAtRisk} unit(s) '
      '(${snapshot.expired.length} expired, '
      '${snapshot.expiringSoon.length} expiring within $days day(s)).',
    );
    return CliExitCode.ok;
  }
}

class _InsightsWasteCommand extends FoodSavrCommand {
  _InsightsWasteCommand(super.ctx) {
    argParser.addOption(
      'days',
      abbr: 'd',
      defaultsTo: '30',
      help: 'Lookback window in days.',
    );
  }

  @override
  String get name => 'waste';

  @override
  String get description => 'Show consumption vs. discard waste projection.';

  @override
  Future<int> execute() async {
    final days = parsePositiveInt(argResults!['days'] as String, 'days');
    final rt = await ctx.runtime();
    final now = ctx.clock.now().toUtc();
    final projection = await rt.insights.getWasteProjection(
      ctx.ownerId,
      since: now.subtract(Duration(days: days)),
      until: now,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(wasteProjectionToJson(projection));
      return CliExitCode.ok;
    }

    final pct = (projection.wasteRatio * 100).toStringAsFixed(1);
    ctx.io
      ..writeln('Waste projection (last $days days):')
      ..writeln('  Consumed:  ${projection.consumedUnits} unit(s)')
      ..writeln('  Discarded: ${projection.discardedUnits} unit(s)')
      ..writeln('  Ratio:     $pct%');
    if (projection.topDiscardedProducts.isNotEmpty) {
      ctx.io.writeln('');
      ctx.writeTable(
        ['PRODUCT', 'DISCARDED', 'CONSUMED'],
        [
          for (final item in projection.topDiscardedProducts)
            [
              item.product.name,
              '${item.discardedUnits}',
              '${item.consumedUnits}',
            ],
        ],
      );
    }
    return CliExitCode.ok;
  }
}

class _InsightsActivityCommand extends FoodSavrCommand {
  _InsightsActivityCommand(super.ctx) {
    argParser
      ..addOption('limit', abbr: 'n', defaultsTo: '20', help: 'Max entries.')
      ..addOption(
        'kind',
        allowed: [for (final k in ActivityKind.values) k.name],
        help: 'Filter by activity kind.',
      );
  }

  @override
  String get name => 'activity';

  @override
  String get description => 'Show the recent activity feed.';

  @override
  Future<int> execute() async {
    final limit = parsePositiveInt(argResults!['limit'] as String, 'limit');
    final kindRaw = argResults!['kind'] as String?;
    final kinds = kindRaw == null
        ? null
        : {ActivityKind.values.byName(kindRaw)};

    final rt = await ctx.runtime();
    final feed = await rt.insights.getActivityFeed(
      ctx.ownerId,
      kinds: kinds,
      limit: limit,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'count': feed.length,
        'entries': [for (final e in feed) activityEntryToJson(e)],
      });
      return CliExitCode.ok;
    }

    if (feed.isEmpty) {
      ctx.io.writeln('No activity recorded.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['WHEN', 'KIND', 'ITEM', 'QTY'],
      [
        for (final e in feed)
          [
            e.occurredAt.toUtc().toIso8601String().substring(0, 19),
            e.kind.name,
            e.summaryName ?? '-',
            '${e.quantity}',
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _InsightsSpendCommand extends FoodSavrCommand {
  _InsightsSpendCommand(super.ctx) {
    argParser.addOption(
      'days',
      abbr: 'd',
      defaultsTo: '30',
      help: 'Lookback window in days.',
    );
  }

  @override
  String get name => 'spend';

  @override
  String get description => 'Show observed purchase spend totals.';

  @override
  Future<int> execute() async {
    final days = parsePositiveInt(argResults!['days'] as String, 'days');
    final rt = await ctx.runtime();
    final now = ctx.clock.now().toUtc();
    final projection = await rt.insights.getSpendProjection(
      ctx.ownerId,
      since: now.subtract(Duration(days: days)),
      until: now,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(spendProjectionToJson(projection));
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Spend projection (last $days days): '
      '${projection.observedPurchaseCount} observed purchase(s).',
    );
    if (projection.totalsByCurrency.isEmpty) {
      ctx.io.writeln('No spend totals recorded.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['CURRENCY', 'TOTAL'],
      [
        for (final entry in projection.totalsByCurrency.entries)
          [entry.key, entry.value.toStringAsFixed(2)],
      ],
    );
    return CliExitCode.ok;
  }
}
