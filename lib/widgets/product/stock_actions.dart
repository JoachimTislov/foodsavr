import 'dart:async';
import 'dart:math';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../contracts/ids.dart';
import '../../contracts/stock_command.dart';
import '../../contracts/stock_line.dart';
import '../../domains/intake/api.dart';
import '../../domains/inventory/api.dart';
import '../../models/inventory_command.dart';
import '../../models/product_model.dart';
import '../../models/stocked_product.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/feature_module_registry.dart';
import '../../services/product_service.dart';
import '../../utils/user_error.dart';
import '../common/adaptive_sheet.dart';
import '../common/quick_actions.dart';

const _undoDuration = Duration(seconds: 6);

const _actions = [
  InventoryCommandType.consumed,
  InventoryCommandType.discarded,
];

String _label(InventoryCommandType type) =>
    type == InventoryCommandType.consumed
    ? 'consumption.used'.tr()
    : 'consumption.thrownAway'.tr();

String _message(InventoryCommandType type, String name, int quantity) {
  final args = {'name': name, 'quantity': '$quantity'};
  return type == InventoryCommandType.consumed
      ? 'consumption.usedMessage'.tr(namedArgs: args)
      : 'consumption.thrownAwayMessage'.tr(namedArgs: args);
}

IconData _icon(InventoryCommandType type) =>
    type == InventoryCommandType.consumed
    ? Icons.restaurant
    : Icons.delete_sweep_outlined;

/// Runs the used and thrown-away actions with their quantity picker and Undo.
class StockActions {
  final ProductService? _service;
  final InventoryApi? _inventory;
  final InventoryEntryApi? _entries;
  final IntakeReceiptLineTracker? _receiptLines;
  final UserErrors _errors;

  const StockActions(
    ProductService service,
    this._errors, {
    InventoryApi? inventory,
    InventoryEntryApi? entries,
    IntakeReceiptLineTracker? receiptLines,
  }) : _service = service,
       _inventory = inventory,
       _entries = entries,
       _receiptLines = receiptLines;

  /// Runs stock actions directly against the inventory domain (#844) without
  /// reading or mutating legacy `products` documents.
  const StockActions.inventory(
    InventoryApi inventory,
    this._errors, {
    InventoryEntryApi? entries,
    IntakeReceiptLineTracker? receiptLines,
  }) : _inventory = inventory,
       _entries = entries,
       _receiptLines = receiptLines,
       _service = null;

  static final _random = Random.secure();
  static Future<void>? _queue;

  static String _newOperationId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static Future<T> _serialized<T>(Future<T> Function() change) {
    final pending = _queue;
    final result = pending == null ? change() : pending.then((_) => change());
    late final Future<void> settled;
    settled = result.then<void>((_) {}, onError: (Object _) {}).whenComplete(
      () {
        if (identical(_queue, settled)) _queue = null;
      },
    );
    _queue = settled;
    return result;
  }

  static bool _owns(InventoryEntry entry, String productId) =>
      entry.product.productId.value == productId ||
      entry.legacyProductId == productId;

