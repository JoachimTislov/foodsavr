/// Interactive TTY text session (guided menu + command REPL) for FoodSavr.
library;

import 'package:contracts/ids.dart';
import 'package:contracts/product_snapshot.dart';

import '../cli_context.dart';
import '../commands/repl_command.dart';
import '../exit_codes.dart';
import '../serializers.dart';

/// Interactive text flow backed directly by [FoodSavrCliContext]'s [AppRuntime]
/// and CLI command dispatcher.
///
/// Supports both:
/// - Quick guided actions (`add`, `consume`, `discard`, `buy`, `shop-add`,
///   `expiring`, `insights`, `suggestions`, `seed`, `status`) that prompt for
///   missing values and let the user pick items by row number.
/// - Any full CLI command (e.g., `inventory list --all`, `intake parse "2x milk"`).
class InteractiveSession {
  InteractiveSession({required this.ctx, required this.dispatch});

  final FoodSavrCliContext ctx;
  final CliCommandDispatcher dispatch;

  /// Runs the interactive read-eval-print loop until the user types `quit` /
  /// `exit` or EOF is reached.
  Future<int> run() => ctx.withLockedConfig(_runLoop);

  Future<int> _runLoop() async {
    final io = ctx.io;
    io.writeln('FoodSavr Text Mode (owner: ${ctx.ownerId.value})');
    await _printBannerSummary();
    io.writeln('Type "help" for commands, or "quit" to exit.');

    while (true) {
      io.write('\nfoodsavr> ');
      final rawLine = io.readLine();
      if (rawLine == null) {
        io.writeln('');
        break;
      }
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      final tokens = splitCommandLine(line);
      if (tokens.isEmpty) continue;

      final head = tokens.first.toLowerCase();
      if (head == 'quit' || head == 'exit' || head == 'q') {
        io.writeln('Goodbye.');
        break;
      }
      if (head == 'help' || head == '?') {
        _printHelp();
        continue;
      }

      try {
        final handled = await _handleShortcut(head, tokens.sublist(1));
        if (!handled) {
          await dispatch(tokens);
        }
      } on FormatException catch (e) {
        io.writeErr('error: ${e.message}');
      } catch (e) {
        io.writeErr('error: $e');
      }
    }
    return CliExitCode.ok;
  }

  Future<void> _printBannerSummary() async {
    final rt = await ctx.runtime();
    final summary = await rt.getSummary(ctx.ownerId);
    final storage = ctx.config.inMemory ? 'in-memory' : ctx.config.storePath;
    ctx.io.writeln(
      'Stock: ${summary.inStockEntryCount} batch(es) (${summary.totalUnitsInStock} units) | '
      'Expiring: ${summary.expiringSnapshot.expired.length} expired, '
      '${summary.expiringSnapshot.expiringSoon.length} soon | '
      'Shopping: ${summary.uncheckedShoppingCount} item(s) | '
      'Store: $storage',
    );
  }

  void _printHelp() {
    ctx.io
      ..writeln('Interactive shortcuts:')
      ..writeln('  status                   Show workspace overview')
      ..writeln('  ls | inv                 List in-stock inventory batches')
      ..writeln(
        '  add                      Guided prompt to add an inventory batch',
      )
      ..writeln(
        '  consume                  Pick a batch by number and consume units',
      )
      ..writeln(
        '  discard                  Pick a batch by number and discard units',
      )
      ..writeln('  shop                     List shopping-list entries')
      ..writeln(
        '  shop-add                 Guided prompt to add a shopping item',
      )
      ..writeln(
        '  buy                      Pick a shopping item and mark it bought',
      )
      ..writeln(
        '  expiring                 Show expired and expiring-soon batches',
      )
      ..writeln('  waste                    Show 30-day waste projection')
      ..writeln('  suggest                  Show smart shopping suggestions')
      ..writeln(
        '  ingest <text>            Parse and add free text (e.g. "2x Whole Milk")',
      )
      ..writeln(
        '  seed                     Populate demo data if workspace is empty',
      )
      ..writeln('  quit | exit              Exit interactive mode')
      ..writeln('')
      ..writeln('Or enter any CLI subcommand directly, e.g.:')
      ..writeln('  inventory list --all')
      ..writeln('  shopping add "Oat milk" --qty 2')
      ..writeln('  catalog search milk')
      ..writeln('  shared-catalog list')
      ..writeln('  intake parse "3x eggs"')
      ..writeln('  export --json')
      ..writeln('  domain pause inventory');
  }

