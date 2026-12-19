import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:watch_it/watch_it.dart';

import '../constants/adaptive_layout.dart';
import '../constants/product_categories.dart';
import '../constants/stock_status.dart';
import '../contracts/ids.dart';
import '../controllers/collection_preferences_controller.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../interfaces/i_auth_service.dart';
import '../service_locator.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/collection_service.dart';
import '../services/feature_module_registry.dart';
import '../utils/collection_types.dart';
import '../utils/expiry_capture.dart';
import '../utils/stock_status.dart';
import '../utils/user_error.dart';
import '../widgets/common/adaptive_sheet.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/expiry/expiry_date_input.dart';
import '../widgets/product/estimated_expiry_indicator.dart';
import '../widgets/product/product_icon.dart';
import '../widgets/product/product_status_style.dart';
import 'product_form_view.dart';

/// The stock detail of one inventory entry: its expiry state, the used and
/// thrown-away actions with Undo, its date and location, and the
/// registration it came from (#797).
///
/// Every action names its own entry, so the same product's other batches
/// and its registration stay exactly as they were (#712 ACs 1-2).
class EntryDetailView extends WatchingStatefulWidget {
  final OwnerId ownerId;
  final InventoryEntryId entryId;

  /// When set, the view is embedded beside a list: it has no back button and
  /// calls this instead of popping once the entry was deleted.
  final VoidCallback? onDeleted;

  /// Called after stock was updated (`true`) or deleted (`null`).
  final ValueChanged<bool?>? onChanged;

  const EntryDetailView({
    super.key,
    required this.ownerId,
    required this.entryId,
    this.onDeleted,
    this.onChanged,
  });

  @override
  State<EntryDetailView> createState() => _EntryDetailViewState();
}

class _EntryDetailViewState extends State<EntryDetailView> {
  static const _undoDuration = Duration(seconds: 6);

  late final InventoryApi _inventory = getIt<InventoryApi>();
  InventoryEntryApi get _entries => _inventory as InventoryEntryApi;
  late final CatalogApi _catalog = getIt<CatalogApi>();
  late final CollectionService _collections = getIt<CollectionService>();
  late final IAuthService _auth = getIt<IAuthService>();
  late final UserErrors _errors = getIt<UserErrors>();

