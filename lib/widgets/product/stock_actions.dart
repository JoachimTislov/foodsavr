import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../models/inventory_command.dart';
import '../../models/product_model.dart';
import '../../services/product_service.dart';
import '../../utils/user_error.dart';
import '../common/adaptive_sheet.dart';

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
  final ProductService _service;
  final UserErrors _errors;

  const StockActions(this._service, this._errors);

  /// Records a used or thrown-away action on [product], asking how many when it
  /// has more than one unit, and offers Undo. [onChanged] receives the product
  /// after the action and again after an undo; it may run after the caller was
  /// disposed.
  Future<void> perform(
    BuildContext context,
    Product product,
    InventoryCommandType type, {
    void Function(Product product)? onChanged,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    var quantity = 1;
    if (product.quantity > 1) {
      final picked = await AdaptiveSheet.show<int>(
        context,
        builder: (_) => _QuantityPicker(type: type, max: product.quantity),
      );
      if (picked == null) return;
      quantity = picked;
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

    Future<void> undo(StockCommandResult result) async {
      try {
        onChanged?.call(await _service.undoStockCommand(result));
      } catch (e, stack) {
        showError(e, stack);
      }
    }

    try {
      final result = await _service.takeStock(
        product.id,
        type: type,
        quantity: quantity,
      );
      final taken = result.commands.fold(0, (sum, c) => sum + c.quantity);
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
}

/// The two actions as buttons; disabled while out of stock.
class StockActionButtons extends StatefulWidget {
  final StockActions actions;
  final Product product;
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
/// right for used, left for thrown away, or long-press (secondary click) for a
/// menu.
class StockActionGestures extends StatelessWidget {
  final StockActions actions;
  final Product product;
  final VoidCallback onChanged;
  final Widget child;

  const StockActionGestures({
    super.key,
    required this.actions,
    required this.product,
    required this.onChanged,
    required this.child,
  });

  Future<void> _perform(BuildContext context, InventoryCommandType type) =>
      actions.perform(context, product, type, onChanged: (_) => onChanged());

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final type = await showMenu<InventoryCommandType>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        for (final type in _actions)
          PopupMenuItem(
            value: type,
            child: Row(
              children: [
                Icon(_icon(type)),
                const SizedBox(width: 12),
                Text(_label(type)),
              ],
            ),
          ),
      ],
    );
    if (type != null && context.mounted) await _perform(context, type);
  }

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
    if (product.quantity <= 0 || product.isGlobal) return child;
    return Semantics(
      customSemanticsActions: {
        for (final type in _actions)
          CustomSemanticsAction(label: _label(type)): () =>
              unawaited(_perform(context, type)),
      },
      child: GestureDetector(
        // The custom actions above are the accessible route; they join the
        // card's own labelled node.
        excludeFromSemantics: true,
        onLongPressStart: (details) =>
            unawaited(_showMenu(context, details.globalPosition)),
        onSecondaryTapUp: (details) =>
            unawaited(_showMenu(context, details.globalPosition)),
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
