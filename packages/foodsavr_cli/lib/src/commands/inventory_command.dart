/// Inventory domain CLI commands (`inventory list|get|add|consume|discard|...`).
library;

import 'package:args/command_runner.dart';
import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';
import 'package:domain/catalog.dart';
import 'package:domain/inventory.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `inventory` command group (alias: `inv`).
class InventoryCommand extends Command<int> {
  InventoryCommand(FoodSavrCliContext ctx) {
    addSubcommand(_InventoryListCommand(ctx));
    addSubcommand(_InventoryGetCommand(ctx));
    addSubcommand(_InventoryAddCommand(ctx));
    addSubcommand(_InventoryConsumeCommand(ctx));
    addSubcommand(_InventoryDiscardCommand(ctx));
    addSubcommand(_InventoryExpiryCommand(ctx));
    addSubcommand(_InventoryMoveCommand(ctx));
    addSubcommand(_InventoryDeleteCommand(ctx));
    addSubcommand(_InventoryRevertCommand(ctx));
  }

  @override
  String get name => 'inventory';

  @override
  List<String> get aliases => const ['inv'];

  @override
  String get description => 'Inspect and update stock batches in inventory.';
}

class _InventoryListCommand extends FoodSavrCommand {
  _InventoryListCommand(super.ctx) {
    argParser
      ..addFlag(
        'all',
        abbr: 'a',
        negatable: false,
        help: 'Include zero-quantity depleted batches.',
      )
      ..addOption(
        'location',
        abbr: 'l',
        valueHelp: 'id',
        help: 'Filter batches by storage location.',
      )
      ..addOption(
        'search',
        valueHelp: 'query',
        help: 'Case-insensitive substring match against product name or ID.',
      );
  }

  @override
  String get name => 'list';

  @override
  List<String> get aliases => const ['ls'];

  @override
  String get description => 'List inventory batches.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final includeAll = argResults!['all'] as bool;
    final location = (argResults!['location'] as String?)?.trim();
    final search = (argResults!['search'] as String?)?.trim().toLowerCase();