  InventoryEntry? _entry;
  bool _busy = false;
  Object? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final entry = await _entries.getEntry(widget.ownerId, widget.entryId);
      if (!mounted) return;
      setState(() {
        _entry = entry;
        _loadError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _loadError = error);
    }
  }

  Future<void> _change({required bool discard, required int quantity}) async {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }
    final entry = _entry;
    if (entry == null) return;
    final operationId = _operationId(discard ? 'discard' : 'consume');
    setState(() => _busy = true);
    try {
      final outcome = discard
          ? await _entries.discardEntry(
              widget.ownerId,
              entry.id,
              quantity: quantity,
              operationId: operationId,
            )
          : await _entries.consumeEntry(
              widget.ownerId,
              entry.id,
              quantity: quantity,
              operationId: operationId,
            );
      if (outcome.duplicate) return;
      _reportChange();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      final args = {'name': entry.product.name, 'quantity': '$quantity'};
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            duration: _undoDuration,
            persist: false,
            content: Text(
              discard
                  ? 'consumption.thrownAwayMessage'.tr(namedArgs: args)
                  : 'consumption.usedMessage'.tr(namedArgs: args),
            ),
            action: SnackBarAction(
              label: 'consumption.undo'.tr(),
              onPressed: () => unawaited(_undo(operationId)),
            ),
          ),
        );
    } catch (error, stack) {
      _showError(error, stack);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Puts the units of one applied effect back, once.
  Future<void> _undo(OperationId operationId) async {
    try {
      final outcome = await _inventory.revertEffect(
        widget.ownerId,
        operationId,
      );
      if (outcome.reverted) _reportChange();
      await _load();
    } catch (error, stack) {
      _showError(error, stack);
    }
  }

  Future<int?> _pickQuantity(InventoryEntry entry, {required bool discard}) {
    if (entry.quantity <= 1) return Future<int>.value(1);
    return AdaptiveSheet.show<int>(
      context,
      builder: (_) => _QuantityPicker(max: entry.quantity, discard: discard),
    );
  }

  Future<void> _use() async {
    final entry = _entry;
    if (entry == null) return;
    final quantity = await _pickQuantity(entry, discard: false);
    if (quantity == null) return;
    await _change(discard: false, quantity: quantity);
  }

  Future<void> _discard() async {
    final entry = _entry;
    if (entry == null) return;
    final quantity = await _pickQuantity(entry, discard: true);
    if (quantity == null) return;
    await _change(discard: true, quantity: quantity);
  }

  OperationId _operationId(String kind) => OperationId(
    'ui-$kind-${widget.entryId.value}-${DateTime.now().microsecondsSinceEpoch}',
  );

  Future<void> _editDate() async {
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    )) {
      return;
    }
    final entry = _entry;
    if (entry == null) return;
    final date = await AdaptiveSheet.show<DateTime>(
      context,
      builder: (_) => _EditExpirySheet(
        expiryCapture: getIt<ExpiryCapture>(),
        initialDate: entry.expiryDate,
      ),
    );
    if (date == null || !mounted) return;
    if (!FeatureModuleScope.isEnabled(
          context,
          FeatureModuleIds.expiryTracking,
        ) ||
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }
    await _run(
      () => _entries.setEntryExpiry(
        widget.ownerId,
        entry.id,
        expiryDate: date,
        estimated: false,
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('product.expiryAdded'.tr())));
  }

  Future<void> _clearDate() async {
    if (!FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    )) {
      return;
    }
    final entry = _entry;
    if (entry == null || entry.expiryDate == null) return;
    await _run(
      () => _entries.setEntryExpiry(
        widget.ownerId,
        entry.id,
        expiryDate: null,
        estimated: false,
      ),
    );
  }

  Future<void> _move() async {
    final entry = _entry;
    if (entry == null) return;
    final userId = _auth.getUserId();
    if (userId == null) return;
    final inventories = await _collections.getCollectionsForUser(
      userId,
      type: CollectionType.inventory,
    );
    if (!mounted) return;
    final destination = await showDialog<(String?, String)>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('inventory.detail.moveTitle'.tr()),
        children: [
          for (final inventory in inventories)
            if (inventory.id != entry.locationId)
              SimpleDialogOption(
                onPressed: () => Navigator.of(
                  dialogContext,
                ).pop((inventory.id, inventory.name)),
                child: Text(inventory.name),
              ),
          if (entry.locationId != null)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop((null, '')),
              child: Text('inventory.detail.noLocation'.tr()),
            ),
        ],
      ),
    );
    if (destination == null || !mounted) return;
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }
    await _run(
      () => _entries.moveEntry(
        widget.ownerId,
        entry.id,
        locationId: destination.$1,
      ),
    );
  }

  /// Opens the registration form on this stock's own registration, when the
  /// owner has one; a shared registration is read-only.
  Future<void> _editRegistration() async {
    final entry = _entry;
    if (entry == null) return;
    final registration = await _catalog.getPersonal(
      widget.ownerId,
      entry.product.productId.value,
    );
    if (!mounted) return;
    if (registration == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('inventory.detail.registrationUnavailable'.tr()),
        ),
      );
      return;
    }
    final saved = await ProductFormView.show(context, product: registration);
    if (saved == true && mounted) _reportChange();
  }

  Future<void> _delete() async {
    final entry = _entry;
    if (entry == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('inventory.detail.deleteTitle'.tr()),
        content: Text(
          'inventory.detail.deleteMessage'.tr(
            namedArgs: {'name': entry.product.name},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text('inventory.detail.deleteConfirm'.tr()),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _entries.deleteEntry(widget.ownerId, entry.id);
      widget.onChanged?.call(null);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('inventory.detail.deleted'.tr())));
      if (widget.onDeleted != null) {
        widget.onDeleted!();
      } else if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(true);
      }
    } catch (error, stack) {
      _showError(error, stack);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(Future<Object?> Function() change) async {
    setState(() => _busy = true);
    try {
      await change();
      _reportChange();
    } catch (error, stack) {
      _showError(error, stack);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _reportChange() {
    widget.onChanged?.call(true);
    _load();
  }

  void _showError(Object error, StackTrace stack) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _errors.message(error, 'common.somethingWentWrong'.tr(), stack),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final entry = _entry;
    final loadError = _loadError;
    final expiringSoonDays = watchPropertyValue(
      (CollectionPreferencesController c) => c.expiringSoonDays,
    );
    final expiryOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    );
    final writesOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.inventory,
    );

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading:
            widget.onDeleted == null && !AppBreadcrumbs.handlesBack(context),
      ),
      body: SingleChildScrollView(
        child: ContentConstraint(
          maxWidth: AdaptiveLayout.detailMaxWidth,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: entry == null
                ? _EntryLoading(error: loadError)
                : _EntryContent(
                    entry: entry,
                    busy: _busy,
                    expiringSoonDays: expiringSoonDays,
                    onUse: writesOn ? _use : null,
                    onDiscard: writesOn ? _discard : null,
                    onEditDate: expiryOn && writesOn ? _editDate : null,
                    onClearDate:
                        !writesOn || !expiryOn || entry.expiryDate == null
                        ? null
                        : _clearDate,
                    onMove: writesOn ? _move : null,
                    onEditRegistration: writesOn ? _editRegistration : null,
                    onDelete: _delete,
                  ),
          ),
        ),
      ),
    );
  }
}

