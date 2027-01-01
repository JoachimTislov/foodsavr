import 'package:clock/clock.dart';
import 'package:core/core.dart' show IngestionSource, ShelfLifeInferer;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../constants/product_categories.dart';
import '../controllers/collection_preferences_controller.dart';
import '../contracts/ids.dart';
import '../contracts/stock_command.dart';
import '../contracts/stock_line.dart';
import '../domains/catalog/api.dart';
import '../domains/inventory/api.dart';
import '../models/registration_draft.dart';
import '../service_locator.dart';
import '../interfaces/i_auth_service.dart';
import '../services/camera_capability.dart';
import '../services/collection_service.dart';
import '../services/scan_stock_service.dart';
import '../services/feature_module_registry.dart';
import '../widgets/product/quantity_section.dart';
import '../views/expiry_scan_view.dart';
import '../widgets/product/expiries_section.dart';
import '../widgets/product/global_essentials_picker.dart';
import '../widgets/product/product_lookup_panel.dart';
import '../widgets/product/product_save_error_banner.dart';
import '../widgets/common/adaptive_sheet.dart';
import '../widgets/common/feature_module_resolver_scope.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../services/feature_module_resolver.dart';
import '../utils/expiry_date_picker.dart';
import '../utils/in_flight_guard.dart';
import '../utils/open_external_url.dart';
import '../utils/user_error.dart';

class ProductFormView extends StatelessWidget {
  /// The existing registration being edited. Mutually exclusive with
  /// [prefill] and [candidate].
  final CatalogEntry? product;

  /// An unsaved registration (for example from a barcode scan) that
  /// prefills the form; saving it creates a new registration with its
  /// stock.
  final RegistrationDraft? prefill;

  /// A catalog match that prefills a new registration.
  final CatalogEntry? candidate;
  final String? initialCollectionId;

  const ProductFormView({
    super.key,
    this.product,
    this.prefill,
    this.candidate,
    this.initialCollectionId,
  }) : assert(
         product == null || (prefill == null && candidate == null),
         'Editing a registration starts from it alone.',
       );

  /// Shows the product form as a bottom sheet on Compact windows and a dialog
  /// on wider ones.
  ///
  /// Pass [product] to edit an existing registration, or [prefill] to create
  /// a new one from partial data, or [candidate] to create one from a
  /// catalog match. Returns `true` when a registration was saved.
  static Future<bool?> show(
    BuildContext context, {
    CatalogEntry? product,
    RegistrationDraft? prefill,
    CatalogEntry? candidate,
    String? collectionId,
    Future<bool> Function(Uri uri)? openUrl,
  }) async {
    assert(product == null || (prefill == null && candidate == null));
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return null;
    }
    // New stock without a target goes to the default inventory.
    if (product == null && collectionId == null) {
      collectionId = await getIt<CollectionPreferencesController>()
          .resolveDefaultInventoryId();
      if (!context.mounted) return null;
    }
    // The sheet can open above the shell, so it keeps the caller's modules.
    final resolver =
        context
            .findAncestorWidgetOfExactType<FeatureModuleResolverScope>()
            ?.resolver ??
        (getIt.isRegistered<FeatureModuleResolver>()
            ? getIt<FeatureModuleResolver>()
            : null);
    final scope = context.getInheritedWidgetOfExactType<FeatureModuleScope>();
    return AdaptiveSheet.show<bool>(
      context,
      builder: (_) {
        final content = _ProductFormContent(
          product: product,
          prefill: prefill,
          candidate: candidate,
          initialCollectionId: collectionId,
          openUrl: openUrl,
        );
        if (resolver != null) {
          return FeatureModuleResolverScope(resolver: resolver, child: content);
        }
        return scope == null
            ? content
            : FeatureModuleScope(modules: scope.modules, child: content);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return const SizedBox.shrink();
  }
}

class _ProductFormContent extends StatefulWidget {
  final CatalogEntry? product;
  final RegistrationDraft? prefill;
  final CatalogEntry? candidate;
  final String? initialCollectionId;
  final Future<bool> Function(Uri uri)? openUrl;

  const _ProductFormContent({
    this.product,
    this.prefill,
    this.candidate,
    this.initialCollectionId,
    this.openUrl,
  });