    var entries = await rt.inventoryEntries.listEntries(ctx.ownerId);
    if (!includeAll) {
      entries = entries.where((e) => e.quantity > 0).toList();
    }
    if (location != null && location.isNotEmpty) {
      entries = entries
          .where(
            (e) => (e.locationId ?? '').toLowerCase() == location.toLowerCase(),
          )
          .toList();
    }
    if (search != null && search.isNotEmpty) {
      entries = entries
          .where(
            (e) =>
                e.product.name.toLowerCase().contains(search) ||
                e.id.value.toLowerCase().contains(search) ||
                e.product.productId.value.toLowerCase().contains(search),
          )
          .toList();
    }

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'ownerId': ctx.ownerId.value,
        'count': entries.length,
        'entries': [for (final e in entries) inventoryEntryToJson(e)],
      });
      return CliExitCode.ok;
    }

    if (entries.isEmpty) {
      ctx.io.writeln('No inventory batches found.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['ID', 'PRODUCT', 'QTY', 'EXPIRY', 'LOCATION'],
      [
        for (final e in entries)
          [
            e.id.value,
            e.product.name,
            _formatQty(e.quantity, e.product.unit),
            _formatExpiry(e),
            e.locationId ?? '-',
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _InventoryGetCommand extends FoodSavrCommand {
  _InventoryGetCommand(super.ctx);

  @override
  String get name => 'get';

  @override
  String get invocation => 'inventory get <entry-id>';

  @override
  String get description => 'Show details for one inventory batch.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final rt = await ctx.runtime();
    final entry = await rt.inventoryEntries.getEntry(
      ctx.ownerId,
      InventoryEntryId(id),
    );
    if (entry == null) {
      throw CliException(
        'Inventory entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    if (ctx.jsonOutput) {
      ctx.writeJson(inventoryEntryToJson(entry));
      return CliExitCode.ok;
    }

    ctx.io
      ..writeln('Entry:    ${entry.id.value}')
      ..writeln(
        'Product:  ${entry.product.name} (${entry.product.productId.value})',
      )
      ..writeln('Quantity: ${_formatQty(entry.quantity, entry.product.unit)}')
      ..writeln('Expiry:   ${_formatExpiry(entry)}')
      ..writeln('Location: ${entry.locationId ?? '-'}')
      ..writeln('Category: ${entry.product.category ?? '-'}');
    if (entry.notes != null && entry.notes!.isNotEmpty) {
      ctx.io.writeln('Notes:    ${entry.notes}');
    }
    return CliExitCode.ok;
  }
}

class _InventoryAddCommand extends FoodSavrCommand {
  _InventoryAddCommand(super.ctx) {
    argParser
      ..addOption('name', abbr: 'n', valueHelp: 'text', help: 'Product name.')
      ..addOption(
        'product-id',
        abbr: 'p',
        valueHelp: 'id',
        help: 'Catalog product ID (reuses catalog metadata when present).',
      )
      ..addOption(
        'qty',
        abbr: 'q',
        valueHelp: 'int',
        defaultsTo: '1',
        help: 'Quantity to add (positive integer).',
      )
      ..addOption(
        'expiry',
        abbr: 'e',
        valueHelp: 'YYYY-MM-DD',
        help: 'Expiry calendar date.',
      )
      ..addFlag(
        'estimated',
        negatable: false,
        help: 'Mark the expiry date as estimated.',
      )
      ..addOption(
        'location',
        abbr: 'l',
        valueHelp: 'id',
        help: 'Storage location.',
      )
      ..addOption(
        'category',
        abbr: 'c',
        valueHelp: 'name',
        help: 'Product category.',
      )
      ..addOption(
        'unit',
        abbr: 'u',
        valueHelp: 'unit',
        help: 'Unit label (e.g. pcs, L, g).',
      )
      ..addOption(
        'barcode',
        abbr: 'b',
        valueHelp: 'code',
        help: 'Product barcode.',
      )
      ..addOption('notes', valueHelp: 'text', help: 'Optional batch notes.')
      ..addOption(
        'op-id',
        valueHelp: 'id',
        help: 'Explicit idempotency OperationId.',
      );
  }

  @override
  String get name => 'add';

  @override
  String get invocation => 'inventory add [<name>] [options]';

  @override
  String get description => 'Add a new inventory batch.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final rest = argResults!.rest;
    final productIdArg = (argResults!['product-id'] as String?)?.trim();
    final nameArg =
        (argResults!['name'] as String?)?.trim() ??
        (rest.isNotEmpty ? rest.join(' ').trim() : null);

    CatalogEntry? catalogEntry;
    if (productIdArg != null && productIdArg.isNotEmpty) {
      catalogEntry = await rt.catalog.getPersonal(ctx.ownerId, productIdArg);
      if (catalogEntry == null) {
        final globals = await rt.catalog.listGlobal();
        for (final entry in globals) {
          if (entry.id == productIdArg) {
            catalogEntry = entry;
            break;
          }
        }
      }
    }

    final resolvedName = (nameArg != null && nameArg.isNotEmpty)
        ? nameArg
        : catalogEntry?.name;
    if (resolvedName == null || resolvedName.isEmpty) {
      throw const CliException(
        'Provide a product name (positional or --name) or an existing --product-id.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final qty = parsePositiveInt(argResults!['qty'] as String, 'qty');
    final expiryRaw = (argResults!['expiry'] as String?)?.trim();
    final expiryDate = (expiryRaw != null && expiryRaw.isNotEmpty)
        ? parseIsoDate(expiryRaw)
        : null;
    final estimated = argResults!['estimated'] as bool;
    final location = _nonEmptyOrNull(argResults!['location'] as String?);
    final notes = _nonEmptyOrNull(argResults!['notes'] as String?);
    final category =
        _nonEmptyOrNull(argResults!['category'] as String?) ??
        catalogEntry?.category;
    final unit =
        _nonEmptyOrNull(argResults!['unit'] as String?) ?? catalogEntry?.unit;
    final barcode =
        _nonEmptyOrNull(argResults!['barcode'] as String?) ??
        catalogEntry?.barcode;

    final resolvedProductId = (productIdArg != null && productIdArg.isNotEmpty)
        ? productIdArg
        : _slug(resolvedName);
    final snapshot = ProductSnapshot(
      productId: ProductId(resolvedProductId),
      name: resolvedName,
      barcode: barcode,
      category: category,
      unit: unit,
    );

    final now = ctx.clock.now().toUtc();
    final opIdRaw = _nonEmptyOrNull(argResults!['op-id'] as String?);
    final opId = OperationId(
      opIdRaw ?? 'cli:add:${now.microsecondsSinceEpoch}',
    );

    final entry = await rt.inventoryEntries.addEntry(
      ctx.ownerId,
      product: snapshot,
      quantity: qty,
      operationId: opId,
      expiryDate: expiryDate,
      estimated: estimated,
      registeredAt: now,
      locationId: location,
      notes: notes,
    );
    await rt.suggestions.invalidateCache(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'operationId': opId.value,
        'entry': inventoryEntryToJson(entry),
      });
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Added ${entry.id.value}: ${entry.product.name} '
      '(${_formatQty(entry.quantity, entry.product.unit)}) '
      '[op: ${opId.value}]',
    );
    return CliExitCode.ok;
  }
}

class _InventoryConsumeCommand extends FoodSavrCommand {
  _InventoryConsumeCommand(super.ctx) {
    argParser
      ..addOption(
        'qty',
        abbr: 'q',
        valueHelp: 'int',
        defaultsTo: '1',
        help: 'Units to consume.',
      )
      ..addOption('op-id', valueHelp: 'id', help: 'Explicit OperationId.');
  }

  @override
  String get name => 'consume';

  @override
  String get invocation => 'inventory consume <entry-id> [--qty <n>]';

  @override
  String get description => 'Consume units from one inventory batch.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final qty = parsePositiveInt(argResults!['qty'] as String, 'qty');
    final rt = await ctx.runtime();
    final entryId = InventoryEntryId(id);
    final existing = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Inventory entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    final opId = OperationId(
      _nonEmptyOrNull(argResults!['op-id'] as String?) ??
          'cli:consume:${ctx.clock.now().toUtc().microsecondsSinceEpoch}',
    );
    final outcome = await rt.inventoryEntries.consumeEntry(
      ctx.ownerId,
      entryId,
      quantity: qty,
      operationId: opId,
    );
    await rt.suggestions.invalidateCache(ctx.ownerId);
    final updated = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'outcome': stockOutcomeToJson(outcome),
        if (updated != null) 'entry': inventoryEntryToJson(updated),
      });
      return CliExitCode.ok;
    }

    final remaining = updated?.quantity ?? 0;
    ctx.io.writeln(
      'Consumed $qty of ${existing.product.name} (${existing.id.value}); '
      'remaining: $remaining [op: ${opId.value}]',
    );
    return CliExitCode.ok;
  }
}

