/// Shopping-lists domain CLI commands (`shopping list|add|buy|revert-buy|...`).
library;

import 'package:args/command_runner.dart';
import 'package:contracts/ids.dart';
import 'package:domain/catalog.dart';
import 'package:domain/shopping_lists.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `shopping` command group (alias: `shop`).
class ShoppingCommand extends Command<int> {
  ShoppingCommand(FoodSavrCliContext ctx) {
    addSubcommand(_ShoppingListCommand(ctx));
    addSubcommand(_ShoppingAddCommand(ctx));
    addSubcommand(_ShoppingBuyCommand(ctx));
    addSubcommand(_ShoppingRevertBuyCommand(ctx));
    addSubcommand(_ShoppingRemoveCommand(ctx));
    addSubcommand(_ShoppingPendingCommand(ctx));
    addSubcommand(_ShoppingReplayPendingCommand(ctx));
  }

  @override
  String get name => 'shopping';

  @override
  List<String> get aliases => const ['shop'];

  @override
  String get description =>
      'Manage shopping lists, buy items into inventory, and replay pending buys.';
}

class _ShoppingListCommand extends FoodSavrCommand {
  _ShoppingListCommand(super.ctx) {
    argParser
      ..addOption(
        'list',
        abbr: 'l',
        valueHelp: 'id',
        help: 'Filter by list ID.',
      )
      ..addFlag(
        'unchecked',
        abbr: 'u',
        negatable: false,
        help: 'Show only unchecked items.',
      );
  }

  @override
  String get name => 'list';

  @override
  List<String> get aliases => const ['ls'];

  @override
  String get description => 'List shopping-list entries.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final listId = _nonEmptyOrNull(argResults!['list'] as String?);
    final uncheckedOnly = argResults!['unchecked'] as bool;

