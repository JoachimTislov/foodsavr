/// Suggestions domain CLI commands (`suggestions shopping|shelf-life|invalidate`).
library;

import 'package:args/command_runner.dart';
import 'package:contracts/ids.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `suggestions` command group (alias: `suggest`).
class SuggestionsCommand extends Command<int> {
  SuggestionsCommand(FoodSavrCliContext ctx) {
    addSubcommand(_SuggestionsShoppingCommand(ctx));
    addSubcommand(_SuggestionsShelfLifeCommand(ctx));
    addSubcommand(_SuggestionsInvalidateCommand(ctx));
  }

  @override
  String get name => 'suggestions';

  @override
  List<String> get aliases => const ['suggest'];

  @override
  String get description =>
      'Compute smart shopping suggestions and learned shelf-life estimates.';
}

class _SuggestionsShoppingCommand extends FoodSavrCommand {
  _SuggestionsShoppingCommand(super.ctx) {
    argParser.addOption(
      'limit',
      abbr: 'n',
      defaultsTo: '10',
      help: 'Maximum number of suggestions to return.',
    );
  }

  @override
  String get name => 'shopping';

  @override
  String get description =>
      'Rank products suggested for the next shopping trip.';

  @override
  Future<int> execute() async {
    final limit = parsePositiveInt(argResults!['limit'] as String, 'limit');
    final rt = await ctx.runtime();
    final suggestions = await rt.suggestions.getShoppingSuggestions(
      ctx.ownerId,
      limit: limit,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'count': suggestions.length,
        'suggestions': [
          for (final s in suggestions) shoppingSuggestionToJson(s),
        ],
      });
      return CliExitCode.ok;
    }

    if (suggestions.isEmpty) {
      ctx.io.writeln('No shopping suggestions available yet.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['PRODUCT', 'ID', 'QTY', 'REASON', 'SCORE'],
      [
        for (final s in suggestions)
          [
            s.product.name,
            s.product.productId.value,
            '${s.suggestedQuantity}',
            s.reason.name,
            s.score.toStringAsFixed(2),
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _SuggestionsShelfLifeCommand extends FoodSavrCommand {
  _SuggestionsShelfLifeCommand(super.ctx);

  @override
  String get name => 'shelf-life';

  @override
  String get invocation => 'suggestions shelf-life <product-id>';

  @override
  String get description =>
      'Show learned shelf life in days for a product based on history.';

  @override
  Future<int> execute() async {
    final productId = requireArg(0, 'product-id');
    final rt = await ctx.runtime();
    final learned = await rt.suggestions.getLearnedShelfLife(
      ctx.ownerId,
      ProductId(productId),
    );
    if (learned == null) {
      throw CliException(
        'No learned shelf-life data for product "$productId".',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    if (ctx.jsonOutput) {
      ctx.writeJson(learnedShelfLifeToJson(learned));
      return CliExitCode.ok;
    }

    ctx.io
      ..writeln('Product: ${learned.productId.value}')
      ..writeln('Median:  ${learned.medianDays} day(s)')
      ..writeln('Range:   ${learned.minDays}..${learned.maxDays} day(s)')
      ..writeln('Samples: ${learned.sampleCount}');
    return CliExitCode.ok;
  }
}

class _SuggestionsInvalidateCommand extends FoodSavrCommand {
  _SuggestionsInvalidateCommand(super.ctx);

  @override
  String get name => 'invalidate';

  @override
  String get description =>
      'Clear cached suggestions so the next read rebuilds them.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    await rt.suggestions.invalidateCache(ctx.ownerId);
    await rt.flush();

    if (ctx.jsonOutput) {
      ctx.writeJson({'invalidated': true, 'ownerId': ctx.ownerId.value});
      return CliExitCode.ok;
    }

    ctx.io.writeln('Invalidated suggestion caches for ${ctx.ownerId.value}.');
    return CliExitCode.ok;
  }
}
