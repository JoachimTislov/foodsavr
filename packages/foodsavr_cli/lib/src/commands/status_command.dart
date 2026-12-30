/// Workspace summary (`status`) and domain lifecycle mode (`domain`) commands.
library;

import 'package:args/command_runner.dart';
import 'package:contracts/domain_lifecycle.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

const _knownDomains = [
  'inventory',
  'shopping_lists',
  'catalog',
  'history',
  'insights',
  'suggestions',
  'intake',
];

/// High-level workspace status across inventory, expiring stock, shopping, and
/// waste insights.
class StatusCommand extends FoodSavrCommand {
  StatusCommand(super.ctx) {
    argParser
      ..addOption(
        'expiring-days',
        defaultsTo: '7',
        help: 'Lookahead window in days for expiring items.',
      )
      ..addOption(
        'waste-days',
        defaultsTo: '30',
        help: 'Lookback window in days for waste projection.',
      );
  }

  @override
  String get name => 'status';

  @override
  String get description =>
      'Show a summary of inventory, expiring items, shopping lists, and waste.';

  @override
  Future<int> execute() async {
    final expiringDays = parseNonNegativeInt(
      argResults!['expiring-days'] as String,
      'expiring-days',
    );
    final wasteDays = parsePositiveInt(
      argResults!['waste-days'] as String,
      'waste-days',
    );

    final rt = await ctx.runtime();
    final summary = await rt.getSummary(
      ctx.ownerId,
      expiringWindowDays: expiringDays,
      wasteWindowDays: wasteDays,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson({
        ...workspaceSummaryToJson(summary),
        'storage': {
          'mode': ctx.config.inMemory ? 'memory' : 'json_file',
          if (!ctx.config.inMemory) 'path': ctx.config.storePath,
        },
        'domainModes': {
          for (final d in _knownDomains) d: rt.lifecycle.modeOf(d).name,
        },
      });
      return CliExitCode.ok;
    }

    final wastePct = (summary.wasteProjection.wasteRatio * 100).toStringAsFixed(
      1,
    );
    final storageDesc = ctx.config.inMemory
        ? 'in-memory'
        : ctx.config.storePath;
    ctx.io
      ..writeln('FoodSavr workspace (${summary.ownerId.value})')
      ..writeln('  Storage:         $storageDesc')
      ..writeln(
        '  In stock:        ${summary.inStockEntryCount} batch(es), '
        '${summary.totalUnitsInStock} unit(s)',
      )
      ..writeln(
        '  Expiring ($expiringDays d): '
        '${summary.expiringSnapshot.expired.length} expired, '
        '${summary.expiringSnapshot.expiringSoon.length} expiring soon '
        '(${summary.expiringSnapshot.totalUnitsAtRisk} unit(s) at risk)',
      )
      ..writeln(
        '  Shopping list:   ${summary.uncheckedShoppingCount} unchecked, '
        '${summary.pendingBuyCount} pending buy(s)',
      )
      ..writeln('  Catalog items:   ${summary.catalogCount}')
      ..writeln(
        '  Waste ($wasteDays d):    '
        '${summary.wasteProjection.discardedUnits} discarded / '
        '${summary.wasteProjection.consumedUnits} consumed ($wastePct%)',
      );

    final nonActive = [
      for (final d in _knownDomains)
        if (rt.lifecycle.modeOf(d) != DomainMode.active)
          '$d=${rt.lifecycle.modeOf(d).name}',
    ];
    if (nonActive.isNotEmpty) {
      ctx.io.writeln('  Domain modes:    ${nonActive.join(', ')}');
    }
    if (summary.topSuggestions.isNotEmpty) {
      final names = summary.topSuggestions
          .map((s) => '${s.product.name} (${s.reason.name})')
          .join(', ');
      ctx.io.writeln('  Suggestions:     $names');
    }
    return CliExitCode.ok;
  }
}

/// Inspect or change runtime [DomainMode] for a domain (ADR 0013 S7).
class DomainCommand extends Command<int> {
  DomainCommand(FoodSavrCliContext ctx) {
    addSubcommand(_DomainStatusCommand(ctx));
    addSubcommand(_DomainSetModeCommand(ctx, DomainMode.paused, 'pause'));
    addSubcommand(_DomainSetModeCommand(ctx, DomainMode.active, 'resume'));
    addSubcommand(_DomainSetModeCommand(ctx, DomainMode.disabled, 'disable'));
  }

  @override
  String get name => 'domain';

  @override
  String get description =>
      'Inspect or change runtime domain lifecycle modes (active, paused, disabled).';
}

class _DomainStatusCommand extends FoodSavrCommand {
  _DomainStatusCommand(super.ctx);

  @override
  String get name => 'status';

  @override
  String get description => 'Show runtime mode for every domain.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final modes = {
      for (final d in _knownDomains) d: rt.lifecycle.modeOf(d).name,
    };

    if (ctx.jsonOutput) {
      ctx.writeJson({'domains': modes});
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['DOMAIN', 'MODE'],
      [
        for (final e in modes.entries) [e.key, e.value],
      ],
    );
    return CliExitCode.ok;
  }
}

class _DomainSetModeCommand extends FoodSavrCommand {
  _DomainSetModeCommand(super.ctx, this._targetMode, this._cmdName);

  final DomainMode _targetMode;
  final String _cmdName;

  @override
  String get name => _cmdName;

  @override
  String get invocation => 'domain $_cmdName <domain-id>';

  @override
  String get description => 'Set a domain mode to ${_targetMode.name}.';

  @override
  Future<int> execute() async {
    final domainId = requireArg(0, 'domain-id');
    if (!_knownDomains.contains(domainId)) {
      throw CliException(
        'Unknown domain "$domainId". Known domains: ${_knownDomains.join(', ')}.',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }

    final rt = await ctx.runtime();
    await rt.lifecycle.setMode(domainId, _targetMode);

    if (ctx.jsonOutput) {
      ctx.writeJson({'domainId': domainId, 'mode': _targetMode.name});
      return CliExitCode.ok;
    }

    ctx.io.writeln('Domain "$domainId" is now ${_targetMode.name}.');
    return CliExitCode.ok;
  }
}