class _EntryLoading extends StatelessWidget {
  const _EntryLoading({required this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Center(
        child: error == null
            ? const CircularProgressIndicator()
            : Text(
                'common.error_loading_data'.tr(),
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
      ),
    );
  }
}

class _EntryContent extends StatelessWidget {
  const _EntryContent({
    required this.entry,
    required this.busy,
    required this.expiringSoonDays,
    required this.onUse,
    required this.onDiscard,
    required this.onEditDate,
    required this.onClearDate,
    required this.onMove,
    required this.onEditRegistration,
    required this.onDelete,
  });

  final InventoryEntry entry;
  final bool busy;
  final int expiringSoonDays;
  final VoidCallback? onUse;
  final VoidCallback? onDiscard;
  final VoidCallback? onEditDate;
  final VoidCallback? onClearDate;
  final VoidCallback? onMove;
  final VoidCallback? onEditRegistration;
  final VoidCallback onDelete;

  bool get _hasStock => entry.quantity > 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final status = stockStatusOf(entry, expiringSoonDays: expiringSoonDays);
    final statusColor = status.getColor(colorScheme);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            ProductIcon(
              name: entry.product.name,
              category: entry.product.category,
              size: 56,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                entry.product.name,
                style: theme.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  fontSize: 28,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colorScheme.outlineVariant),
              ),
              child: Text(
                '${entry.quantity}',
                style: theme.textTheme.titleMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (entry.product.category != null)
          Chip(
            label: Text(ProductCategory.label(entry.product.category!)),
            labelStyle: theme.textTheme.labelLarge,
            backgroundColor: colorScheme.secondaryContainer,
            avatar: Icon(
              ProductCategory.getIcon(entry.product.category),
              size: 20,
              color: colorScheme.onSecondaryContainer,
            ),
          ),
        const SizedBox(height: 24),
        if (entry.quantity == 0 ||
            FeatureModuleScope.isEnabled(
              context,
              FeatureModuleIds.expiryTracking,
            ))
          _StatusBanner(entry: entry, status: status, statusColor: statusColor),
        if (onUse != null && onDiscard != null)
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: busy || !_hasStock ? null : onUse,
                icon: const Icon(Icons.restaurant),
                label: Text('consumption.used'.tr()),
              ),
              FilledButton.tonalIcon(
                onPressed: busy || !_hasStock ? null : onDiscard,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: Text('consumption.thrownAway'.tr()),
              ),
            ],
          ),
        const SizedBox(height: 24),
        Text(
          'inventory.detail.expiry'.tr(),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        _ExpiryRow(
          entry: entry,
          busy: busy,
          onEdit: onEditDate,
          onClear: onClearDate,
        ),
        const SizedBox(height: 24),
        Text(
          'inventory.detail.location'.tr(),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        _LocationRow(entry: entry, busy: busy, onMove: onMove),
        const SizedBox(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                'product.details'.tr(),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (onEditRegistration != null)
              IconButton(
                icon: const Icon(Icons.edit),
                tooltip: 'a11y.editProduct'.tr(),
                onPressed: onEditRegistration,
              ),
            IconButton(
              icon: Icon(Icons.delete, color: colorScheme.error),
              tooltip: 'inventory.detail.deleteTooltip'.tr(),
              onPressed: busy ? null : onDelete,
            ),
          ],
        ),
        const SizedBox(height: 8),
        _DetailsList(entry: entry),
        const SizedBox(height: 32),
      ],
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({
    required this.entry,
    required this.status,
    required this.statusColor,
  });

  final InventoryEntry entry;
  final ProductStatus status;
  final Color statusColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final days = daysUntilExpiry(entry.expiryDate);
    final message = entry.quantity == 0
        ? 'consumption.outOfStock'.tr()
        : days == null
        ? status.getMessage()
        : days == 0
        ? 'product.status_today'.tr()
        : days < 0
        ? 'product.expiredDaysAgo'.tr(namedArgs: {'days': '${days.abs()}'})
        : 'product.daysRemaining'.tr(namedArgs: {'days': '$days'});
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      margin: const EdgeInsets.only(bottom: 24),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: statusColor.withValues(alpha: 0.5), width: 2),
      ),
      child: Row(
        children: [
          Icon(status.getIcon(), color: statusColor, size: 32),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.titleMedium?.copyWith(
                color: statusColor,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpiryRow extends StatelessWidget {
  const _ExpiryRow({
    required this.entry,
    required this.busy,
    required this.onEdit,
    required this.onClear,
  });

  final InventoryEntry entry;
  final bool busy;
  final VoidCallback? onEdit;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locale = context.locale.toString();
    final expiry = entry.expiryDate;
    return Row(
      children: [
        Expanded(
          child: expiry != null && entry.estimated
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        DateFormat.yMMMd(locale).format(expiry),
                        style: theme.textTheme.bodyLarge,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const EstimatedExpiryIndicator(size: 16),
                  ],
                )
              : Text(
                  expiry == null
                      ? 'inventory.detail.noDate'.tr()
                      : DateFormat.yMMMd(locale).format(expiry),
                  style: theme.textTheme.bodyLarge,
                ),
        ),
        if (onEdit != null)
          IconButton(
            icon: const Icon(Icons.event_available),
            tooltip: 'product.addExpiry'.tr(),
            onPressed: busy ? null : onEdit,
          ),
        if (onClear != null)
          IconButton(
            icon: const Icon(Icons.event_busy),
            tooltip: 'inventory.detail.clearDate'.tr(),
            onPressed: busy ? null : onClear,
          ),
      ],
    );
  }
}