    var entries = await rt.shoppingLists.listEntries(
      ctx.ownerId,
      listId: listId,
    );
    if (uncheckedOnly) {
      entries = entries.where((e) => !e.checked).toList();
    }

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'count': entries.length,
        'entries': [for (final e in entries) shoppingEntryToJson(e)],
      });
      return CliExitCode.ok;
    }

    if (entries.isEmpty) {
      ctx.io.writeln('Shopping list is empty.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['ID', 'DONE', 'LIST', 'ITEM', 'QTY', 'NOTES'],
      [
        for (final e in entries)
          [
            e.id.value,
            e.checked ? '[x]' : '[ ]',
            e.listId,
            e.product.name,
            '${e.quantity}',
            e.notes ?? '-',
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _ShoppingAddCommand extends FoodSavrCommand {
  _ShoppingAddCommand(super.ctx) {
    argParser
      ..addOption(
        'list',
        abbr: 'l',
        defaultsTo: 'default',
        help: 'Shopping list ID.',
      )
      ..addOption(
        'product-id',
        abbr: 'p',
        valueHelp: 'id',
        help: 'Catalog product ID.',
      )
      ..addOption(
        'name',
        abbr: 'n',
        valueHelp: 'text',
        help: 'Free-text item name.',
      )
      ..addOption('qty', abbr: 'q', defaultsTo: '1', help: 'Quantity to buy.')
      ..addOption('notes', valueHelp: 'text', help: 'Optional notes.');
  }

  @override
  String get name => 'add';

  @override
  String get invocation => 'shopping add [<name>] [options]';

  @override
  String get description => 'Add an item to a shopping list.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final listId = (argResults!['list'] as String).trim();
    final qty = parsePositiveInt(argResults!['qty'] as String, 'qty');
    final notes = _nonEmptyOrNull(argResults!['notes'] as String?);
    final productIdArg = _nonEmptyOrNull(argResults!['product-id'] as String?);
    final rest = argResults!.rest;
    final nameArg =
        _nonEmptyOrNull(argResults!['name'] as String?) ??
        (rest.isNotEmpty ? _nonEmptyOrNull(rest.join(' ')) : null);

    ShoppingListEntry created;
    if (productIdArg != null) {
      CatalogEntry? catalogEntry = await rt.catalog.getPersonal(
        ctx.ownerId,
        productIdArg,
      );
      if (catalogEntry == null) {
        for (final entry in await rt.catalog.listGlobal()) {
          if (entry.id == productIdArg) {
            catalogEntry = entry;
            break;
          }
        }
      }
      if (catalogEntry == null) {
        throw CliException(
          'Catalog product "$productIdArg" not found.',
          exitCode: CliExitCode.notFound,
          code: 'not_found',
        );
      }
      created = await rt.shoppingLists.addEntry(
        ctx.ownerId,
        listId: listId,
        product: catalogEntry.toSnapshot(),
        quantity: qty,
        notes: notes,
      );
    } else if (nameArg != null) {
      created = await rt.shoppingLists.addFreeTextEntry(
        ctx.ownerId,
        listId: listId,
        name: nameArg,
        quantity: qty,
        notes: notes,
      );
    } else {
      throw const CliException(
        'Provide an item name (positional or --name) or --product-id.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    if (ctx.jsonOutput) {
      ctx.writeJson(shoppingEntryToJson(created));
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Added shopping item ${created.id.value}: '
      '${created.product.name} x${created.quantity} (list: ${created.listId})',
    );
    return CliExitCode.ok;
  }
}

class _ShoppingBuyCommand extends FoodSavrCommand {
  _ShoppingBuyCommand(super.ctx) {
    argParser.addOption(
      'op-id',
      valueHelp: 'id',
      help: 'Explicit OperationId.',
    );
  }

  @override
  String get name => 'buy';

  @override
  String get invocation => 'shopping buy <entry-id>';

  @override
  String get description =>
      'Mark a shopping item bought and add its stock to inventory (or queue if paused).';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final rt = await ctx.runtime();
    final entryId = ListEntryId(id);
    final existing = await rt.shoppingLists.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Shopping entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    final opRaw = _nonEmptyOrNull(argResults!['op-id'] as String?);
    final outcome = await rt.shoppingBuy.markBought(
      ctx.ownerId,
      entryId,
      operationId: opRaw == null ? null : OperationId(opRaw),
    );
    await rt.suggestions.invalidateCache(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson(buyOutcomeToJson(outcome));
      return CliExitCode.ok;
    }

    if (outcome.queued) {
      ctx.io.writeln(
        'Queued buy for ${outcome.entry.product.name} (${outcome.entry.id.value}); '
        'inventory is paused.',
      );
    } else if (outcome.duplicate) {
      ctx.io.writeln(
        'Buy already applied for ${outcome.entry.product.name} (${outcome.entry.id.value}).',
      );
    } else {
      ctx.io.writeln(
        'Bought ${outcome.entry.product.name} x${outcome.entry.quantity} '
        '(${outcome.entry.id.value}) -> added to inventory.',
      );
    }
    return CliExitCode.ok;
  }
}

class _ShoppingRevertBuyCommand extends FoodSavrCommand {
  _ShoppingRevertBuyCommand(super.ctx);

  @override
  String get name => 'revert-buy';

  @override
  String get invocation => 'shopping revert-buy <entry-id>';

  @override
  String get description =>
      'Undo a bought shopping item and revert its stock effect or cancel its queued buy.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final rt = await ctx.runtime();
    final entryId = ListEntryId(id);
    final existing = await rt.shoppingLists.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Shopping entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    final outcome = await rt.shoppingBuy.revertBuy(ctx.ownerId, entryId);
    await rt.suggestions.invalidateCache(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson(revertOutcomeToJson(outcome));
      return CliExitCode.ok;
    }

    final shortfallNote = outcome.shortfall > 0
        ? ' (shortfall: ${outcome.shortfall})'
        : '';
    ctx.io.writeln(
      outcome.reverted
          ? 'Reverted buy for ${existing.product.name} ($id)$shortfallNote.'
          : 'Unchecked ${existing.product.name} ($id); no inventory effect to revert.',
    );
    return CliExitCode.ok;
  }
}

class _ShoppingRemoveCommand extends FoodSavrCommand {
  _ShoppingRemoveCommand(super.ctx);

  @override
  String get name => 'remove';

  @override
  List<String> get aliases => const ['rm', 'delete'];

  @override
  String get invocation => 'shopping remove <entry-id>';

  @override
  String get description => 'Remove an entry from a shopping list.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final rt = await ctx.runtime();
    final entryId = ListEntryId(id);
    final existing = await rt.shoppingLists.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Shopping entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    await rt.shoppingLists.removeEntry(ctx.ownerId, entryId);

    if (ctx.jsonOutput) {
      ctx.writeJson({'removed': true, 'id': id});
      return CliExitCode.ok;
    }

    ctx.io.writeln('Removed shopping entry $id (${existing.product.name}).');
    return CliExitCode.ok;
  }
}

class _ShoppingPendingCommand extends FoodSavrCommand {
  _ShoppingPendingCommand(super.ctx);

  @override
  String get name => 'pending';

  @override
  String get description => 'List buys queued in the paused-inventory outbox.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final ops = await rt.pendingOutbox.listPending(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'count': ops.length,
        'pending': [for (final op in ops) pendingBuyToJson(op)],
      });
      return CliExitCode.ok;
    }

    if (ops.isEmpty) {
      ctx.io.writeln('No pending buy operations.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['OPERATION', 'LIST ENTRY', 'ITEMS'],
      [
        for (final op in ops)
          [
            op.operationId.value,
            op.listEntryId.value,
            op.lines.map((l) => '${l.product.name} x${l.quantity}').join(', '),
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _ShoppingReplayPendingCommand extends FoodSavrCommand {
  _ShoppingReplayPendingCommand(super.ctx);

  @override
  String get name => 'replay-pending';

  @override
  String get description =>
      'Replay queued buys into inventory once inventory is active.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final replayed = await rt.pendingOutbox.replayPending(ctx.ownerId);
    final remaining = (await rt.pendingOutbox.listPending(ctx.ownerId)).length;
    if (replayed > 0) {
      await rt.suggestions.invalidateCache(ctx.ownerId);
    }

    if (ctx.jsonOutput) {
      ctx.writeJson({'replayed': replayed, 'remaining': remaining});
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Replayed $replayed pending buy operation(s); $remaining remaining.',
    );
    return CliExitCode.ok;
  }
}

String? _nonEmptyOrNull(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}