  /// Records a used or thrown-away action on [product], asking how many when it
  /// has more than one unit, and offers Undo. [onChanged] receives the product
  /// after the action and again after an undo; it may run after the caller was
  /// disposed.
  Future<void> perform(
    BuildContext context,
    StockedProduct product,
    InventoryCommandType type, {
    void Function(Product product)? onChanged,
    int? quantity,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    var take = quantity ?? 1;
    if (quantity == null && product.quantity > 1) {
      final picked = await AdaptiveSheet.show<int>(
        context,
        builder: (_) => _QuantityPicker(type: type, max: product.quantity),
      );
      if (picked == null) return;
      take = picked;
    } else if (quantity != null) {
      take = quantity.clamp(1, product.quantity);
    }
    if (!context.mounted) return;
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }

    void showError(Object error, StackTrace stack) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            _errors.message(error, 'consumption.error'.tr(), stack),
          ),
        ),
      );
    }

    final inventory = _inventory;
    if (inventory != null) {
      await _performInventory(
        inventory: inventory,
        messenger: messenger,
        product: product,
        type: type,
        quantity: take,
        showError: showError,
        onChanged: onChanged,
      );
      return;
    }

    final service = _service!;

    Future<void> undo(StockCommandResult result) async {
      try {
        onChanged?.call(await service.undoStockCommand(result));
      } catch (e, stack) {
        showError(e, stack);
      }
    }

    try {
      final result = await service.takeStock(
        product.id,
        type: type,
        quantity: take,
      );
      final taken = result.commands.isEmpty
          ? result.units
          : result.commands.fold(0, (sum, c) => sum + c.quantity);
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: _undoDuration,
            persist: false,
            content: Text(_message(type, product.name, taken)),
            action: SnackBarAction(
              label: 'consumption.undo'.tr(),
              onPressed: () => unawaited(undo(result)),
            ),
          ),
        );
      onChanged?.call(result.product);
    } catch (e, stack) {
      showError(e, stack);
    }
  }

  Future<void> _performInventory({
    required InventoryApi inventory,
    required ScaffoldMessengerState messenger,
    required StockedProduct product,
    required InventoryCommandType type,
    required int quantity,
    required void Function(Object error, StackTrace stack) showError,
    void Function(Product product)? onChanged,
  }) async {
    try {
      final owner = OwnerId(product.userId);
      final (:operationId, :taken, :unmatchedUnits) = await _serialized(
        () async {
          final int available;
          final entries = _entries;
          if (entries != null) {
            final mine = [
              for (final entry in await entries.listEntries(owner))
                if (_owns(entry, product.id)) entry,
            ];
            available = mine.fold<int>(0, (sum, entry) => sum + entry.quantity);
          } else {
            available = product.quantity;
          }
          if (quantity < 1 || available <= 0) {
            throw StateError('Product is out of stock: ${product.id}');
          }
          final take = min(quantity, available);
          final open = _receiptLines?.openUnitsFor(product.id) ?? 0;
          final unmatched = min(take, open);
          if (unmatched > 0) {
            _receiptLines?.consume(product.id, unmatched);
          }
          final operationId = OperationId(_newOperationId());
          final line = StockLine(
            product: product.snapshot,
            quantity: take.toDouble(),
          );
          final now = DateTime.now();
          final command = type == InventoryCommandType.consumed
              ? ConsumeStockCommand(
                  operationId: operationId,
                  ownerId: owner,
                  lines: [line],
                  occurredAt: now,
                )
              : DiscardStockCommand(
                  operationId: operationId,
                  ownerId: owner,
                  lines: [line],
                  occurredAt: now,
                );
          await inventory.applyStock(command);
          return (
            operationId: operationId,
            taken: take,
            unmatchedUnits: unmatched,
          );
        },
      );

      Future<void> undo() async {
        try {
          await _serialized(() async {
            await inventory.revertEffect(owner, operationId);
            if (unmatchedUnits > 0) {
              _receiptLines?.restore(product.id, unmatchedUnits);
            }
          });
          onChanged?.call(product.product);
        } catch (e, stack) {
          showError(e, stack);
        }
      }

      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: _undoDuration,
            persist: false,
            content: Text(_message(type, product.name, taken)),
            action: SnackBarAction(
              label: 'consumption.undo'.tr(),
              onPressed: () => unawaited(undo()),
            ),
          ),
        );
      onChanged?.call(product.product);
    } catch (e, stack) {
      showError(e, stack);
    }
  }
}

/// The two actions as buttons; disabled while out of stock.
class StockActionButtons extends StatefulWidget {
  final StockActions actions;
  final StockedProduct product;
  final void Function(Product product) onChanged;

  const StockActionButtons({
    super.key,
    required this.actions,
    required this.product,
    required this.onChanged,
  });

  @override
  State<StockActionButtons> createState() => _StockActionButtonsState();
}