  /// Handles interactive shortcuts and guided prompts. Returns `false` when the
  /// input should be passed straight to the CLI command runner.
  Future<bool> _handleShortcut(String head, List<String> rest) async {
    switch (head) {
      case 'ls':
      case 'inv':
        if (rest.isEmpty) {
          await dispatch(['inventory', 'list']);
          return true;
        }
        return false;
      case 'shop':
        if (rest.isEmpty) {
          await dispatch(['shopping', 'list']);
          return true;
        }
        return false;
      case 'expiring':
        await dispatch(['insights', 'expiring', ...rest]);
        return true;
      case 'waste':
        await dispatch(['insights', 'waste', ...rest]);
        return true;
      case 'suggest':
        if (rest.isEmpty) {
          await dispatch(['suggestions', 'shopping']);
          return true;
        }
        return false;
      case 'add':
        if (rest.isEmpty) {
          await _guidedInventoryAdd();
          return true;
        }
        await dispatch(['inventory', 'add', ...rest]);
        return true;
      case 'consume':
        if (rest.isEmpty) {
          await _guidedStockAdjust(discard: false);
          return true;
        }
        await dispatch(['inventory', 'consume', ...rest]);
        return true;
      case 'discard':
        if (rest.isEmpty) {
          await _guidedStockAdjust(discard: true);
          return true;
        }
        await dispatch(['inventory', 'discard', ...rest]);
        return true;
      case 'shop-add':
        if (rest.isEmpty) {
          await _guidedShoppingAdd();
          return true;
        }
        await dispatch(['shopping', 'add', ...rest]);
        return true;
      case 'buy':
        if (rest.isEmpty) {
          await _guidedShoppingBuy();
          return true;
        }
        await dispatch(['shopping', 'buy', ...rest]);
        return true;
      case 'ingest':
        if (rest.isEmpty) {
          final text = _prompt('Item text (e.g. "2x Whole Milk")');
          if (text == null || text.isEmpty) {
            ctx.io.writeln('Cancelled.');
            return true;
          }
          await dispatch(['intake', 'ingest', text, '--commit']);
          return true;
        }
        await dispatch(['intake', 'ingest', ...rest, '--commit']);
        return true;
      default:
        return false;
    }
  }

  String? _prompt(String label, {String? defaultValue}) {
    final suffix = defaultValue == null ? '' : ' [$defaultValue]';
    ctx.io.write('$label$suffix: ');
    final line = ctx.io.readLine();
    if (line == null) return null;
    final trimmed = line.trim();
    if (trimmed.isEmpty && defaultValue != null) return defaultValue;
    return trimmed;
  }

  Future<void> _guidedInventoryAdd() async {
    final name = _prompt('Product name');
    if (name == null || name.isEmpty) {
      ctx.io.writeln('Cancelled.');
      return;
    }
    final qtyRaw = _prompt('Quantity', defaultValue: '1');
    if (qtyRaw == null) return;
    final qty = int.tryParse(qtyRaw);
    if (qty == null || qty <= 0) {
      ctx.io.writeErr('Quantity must be a positive integer.');
      return;
    }
    final expiryRaw = _prompt('Expiry date (YYYY-MM-DD, blank for none)');
    if (expiryRaw == null) return;
    DateTime? expiryDate;
    if (expiryRaw.isNotEmpty) {
      expiryDate = parseIsoDate(expiryRaw);
    }
    final location = _prompt('Location (e.g. fridge, blank for none)');
    if (location == null) return;

    final rt = await ctx.runtime();
    final now = ctx.clock.now().toUtc();
    final opId = OperationId('repl:add:${now.microsecondsSinceEpoch}');
    final slug = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final entry = await rt.inventoryEntries.addEntry(
      ctx.ownerId,
      product: ProductSnapshot(
        productId: ProductId(slug.isEmpty ? 'item' : slug),
        name: name,
      ),
      quantity: qty,
      operationId: opId,
      expiryDate: expiryDate,
      registeredAt: now,
      locationId: location.isEmpty ? null : location,
    );
    await rt.suggestions.invalidateCache(ctx.ownerId);
    ctx.io.writeln(
      'Added ${entry.id.value}: ${entry.product.name} x${entry.quantity}.',
    );
  }