  @override
  State<_ProductFormContent> createState() => _ProductFormContentState();
}

class _ProductFormContentState extends State<_ProductFormContent> {
  final _formKey = GlobalKey<FormState>();
  late final CatalogApi _catalog = getIt<CatalogApi>();
  late final InventoryApi _inventory = getIt<InventoryApi>();
  InventoryEntryApi get _entries => _inventory as InventoryEntryApi;
  late final CollectionService _collectionService = getIt<CollectionService>();
  late final IAuthService _authService = getIt<IAuthService>();
  late final String? _userId = _authService.getUserId();

  late TextEditingController _nameController;
  late TextEditingController _descriptionController;
  String? _selectedCategory;

  /// Known category keys, plus a free-form category the product already has.
  List<String> get _categoryKeys => [
    ...ProductCategory.allKeys,
    if (_selectedCategory case final custom?
        when !ProductCategory.allKeys.contains(custom))
      custom,
  ];
  int _undatedQuantity = 0;
  List<DraftBatch> _batches = [];

  bool _isSaving = false;
  String? _saveError;
  final _saveGuard = InFlightGuard();
  final _suggestGuard = InFlightGuard();
  bool _browsingEssentials = false;
  CatalogEntry? _selectedEssential;
  String? _barcode;
  String? _imageUrl;
  List<String> _tags = const [];

  final _shelfLife = ShelfLifeInferer();

  /// Expiry pre-filled from the category; replaced while the user has not
  /// touched the batch list.
  DraftBatch? _suggested;

  /// Set once the user removes a batch; later category changes must not
  /// re-add a suggestion the user deleted.
  bool _batchesEdited = false;

  /// The registration an earlier attempt saved; a retry only repeats its
  /// stock writes, which the inventory ledger makes idempotent.
  CatalogEntry? _created;

  bool get _isEditing => widget.product != null;

  /// False while expiry tracking is off: the form keeps stock undated.
  bool _expiryOn = true;
  bool _closingForModule = false;

  /// Whether the camera can read an expiry date; the scan action stays hidden
  /// where it cannot (#1251).
  bool _canScanExpiry = false;

  /// The barcode a later scan looks up: padded to 13 digits, like a scan.
  String? _storedBarcode(String? barcode) =>
      barcode == null || barcode.isEmpty ? barcode : normalizeBarcode(barcode);