class _LocationRow extends StatelessWidget {
  const _LocationRow({
    required this.entry,
    required this.busy,
    required this.onMove,
  });

  final InventoryEntry entry;
  final bool busy;
  final VoidCallback? onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final locationId = entry.locationId;
    return Row(
      children: [
        Expanded(
          child: locationId == null
              ? Text(
                  'inventory.detail.noLocation'.tr(),
                  style: theme.textTheme.bodyLarge,
                )
              : FutureBuilder(
                  future: getIt<CollectionService>().getCollection(locationId),
                  builder: (context, snapshot) {
                    final name = snapshot.data?.name;
                    return Text(
                      name ?? locationId,
                      style: theme.textTheme.bodyLarge,
                    );
                  },
                ),
        ),
        if (onMove != null)
          IconButton(
            icon: const Icon(Icons.drive_file_move_outline),
            tooltip: 'inventory.detail.moveTooltip'.tr(),
            onPressed: busy ? null : onMove,
          ),
      ],
    );
  }
}

class _DetailsList extends StatelessWidget {
  const _DetailsList({required this.entry});

  final InventoryEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = <(String, String)>[
      ('inventory.detail.quantity'.tr(), '${entry.quantity}'),
      if (entry.product.barcode case final barcode?)
        ('inventory.detail.barcode'.tr(), barcode),
      if (entry.notes?.trim().isNotEmpty ?? false)
        ('product.description'.tr(), entry.notes!),
      if (entry.registeredAt case final at?)
        (
          'inventory.detail.registeredAt'.tr(),
          DateFormat.yMMMd(context.locale.toString()).format(at),
        ),
    ];
    return Column(
      children: [
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 140,
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
              ],
            ),
          ),
      ],
    );
  }
}

class _QuantityPicker extends StatefulWidget {
  final int max;
  final bool discard;

  const _QuantityPicker({required this.max, required this.discard});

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
        icon: Icon(
          widget.discard ? Icons.delete_sweep_outlined : Icons.restaurant,
        ),
        label: Text(
          widget.discard
              ? 'consumption.thrownAway'.tr()
              : 'consumption.used'.tr(),
        ),
      ),
    ],
  );
}

class _EditExpirySheet extends StatelessWidget {
  final ExpiryCapture expiryCapture;
  final DateTime? initialDate;

  const _EditExpirySheet({
    required this.expiryCapture,
    required this.initialDate,
  });

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        'inventory.detail.expiry'.tr(),
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 16),
      ExpiryDateInput(
        expiryCapture: expiryCapture,
        date: initialDate,
        onChanged: (value) => Navigator.of(context).pop(value),
      ),
    ],
  );
}