class _InventoryDiscardCommand extends FoodSavrCommand {
  _InventoryDiscardCommand(super.ctx) {
    argParser
      ..addOption(
        'qty',
        abbr: 'q',
        valueHelp: 'int',
        defaultsTo: '1',
        help: 'Units to discard.',
      )
      ..addOption('op-id', valueHelp: 'id', help: 'Explicit OperationId.');
  }

  @override
  String get name => 'discard';

  @override
  String get invocation => 'inventory discard <entry-id> [--qty <n>]';

  @override
  String get description => 'Discard (waste) units from one inventory batch.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final qty = parsePositiveInt(argResults!['qty'] as String, 'qty');
    final rt = await ctx.runtime();
    final entryId = InventoryEntryId(id);
    final existing = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Inventory entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    final opId = OperationId(
      _nonEmptyOrNull(argResults!['op-id'] as String?) ??
          'cli:discard:${ctx.clock.now().toUtc().microsecondsSinceEpoch}',
    );
    final outcome = await rt.inventoryEntries.discardEntry(
      ctx.ownerId,
      entryId,
      quantity: qty,
      operationId: opId,
    );
    await rt.suggestions.invalidateCache(ctx.ownerId);
    final updated = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'outcome': stockOutcomeToJson(outcome),
        if (updated != null) 'entry': inventoryEntryToJson(updated),
      });
      return CliExitCode.ok;
    }

    final remaining = updated?.quantity ?? 0;
    ctx.io.writeln(
      'Discarded $qty of ${existing.product.name} (${existing.id.value}); '
      'remaining: $remaining [op: ${opId.value}]',
    );
    return CliExitCode.ok;
  }
}

class _InventoryExpiryCommand extends FoodSavrCommand {
  _InventoryExpiryCommand(super.ctx) {
    argParser
      ..addOption(
        'date',
        abbr: 'd',
        valueHelp: 'YYYY-MM-DD',
        help: 'Expiry date.',
      )
      ..addFlag(
        'clear',
        negatable: false,
        help: 'Clear the expiry date (mark batch undated).',
      )
      ..addFlag(
        'estimated',
        negatable: false,
        help: 'Mark the expiry date as estimated.',
      );
  }

  @override
  String get name => 'expiry';

  @override
  String get invocation =>
      'inventory expiry <entry-id> (--date YYYY-MM-DD | --clear)';