  @override
  void initState() {
    super.initState();
    final source = widget.product;
    final prefill = widget.prefill;
    final candidate = widget.candidate;
    _nameController = TextEditingController(
      text: source?.name ?? prefill?.name ?? '',
    );
    _descriptionController = TextEditingController(text: source?.notes ?? '');
    _selectedCategory = ProductCategory.normalize(
      source?.category ?? prefill?.category,
    );
    _undatedQuantity = prefill?.undatedQuantity ?? 0;
    _batches = [
      for (final batch in prefill?.batches ?? const <DraftBatch>[])
        DraftBatch(
          quantity: batch.quantity,
          expiryDate: batch.expiryDate,
          estimated: batch.estimated,
          estimatedFromHistory: batch.estimatedFromHistory,
          registeredAt: batch.registeredAt,
        ),
    ];
    _barcode = _storedBarcode(source?.barcode ?? prefill?.barcode);
    _imageUrl = source?.imageUrl ?? prefill?.imageUrl;
    _tags = source?.tags ?? prefill?.tags ?? const [];
    if (candidate case final match?) _fillFrom(match);
    if (!_isEditing) _ensureStock();
    getIt<CameraCapability>().hasTextScanner().then((canScan) {
      if (mounted) setState(() => _canScanExpiry = canScan);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_closingForModule &&
        !FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      _closingForModule = true;
      scheduleModuleOffPop(context);
    }
    final expiryOn = FeatureModuleScope.isEnabled(
      context,
      FeatureModuleIds.expiryTracking,
    );
    if (_expiryOn == expiryOn) return;
    _expiryOn = expiryOn;
    if (!expiryOn) _dropExpiryBatches();
  }

  /// Moves dated draft units onto the undated quantity.
  void _dropExpiryBatches() {
    var dated = 0;
    for (final batch in _batches) {
      dated += batch.quantity;
    }
    _batches = [];
    _suggested = null;
    if (dated > 0) _undatedQuantity += dated;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _saveGuard.dispose();
    _suggestGuard.dispose();
    super.dispose();
  }

  void _applyEssential(CatalogEntry essential) {
    setState(() {
      _selectedEssential = essential;
      _nameController.text = essential.name;
      _descriptionController.text = essential.notes ?? '';
      _selectedCategory = ProductCategory.normalize(essential.category);
      final prefill = widget.prefill;
      _barcode = _storedBarcode(prefill?.barcode ?? essential.barcode);
      _imageUrl = essential.imageUrl ?? prefill?.imageUrl;
      _tags = essential.tags.isNotEmpty
          ? essential.tags
          : prefill?.tags ?? const [];
      _browsingEssentials = false;
      _refreshSuggestedExpiry();
      if (_batches.isNotEmpty && (prefill?.undatedQuantity ?? 0) == 0) {
        _undatedQuantity = 0;
      }
    });
  }

  /// Prefills the form with a catalog match, replacing an earlier choice.
  void _fillFrom(CatalogEntry candidate) {
    _selectedEssential = null;
    if (candidate.name.trim().isNotEmpty) {
      _nameController.text = candidate.name;
    }
    final prefill = widget.prefill;
    _barcode = _storedBarcode(prefill?.barcode ?? candidate.barcode);
    _imageUrl = candidate.imageUrl ?? prefill?.imageUrl;
    _tags = candidate.tags;
    _selectedCategory =
        candidate.category ??
        ProductCategory.forOffTags(candidate.tags) ??
        _selectedCategory;
    _refreshSuggestedExpiry();
    if (_batches.isNotEmpty && (prefill?.undatedQuantity ?? 0) == 0) {
      _undatedQuantity = 0;
    }
  }

  /// Suggests an expiry for the new choice and keeps at least one unit.
  void _ensureStock() {
    _refreshSuggestedExpiry();
    if (_batches.isEmpty && _undatedQuantity == 0) {
      _undatedQuantity = 1;
    }
  }

  Future<void> _quickAddEssential(CatalogEntry essential) async {
    final userId = _userId;
    if (userId == null || _isSaving) return;

    setState(() {
      _isSaving = true;
      _saveError = null;
    });
    try {
      final normalizedCategory = ProductCategory.normalize(essential.category);
      final estimate = _shelfLife.estimate(
        category: normalizedCategory,
        normalizedName: essential.name.trim().toLowerCase(),
      );
      final suggestedDate = !_expiryOn || estimate == null
          ? null
          : DateUtils.dateOnly(clock.now().add(Duration(days: estimate.days)));
      // Dates the user already captured win over the category suggestion.
      final captured = [
        for (final batch in _batches)
          if (!identical(batch, _suggested)) batch,
      ];
      final hasStock = captured.isNotEmpty || _undatedQuantity > 0;
      await _registerAndPlace(
        name: essential.name,
        notes: essential.notes,
        category: normalizedCategory,
        barcode: _storedBarcode(widget.prefill?.barcode ?? essential.barcode),
        imageUrl: essential.imageUrl,
        tags: essential.tags,
        source: IngestionSource.freeText,
        globalProductId: essential.id,
        undatedQuantity: hasStock
            ? _undatedQuantity
            : (suggestedDate == null ? 1 : 0),
        batches: !_expiryOn
            ? const []
            : hasStock
            ? captured
            : [
                if (suggestedDate != null)
                  DraftBatch(
                    quantity: 1,
                    expiryDate: suggestedDate,
                    estimated: true,
                    registeredAt: clock.now(),
                  ),
              ],
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e, stack) {
      final message = getIt<UserErrors>().message(
        e,
        'product.saveError'.tr(),
        stack,
      );
      if (mounted) setState(() => _saveError = message);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _save() => _saveGuard.run(() async {
    if (!FeatureModuleScope.isEnabled(context, FeatureModuleIds.inventory)) {
      return;
    }
    final userId = _userId;
    if (!_formKey.currentState!.validate() || userId == null) return;

    setState(() {
      _isSaving = true;
      _saveError = null;
    });

    try {
      final essential = _selectedEssential;
      final edited = widget.product;
      if (edited != null) {
        await _catalog.savePersonal(
          CatalogEntry(
            id: edited.id,
            ownerId: edited.ownerId,
            name: _nameController.text,
            barcode: _barcode,
            category: _selectedCategory,
            unit: edited.unit,
            imageUrl: _imageUrl,
            source: edited.source,
            notes: _descriptionController.text,
            tags: _tags,
            globalProductId: essential?.id ?? edited.globalProductId,
            createdAt: edited.createdAt,
          ),
        );
      } else {
        final prefill = widget.prefill;
        await _registerAndPlace(
          name: _nameController.text,
          notes: _descriptionController.text,
          category: _selectedCategory,
          barcode: _barcode,
          imageUrl: _imageUrl,
          tags: _tags,
          source: prefill?.source ?? IngestionSource.freeText,
          globalProductId: essential?.id ?? prefill?.globalProductId,
          undatedQuantity: _expiryOn
              ? _undatedQuantity
              : _undatedQuantity +
                    _batches.fold<int>(0, (sum, batch) => sum + batch.quantity),
          batches: _expiryOn ? _batches : const [],
        );
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e, stack) {
      final message = getIt<UserErrors>().message(
        e,
        'product.saveError'.tr(),
        stack,
      );
      if (mounted) setState(() => _saveError = message);
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  });

  /// Registers the draft as one personal catalog entry and places its
  /// units as inventory batches: undated units in one entry, each dated
  /// batch in its own. Nothing here is written onto the catalog document.
  ///
  /// Every write keys an operation id off the registration, so a retry after
  /// a partial failure applies nothing twice.
  Future<void> _registerAndPlace({
    required String name,
    required String? notes,
    required String? category,
    required String? barcode,
    required String? imageUrl,
    required List<String> tags,
    required IngestionSource source,
    required String? globalProductId,
    required int undatedQuantity,
    required List<DraftBatch> batches,
  }) async {
    final userId = _userId!;
    final collectionId = widget.initialCollectionId;
    var locationId = collectionId;
    if (collectionId != null) {
      final collection = await _collectionService.getCollection(collectionId);
      // Another owner's collection never receives the stock; it lands
      // unassigned instead, and the caller's reload shows where.
      if (collection == null || collection.userId != userId) {
        locationId = null;
      }
    }

    final created = _created ??= await _catalog.savePersonal(
      CatalogEntry(
        id: '',
        ownerId: OwnerId(userId),
        name: name,
        barcode: barcode,
        category: category,
        imageUrl: imageUrl,
        source: source.name,
        notes: notes,
        tags: tags,
        globalProductId: globalProductId,
      ),
    );
    final snapshot = created.toSnapshot();
    final registeredAt = clock.now();

    if (undatedQuantity > 0) {
      await _inventory.applyStock(
        AddStockCommand(
          operationId: OperationId('form-${created.id}-undated'),
          ownerId: OwnerId(userId),
          lines: [
            StockLine(product: snapshot, quantity: undatedQuantity.toDouble()),
          ],
          occurredAt: registeredAt,
        ),
      );
      final pool = InventoryEntryId('p_${created.id}');
      if (locationId != null) {
        await _entries.moveEntry(OwnerId(userId), pool, locationId: locationId);
      }
    }
    for (final (index, batch) in batches.indexed) {
      await _entries.addEntry(
        OwnerId(userId),
        product: snapshot,
        quantity: batch.quantity,
        operationId: OperationId('form-${created.id}-batch-$index'),
        expiryDate: batch.expiryDate,
        estimated: batch.estimated,
        estimatedFromHistory: batch.estimatedFromHistory ? true : null,
        registeredAt: batch.registeredAt ?? registeredAt,
        locationId: locationId,
      );
    }
  }

  /// Proposes the form's current draft for the FoodSavr global registry
  /// (#712 AC 6) and reports the quality gate's verdict locally.
  Future<void> _suggestGlobal() => _suggestGuard.run(() async {
    final userId = _userId;
    if (userId == null) return;
    final outcome = await _catalog.submitGlobalCandidate(
      CatalogEntry(
        id: '',
        ownerId: OwnerId(userId),
        name: _nameController.text,
        barcode: _barcode,
        category: _selectedCategory,
        imageUrl: _imageUrl,
        tags: _tags,
        notes: _descriptionController.text,
      ),
    );
    if (!mounted) return;
    final message = switch (outcome) {
      GlobalPublicationPendingReview(:final candidate) =>
        'product.suggestGlobal.pending'.tr(
          namedArgs: {'name': candidate.entry.name},
        ),
      GlobalPublicationApproved(:final published) =>
        'product.suggestGlobal.approved'.tr(
          namedArgs: {'name': published.name},
        ),
      GlobalPublicationDuplicateFound(:final providerId) =>
        'product.suggestGlobal.duplicate'.tr(
          namedArgs: {'provider': providerId},
        ),
      GlobalPublicationVerificationUnavailable() =>
        'product.suggestGlobal.verificationUnavailable'.tr(),
      GlobalPublicationRejected() => 'product.suggestGlobal.rejected'.tr(),
    };
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  });

  Future<void> _suggestOff() async {
    final uri = openFoodFactsContributeUri(barcode: _barcode);
    final opener = widget.openUrl ?? openExternalUrl;
    final opened = await opener(uri);
    if (!mounted || opened) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'product.suggestOff.copied'.tr(namedArgs: {'url': uri.toString()}),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final errorBanner = switch (_saveError) {
      final message? => ProductSaveErrorBanner(message: message),
      null => null,
    };

    if (!_isEditing && _browsingEssentials) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'product.essentials.title'.tr(),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: _isSaving
                    ? null
                    : () => setState(() => _browsingEssentials = false),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text('product.essentials.manualEntry'.tr()),
              ),
            ],
          ),
          const Divider(),
          ?errorBanner,
          const SizedBox(height: 8),
          SizedBox(
            height: 400,
            child: GlobalEssentialsPicker(
              catalog: _catalog,
              onSelect: _applyEssential,
              onQuickAdd: _isSaving ? null : _quickAddEssential,
            ),
          ),
        ],
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_isEditing)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'product.edit'.tr(),
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
            ),
          )
        else
          Row(
            children: [
              Expanded(
                child: Text(
                  'product.add'.tr(),
                  style: textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.sharedCatalog,
              ))
                TextButton.icon(
                  onPressed: _isSaving
                      ? null
                      : () => setState(() => _browsingEssentials = true),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: Text('product.essentials.browse'.tr()),
                ),
            ],
          ),
        const Divider(),
        ?errorBanner,
        Flexible(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              shrinkWrap: true,
              children: [
                if (!_isEditing) ...[
                  ProductLookupPanel(
                    catalog: _catalog,
                    authService: _authService,
                    keepBarcodeLabel: 'product.lookup.keepBarcode'.tr(),
                    onCandidate: (candidate) =>
                        setState(() => _fillFrom(candidate)),
                    onKeepBarcode: (barcode) =>
                        setState(() => _barcode = _storedBarcode(barcode)),
                  ),
                  const SizedBox(height: 16),
                  if (_barcode case final barcode?) ...[
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const ExcludeSemantics(
                        child: Icon(Icons.qr_code_2),
                      ),
                      title: Text(
                        'product.lookup.attachedBarcode'.tr(
                          namedArgs: {'barcode': barcode},
                        ),
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'product.lookup.removeBarcode'.tr(),
                        onPressed: () => setState(() => _barcode = null),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ],
                TextFormField(
                  controller: _nameController,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: 'product.name'.tr(),
                    border: const OutlineInputBorder(),
                  ),
                  validator: (value) => value == null || value.isEmpty
                      ? 'product.name_required'.tr()
                      : null,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _descriptionController,
                  decoration: InputDecoration(
                    labelText: 'product.description'.tr(),
                    border: const OutlineInputBorder(),
                  ),
                  maxLines: 2,
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _selectedCategory,
                  decoration: InputDecoration(
                    labelText: 'product.category'.tr(),
                    border: const OutlineInputBorder(),
                  ),
                  items: _categoryKeys.map((cat) {
                    return DropdownMenuItem(
                      value: cat,
                      child: Text(ProductCategory.label(cat)),
                    );
                  }).toList(),
                  onChanged: _onCategoryChanged,
                ),
                if (!_isEditing) ...[
                  const SizedBox(height: 24),
                  Text(
                    'product.inventory'.tr(),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  // When every unit is undated, the expiry field leads: an
                  // unknown scan arrives without a date, and undated stock
                  // never enters expiry review.
                  if (_expiryOn &&
                      _undatedQuantity > 0 &&
                      _batches.isEmpty) ...[
                    ExpiriesSection(
                      batches: _batches,
                      onAdd: _addExpiry,
                      onScan: _canScanExpiry ? _scanExpiry : null,
                      onRemove: (idx) => setState(() {
                        _batchesEdited = true;
                        if (identical(_batches[idx], _suggested)) {
                          _suggested = null;
                        }
                        _batches.removeAt(idx);
                      }),
                    ),
                    const SizedBox(height: 24),
                  ],
                  QuantitySection(
                    quantity: _undatedQuantity,
                    onChanged: (val) => setState(() => _undatedQuantity = val),
                  ),
                  if (_expiryOn &&
                      !(_undatedQuantity > 0 && _batches.isEmpty)) ...[
                    const SizedBox(height: 24),
                    ExpiriesSection(
                      batches: _batches,
                      onAdd: _addExpiry,
                      onScan: _canScanExpiry ? _scanExpiry : null,
                      onRemove: (idx) => setState(() {
                        _batchesEdited = true;
                        if (identical(_batches[idx], _suggested)) {
                          _suggested = null;
                        }
                        _batches.removeAt(idx);
                      }),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (FeatureModuleScope.isEnabled(
                context,
                FeatureModuleIds.sharedCatalog,
              ))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: ValueListenableBuilder<bool>(
                    valueListenable: _suggestGuard.busy,
                    builder: (context, suggesting, _) => OutlinedButton.icon(
                      onPressed: suggesting ? null : _suggestGlobal,
                      icon: suggesting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.public),
                      label: Text('product.suggestGlobal.action'.tr()),
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: OutlinedButton.icon(
                  onPressed: _suggestOff,
                  icon: const Icon(Icons.open_in_new),
                  label: Text('product.suggestOff.action'.tr()),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'product.suggestOff.hint'.tr(),
                  style: theme.textTheme.bodySmall,
                ),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _isSaving ? null : _save,
                  child: _isSaving
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          _isEditing ? 'common.save'.tr() : 'product.add'.tr(),
                        ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  DateTime? _estimatedExpiry() {
    final estimate = _shelfLife.estimate(
      tags: _tags,
      category: _selectedCategory,
      normalizedName: _nameController.text.trim().toLowerCase(),
    );
    if (estimate == null) return null;
    return DateUtils.dateOnly(clock.now().add(Duration(days: estimate.days)));
  }

  /// Pre-fills the first expiry from the chosen category on a new product;
  /// the user can change or remove it.
  void _onCategoryChanged(String? category) {
    setState(() {
      _selectedCategory = category;
      _refreshSuggestedExpiry();
    });
  }

  void _refreshSuggestedExpiry() {
    if (_isEditing || _batchesEdited || !_expiryOn) return;
    final untouched =
        _batches.isEmpty ||
        (_batches.length == 1 && identical(_batches.first, _suggested));
    if (!untouched) return;
    _batches = [];
    _suggested = null;
    final date = _estimatedExpiry();
    if (date == null) return;
    _suggested = DraftBatch(
      quantity: 1,
      expiryDate: date,
      estimated: true,
      registeredAt: clock.now(),
    );
    _batches = [..._batches, _suggested!];
  }

  Future<void> _scanExpiry() async {
    final date = await ExpiryScanView.show(context);
    if (date != null && mounted) _acceptExpiry(date);
  }

  Future<void> _addExpiry() async {
    final date = await pickExpiryDate(
      context,
      initialDate: _estimatedExpiry(),
      expiringSoonDays:
          getIt<CollectionPreferencesController>().expiringSoonDays,
    );

    if (date != null && mounted) _acceptExpiry(date);
  }

  /// A date the user picks or scans replaces the untouched category
  /// suggestion, keeping its quantity, instead of adding a second unit.
  void _acceptExpiry(DateTime date) {
    setState(() {
      final suggested = _suggested;
      final index = suggested == null
          ? -1
          : _batches.indexWhere((batch) => identical(batch, suggested));
      _suggested = null;
      if (index < 0) {
        _batches = [..._batches, DraftBatch(quantity: 1, expiryDate: date)];
        return;
      }
      _batchesEdited = true;
      _batches = [
        for (final (i, batch) in _batches.indexed)
          if (i == index)
            batch.copyWith(expiryDate: date, estimated: false)
          else
            batch,
      ];
    });
  }
}