class _StockActionButtonsState extends State<StockActionButtons> {
  bool _busy = false;

  Future<void> _perform(InventoryCommandType type) async {
    setState(() => _busy = true);
    await widget.actions.perform(
      context,
      widget.product,
      type,
      onChanged: widget.onChanged,
    );
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = !_busy && widget.product.quantity > 0;
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        for (final type in _actions)
          FilledButton.tonalIcon(
            onPressed: enabled ? () => _perform(type) : null,
            icon: Icon(_icon(type)),
            label: Text(_label(type)),
          ),
      ],
    );
  }
}

/// Adds the two actions to a product card without changing its layout: swipe
/// right for used, left for thrown away, or use its [QuickActions] menu.
class StockActionGestures extends StatelessWidget {
  final StockActions actions;
  final StockedProduct product;
  final VoidCallback onChanged;
  final Widget child;

  /// Enters selection mode from the menu.
  final VoidCallback? onSelect;

  const StockActionGestures({
    super.key,
    required this.actions,
    required this.product,
    required this.onChanged,
    required this.child,
    this.onSelect,
  });

  Future<void> _perform(BuildContext context, InventoryCommandType type) =>
      actions.perform(context, product, type, onChanged: (_) => onChanged());

  Widget _background(
    BuildContext context,
    InventoryCommandType type,
    AlignmentGeometry alignment,
  ) => Container(
    alignment: alignment,
    padding: const EdgeInsets.symmetric(horizontal: 24),
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(_icon(type)),
        // One line: the revealed strip starts only a few pixels wide.
        Text(_label(type), softWrap: false),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (product.isGlobal) return child;
    final inStock = product.quantity > 0;
    final onSelect = this.onSelect;
    final select = [
      if (onSelect != null)
        QuickAction(
          label: 'selection.action'.tr(),
          icon: Icons.checklist,
          onSelected: onSelect,
        ),
    ];
    if (!inStock) return QuickActions(actions: select, child: child);
    return QuickActions(
      actions: [
        for (final type in _actions)
          QuickAction(
            label: _label(type),
            icon: _icon(type),
            onSelected: () => unawaited(_perform(context, type)),
          ),
        ...select,
      ],
      child: Dismissible(
        key: ValueKey('stock-${product.id}'),
        background: _background(
          context,
          InventoryCommandType.consumed,
          AlignmentDirectional.centerStart,
        ),
        secondaryBackground: _background(
          context,
          InventoryCommandType.discarded,
          AlignmentDirectional.centerEnd,
        ),
        // The card stays; the list reloads with the new stock.
        confirmDismiss: (direction) async {
          unawaited(
            _perform(
              context,
              direction == DismissDirection.startToEnd
                  ? InventoryCommandType.consumed
                  : InventoryCommandType.discarded,
            ),
          );
          return false;
        },
        child: child,
      ),
    );
  }
}

class _QuantityPicker extends StatefulWidget {
  final InventoryCommandType type;
  final int max;

  const _QuantityPicker({required this.type, required this.max});

  @override
  State<_QuantityPicker> createState() => _QuantityPickerState();
}

class _QuantityPickerState extends State<_QuantityPicker> {
  int _quantity = 1;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'consumption.howMany'.tr(),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 16),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            icon: const Icon(Icons.remove),
            tooltip: 'a11y.decreaseQuantity'.tr(),
            onPressed: _quantity > 1 ? () => setState(() => _quantity--) : null,
          ),
          Text('$_quantity', style: Theme.of(context).textTheme.titleLarge),
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: 'a11y.increaseQuantity'.tr(),
            onPressed: _quantity < widget.max
                ? () => setState(() => _quantity++)
                : null,
          ),
        ],
      ),
      const SizedBox(height: 16),
      FilledButton.icon(
        onPressed: () => Navigator.of(context).pop(_quantity),
        icon: Icon(_icon(widget.type)),
        label: Text(_label(widget.type)),
      ),
    ],
  );
}