  Future<void> _guidedStockAdjust({required bool discard}) async {
    final rt = await ctx.runtime();
    final entries = (await rt.inventoryEntries.listEntries(
      ctx.ownerId,
    )).where((e) => e.quantity > 0).toList();
    if (entries.isEmpty) {
      ctx.io.writeln('No in-stock inventory batches available.');
      return;
    }

    ctx.writeTable(
      ['#', 'ID', 'PRODUCT', 'QTY', 'EXPIRY'],
      [
        for (var i = 0; i < entries.length; i++)
          [
            '${i + 1}',
            entries[i].id.value,
            entries[i].product.name,
            '${entries[i].quantity}',
            formatIsoDate(entries[i].expiryDate) ?? '-',
          ],
      ],
    );

    final verb = discard ? 'discard' : 'consume';
    final pickRaw = _prompt('Select batch # to $verb (blank to cancel)');
    if (pickRaw == null || pickRaw.isEmpty) {
      ctx.io.writeln('Cancelled.');
      return;
    }
    final index = int.tryParse(pickRaw);
    if (index == null || index < 1 || index > entries.length) {
      ctx.io.writeErr('Invalid selection "$pickRaw".');
      return;
    }
    final chosen = entries[index - 1];
    final qtyRaw = _prompt('Quantity to $verb', defaultValue: '1');
    if (qtyRaw == null) return;
    final qty = int.tryParse(qtyRaw);
    if (qty == null || qty <= 0) {
      ctx.io.writeErr('Quantity must be a positive integer.');
      return;
    }

    final opId = OperationId(
      'repl:$verb:${ctx.clock.now().toUtc().microsecondsSinceEpoch}',
    );
    if (discard) {
      await rt.inventoryEntries.discardEntry(
        ctx.ownerId,
        chosen.id,
        quantity: qty,
        operationId: opId,
      );
    } else {
      await rt.inventoryEntries.consumeEntry(
        ctx.ownerId,
        chosen.id,
        quantity: qty,
        operationId: opId,
      );
    }
    await rt.suggestions.invalidateCache(ctx.ownerId);
    final updated = await rt.inventoryEntries.getEntry(ctx.ownerId, chosen.id);
    ctx.io.writeln(
      '${discard ? 'Discarded' : 'Consumed'} $qty of ${chosen.product.name}; '
      'remaining: ${updated?.quantity ?? 0}.',
    );
  }

  Future<void> _guidedShoppingAdd() async {
    final name = _prompt('Item name');
    if (name == null || name.isEmpty) {
      ctx.io.writeln('Cancelled.');
      return;
    }
    final qtyRaw = _prompt('Quantity', defaultValue: '1');
    if (qtyRaw == null) return;
    final qty = int.tryParse(qtyRaw);
    if (qty == null || qty <= 0) {
      ctx.io.writeErr('Quantity must be a positive integer.');
      return;
    }
    final listId = _prompt('List ID', defaultValue: 'default');
    if (listId == null) return;

    final rt = await ctx.runtime();
    final created = await rt.shoppingLists.addFreeTextEntry(
      ctx.ownerId,
      listId: listId.isEmpty ? 'default' : listId,
      name: name,
      quantity: qty,
    );
    ctx.io.writeln(
      'Added shopping item ${created.id.value}: '
      '${created.product.name} x${created.quantity}.',
    );
  }

  Future<void> _guidedShoppingBuy() async {
    final rt = await ctx.runtime();
    final unchecked = (await rt.shoppingLists.listEntries(
      ctx.ownerId,
    )).where((e) => !e.checked).toList();
    if (unchecked.isEmpty) {
      ctx.io.writeln('No unchecked shopping items.');
      return;
    }

    ctx.writeTable(
      ['#', 'ID', 'ITEM', 'QTY', 'LIST'],
      [
        for (var i = 0; i < unchecked.length; i++)
          [
            '${i + 1}',
            unchecked[i].id.value,
            unchecked[i].product.name,
            '${unchecked[i].quantity}',
            unchecked[i].listId,
          ],
      ],
    );

    final pickRaw = _prompt('Select item # to mark bought (blank to cancel)');
    if (pickRaw == null || pickRaw.isEmpty) {
      ctx.io.writeln('Cancelled.');
      return;
    }
    final index = int.tryParse(pickRaw);
    if (index == null || index < 1 || index > unchecked.length) {
      ctx.io.writeErr('Invalid selection "$pickRaw".');
      return;
    }
    final chosen = unchecked[index - 1];
    final outcome = await rt.shoppingBuy.markBought(ctx.ownerId, chosen.id);
    await rt.suggestions.invalidateCache(ctx.ownerId);
    if (outcome.queued) {
      ctx.io.writeln(
        'Queued buy for ${chosen.product.name} (inventory is paused).',
      );
    } else {
      ctx.io.writeln(
        'Bought ${chosen.product.name} x${chosen.quantity} -> added to inventory.',
      );
    }
  }
}

/// Splits an interactive REPL line into shell-style tokens supporting single
/// and double quotes and backslash escapes.
List<String> splitCommandLine(String input) {
  final tokens = <String>[];
  final current = StringBuffer();
  var inSingle = false;
  var inDouble = false;
  var hasToken = false;

  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (ch == r'\' && !inSingle && i + 1 < input.length) {
      current.write(input[++i]);
      hasToken = true;
      continue;
    }
    if (ch == "'" && !inDouble) {
      inSingle = !inSingle;
      hasToken = true;
      continue;
    }
    if (ch == '"' && !inSingle) {
      inDouble = !inDouble;
      hasToken = true;
      continue;
    }
    if (!inSingle && !inDouble && RegExp(r'\s').hasMatch(ch)) {
      if (hasToken) {
        tokens.add(current.toString());
        current.clear();
        hasToken = false;
      }
      continue;
    }
    current.write(ch);
    hasToken = true;
  }

  if (inSingle || inDouble) {
    throw const FormatException('Unterminated quote in command.');
  }
  if (hasToken) {
    tokens.add(current.toString());
  }
  return tokens;
}