  @override
  String get description =>
      'Set, confirm, or clear an inventory batch expiry date.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final clear = argResults!['clear'] as bool;
    final dateRaw = _nonEmptyOrNull(argResults!['date'] as String?);
    if (clear == (dateRaw != null)) {
      throw const CliException(
        'Specify exactly one of --date YYYY-MM-DD or --clear.',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }

    final rt = await ctx.runtime();
    final entryId = InventoryEntryId(id);
    final existing = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Inventory entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    final expiryDate = clear ? null : parseIsoDate(dateRaw!);
    final estimated = clear ? false : argResults!['estimated'] as bool;
    final updated = await rt.inventoryEntries.setEntryExpiry(
      ctx.ownerId,
      entryId,
      expiryDate: expiryDate,
      estimated: estimated,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(inventoryEntryToJson(updated));
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Updated expiry for ${updated.id.value} (${updated.product.name}): '
      '${_formatExpiry(updated)}',
    );
    return CliExitCode.ok;
  }
}

class _InventoryMoveCommand extends FoodSavrCommand {
  _InventoryMoveCommand(super.ctx) {
    argParser
      ..addOption(
        'location',
        abbr: 'l',
        valueHelp: 'id',
        help: 'Target location.',
      )
      ..addFlag('clear', negatable: false, help: 'Remove location assignment.');
  }

  @override
  String get name => 'move';

  @override
  String get invocation =>
      'inventory move <entry-id> [--location <id> | --clear]';

  @override
  String get description => 'Move an inventory batch to a storage location.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final clear = argResults!['clear'] as bool;
    final locArg = _nonEmptyOrNull(argResults!['location'] as String?);
    final rest = argResults!.rest;
    final targetLoc = clear
        ? null
        : (locArg ?? (rest.length > 1 ? _nonEmptyOrNull(rest[1]) : null));

    if (!clear && targetLoc == null) {
      throw const CliException(
        'Provide --location <id> (or second positional argument) or --clear.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final rt = await ctx.runtime();
    final entryId = InventoryEntryId(id);
    final existing = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Inventory entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    final updated = await rt.inventoryEntries.moveEntry(
      ctx.ownerId,
      entryId,
      locationId: targetLoc,
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(inventoryEntryToJson(updated));
      return CliExitCode.ok;
    }

    ctx.io.writeln(
      'Moved ${updated.id.value} (${updated.product.name}) to '
      '${updated.locationId ?? 'unassigned'}.',
    );
    return CliExitCode.ok;
  }
}

class _InventoryDeleteCommand extends FoodSavrCommand {
  _InventoryDeleteCommand(super.ctx);

  @override
  String get name => 'delete';

  @override
  List<String> get aliases => const ['rm'];

  @override
  String get invocation => 'inventory delete <entry-id>';

  @override
  String get description => 'Delete an inventory batch.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'entry-id');
    final rt = await ctx.runtime();
    final entryId = InventoryEntryId(id);
    final existing = await rt.inventoryEntries.getEntry(ctx.ownerId, entryId);
    if (existing == null) {
      throw CliException(
        'Inventory entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    await rt.inventoryEntries.deleteEntry(ctx.ownerId, entryId);
    await rt.suggestions.invalidateCache(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson({'deleted': true, 'id': id});
      return CliExitCode.ok;
    }

    ctx.io.writeln('Deleted inventory entry $id (${existing.product.name}).');
    return CliExitCode.ok;
  }
}

class _InventoryRevertCommand extends FoodSavrCommand {
  _InventoryRevertCommand(super.ctx);

  @override
  String get name => 'revert';

  @override
  String get invocation => 'inventory revert <operation-id>';

  @override
  String get description => 'Revert a previously applied stock operation.';

  @override
  Future<int> execute() async {
    final opRaw = requireArg(0, 'operation-id');
    final rt = await ctx.runtime();
    final outcome = await rt.inventory.revertEffect(
      ctx.ownerId,
      OperationId(opRaw),
    );
    await rt.suggestions.invalidateCache(ctx.ownerId);

    if (ctx.jsonOutput) {
      ctx.writeJson(revertOutcomeToJson(outcome));
      return outcome.reverted ? CliExitCode.ok : CliExitCode.notFound;
    }

    if (!outcome.reverted) {
      ctx.io.writeErr('Operation "$opRaw" was not found or already reverted.');
      return CliExitCode.notFound;
    }
    final shortfallNote = outcome.shortfall > 0
        ? ' (shortfall: ${outcome.shortfall})'
        : '';
    ctx.io.writeln('Reverted operation $opRaw$shortfallNote.');
    return CliExitCode.ok;
  }
}

String _formatQty(int qty, String? unit) =>
    (unit == null || unit.isEmpty) ? '$qty' : '$qty $unit';

String _formatExpiry(InventoryEntry entry) {
  final date = formatIsoDate(entry.expiryDate);
  if (date == null) return '-';
  return entry.estimated ? '$date (est)' : date;
}

String? _nonEmptyOrNull(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String _slug(String value) {
  final slug = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'item' : slug;
}
