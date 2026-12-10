import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:core/core.dart' show IngestionSource, ShelfLifeInferer;

import '../controllers/collection_preferences_controller.dart';
import '../contracts/ids.dart';
import '../domains/catalogue/api.dart';
import '../models/product_model.dart';
import '../service_locator.dart';
import '../services/feature_module_registry.dart';
import '../services/product_service.dart';
import '../services/collection_service.dart';
import '../services/open_food_facts_client.dart';
import '../interfaces/i_auth_service.dart';
import '../widgets/product/quantity_section.dart';
import '../views/expiry_scan_view.dart';
import '../widgets/product/expiries_section.dart';
import '../widgets/product/global_essentials_picker.dart';
import '../widgets/product/product_lookup_panel.dart';
import '../constants/product_categories.dart';
import '../widgets/common/adaptive_sheet.dart';
import '../platform/feature_modules/feature_module_scope.dart';
import '../utils/expiry_date_picker.dart';
import '../utils/in_flight_guard.dart';
import '../utils/open_external_url.dart';
import '../utils/user_error.dart';

class ProductFormView extends StatelessWidget {
  /// The existing product being edited. Mutually exclusive with [prefill].
  final Product? product;

  /// An unsaved product (for example from a barcode scan) that prefills the
  /// form; saving it creates a new product.
  final Product? prefill;

  /// An Open Food Facts product that prefills a new product.
  final OffProductData? candidate;
  final String? initialCollectionId;

  const ProductFormView({
    super.key,
    this.product,
    this.prefill,
    this.candidate,
    this.initialCollectionId,
  }) : assert(product == null || prefill == null);

  /// Shows the product form as a bottom sheet on Compact windows and a dialog
  /// on wider ones.
  /// Pass [product] to edit an existing product, or [prefill] to create a new
  /// one from partial data, or [candidate] to create one from a catalog match.
  /// Returns `true` if a product was saved.
  static Future<bool?> show(
    BuildContext context, {
    Product? product,
    Product? prefill,
    OffProductData? candidate,
    String? collectionId,
    Future<bool> Function(Uri uri)? openUrl,
  }) async {
    assert(product == null || (prefill == null && candidate == null));
    // A new product without a target goes to the default inventory.
    if (product == null && collectionId == null) {
      collectionId = await getIt<CollectionPreferencesController>()
          .resolveDefaultInventoryId();
      if (!context.mounted) return null;
    }
    // The sheet can open above the shell, so it keeps the caller's modules.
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
  final Product? product;
  final Product? prefill;
  final OffProductData? candidate;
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
  late final ProductService _productService;
  late final CollectionService _collectionService;
  late final IAuthService _authService;
  late final String? _userId;

  /// The catalogue domain's registries during the cutover (#712 AC 5-6):
  /// resolved only while its plugin is registered, so the form keeps
  /// working — and its tests keep passing — without it.
  late final CatalogueApi? _catalogue = getIt.isRegistered<CatalogueApi>()
      ? getIt<CatalogueApi>()
      : null;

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
  int _nonExpiringQuantity = 0;
  List<ExpiryEntry> _expiries = [];

  bool _isSaving = false;
  final _saveGuard = InFlightGuard();
  final _suggestGuard = InFlightGuard();
  bool _browsingEssentials = false;
  Product? _selectedEssential;
  String? _barcode;
  String? _imageUrl;
  List<String> _tags = const [];

  final _shelfLife = ShelfLifeInferer();

  /// Expiry pre-filled from the category; replaced while the user has not
  /// touched the expiry list.
  ExpiryEntry? _suggested;

  /// Set once the user removes an expiry; later category changes must not
  /// re-add a suggestion the user deleted.
  bool _expiriesEdited = false;

  /// Product created by an earlier attempt whose collection assignment
  /// failed; a retry only repeats the assignment.
  Product? _created;

  bool get _isEditing => widget.product != null;

  @override
  void initState() {
    super.initState();
    _productService = getIt<ProductService>();
    _collectionService = getIt<CollectionService>();
    _authService = getIt<IAuthService>();
    _userId = _authService.getUserId();

    final source = widget.product ?? widget.prefill;
    _nameController = TextEditingController(text: source?.name ?? '');
    _descriptionController = TextEditingController(
      text: source?.description ?? '',
    );
    _selectedCategory = ProductCategory.normalize(source?.category);
    _nonExpiringQuantity = source?.nonExpiringQuantity ?? 0;
    _expiries = List.from(source?.expiries ?? []);
    _barcode = source?.barcode;
    _imageUrl = source?.imageUrl;
    _tags = source?.tags ?? const [];
    if (widget.candidate case final candidate?) _fillFrom(candidate);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    _saveGuard.dispose();
    _suggestGuard.dispose();
    super.dispose();
  }

  void _applyEssential(Product essential) {
    final normalizedCategory = ProductCategory.normalize(essential.category);
    setState(() {
      _selectedEssential = essential;
      _nameController.text = essential.name;
      _descriptionController.text = essential.description;
      _selectedCategory = normalizedCategory;
      final source = widget.prefill;
      _barcode = source?.barcode ?? essential.barcode;
      _imageUrl = essential.imageUrl ?? source?.imageUrl;
      _tags = essential.tags.isNotEmpty
          ? essential.tags
          : source?.tags ?? const [];
      _browsingEssentials = false;
      _ensureStock();
    });
  }

  /// Prefills the form with a catalog match, replacing an earlier choice.
  void _fillFrom(OffProductData candidate) {
    _selectedEssential = null;
    if (candidate.name case final name? when name.trim().isNotEmpty) {
      _nameController.text = name;
    }
    final barcode = candidate.barcode;
    _barcode =
        widget.prefill?.barcode ??
        (barcode == null ? null : ProductService.normalizeBarcode(barcode));
    _imageUrl = candidate.imageUrl;
    _tags = candidate.tags;
    _selectedCategory =
        ProductService.categoryForTags(candidate.tags) ?? _selectedCategory;
    _ensureStock();
  }

  /// Suggests an expiry for the new choice and keeps at least one unit.
  void _ensureStock() {
    if (widget.prefill == null || _nonExpiringQuantity == 0) {
      _refreshSuggestedExpiry();
    }
    if (_expiries.isEmpty && _nonExpiringQuantity == 0) {
      _nonExpiringQuantity = 1;
    }
  }

  Future<void> _quickAddEssential(Product essential) async {
    final userId = _userId;
    if (userId == null || _isSaving) return;

    setState(() => _isSaving = true);
    try {
      final normalizedCategory = ProductCategory.normalize(essential.category);
      final estimate = _shelfLife.estimate(
        category: normalizedCategory,
        normalizedName: essential.name.trim().toLowerCase(),
      );
      final suggestedDate = estimate == null
          ? null
          : DateUtils.dateOnly(
              DateTime.now().add(Duration(days: estimate.days)),
            );
      // Dates the user already captured win over the category suggestion.
      final captured = [
        for (final entry in _expiries)
          if (!identical(entry, _suggested)) entry,
      ];
      final hasStock = captured.isNotEmpty || _nonExpiringQuantity > 0;
      final product = Product(
        id: '',
        name: essential.name,
        description: essential.description,
        userId: userId,
        category: normalizedCategory,
        barcode: widget.prefill?.barcode ?? essential.barcode,
        imageUrl: essential.imageUrl,
        tags: essential.tags,
        mappedFromProductId: essential.id,
        expiries: hasStock
            ? captured
            : [
                if (suggestedDate != null)
                  ExpiryEntry(
                    quantity: 1,
                    expirationDate: suggestedDate,
                    estimated: true,
                    registeredAt: DateTime.now(),
                  ),
              ],
        nonExpiringQuantity: hasStock
            ? _nonExpiringQuantity
            : (suggestedDate == null ? 1 : 0),
      );
      final collectionId = widget.initialCollectionId;
      final created = await _productService.createProduct(
        product,
        withPersonalTemplate: collectionId != null,
      );
      if (collectionId != null) {
        final collection = await _collectionService.getCollection(collectionId);
        if (collection != null && collection.userId == userId) {
          await _collectionService.addProductToCollection(
            collectionId,
            created.id,
          );
        }
      }
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e, stack) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              getIt<UserErrors>().message(e, 'product.saveError'.tr(), stack),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _save() => _saveGuard.run(() async {
    final userId = _userId;
    if (!_formKey.currentState!.validate() || userId == null) return;

    setState(() => _isSaving = true);

    try {
      // Start from the source product so fields the form does not show
      // (barcode, image, tags, registry mapping) survive the save.
      final base =
          widget.product ??
          widget.prefill ??
          Product(id: '', name: '', description: '', userId: userId);
      final essential = _selectedEssential;
      final product = base.copyWith(
        name: _nameController.text,
        description: _descriptionController.text,
        userId: _isEditing ? base.userId : userId,
        expiries: _expiries,
        nonExpiringQuantity: _nonExpiringQuantity,
        category: _selectedCategory,
        barcode: _barcode,
        imageUrl: _imageUrl,
        tags: _tags,
        mappedFromProductId: essential?.id ?? base.mappedFromProductId,
        // A new product typed in here is a manual entry; a prefill (for
        // example a barcode draft) keeps the source it came with.
        source: _isEditing
            ? base.source
            : base.source ?? IngestionSource.freeText,
      );

      if (_isEditing) {
        await _productService.updateProduct(product);
        await _mirrorToCatalogue(product);
      } else {
        final collectionId = widget.initialCollectionId;
        final created = _created ??= await _productService.createProduct(
          product,
          withPersonalTemplate: collectionId != null,
        );
        if (collectionId != null) {
          final collection = await _collectionService.getCollection(
            collectionId,
          );
          if (collection != null && collection.userId == userId) {
            await _collectionService.addProductToCollection(
              collectionId,
              created.id,
            );
          }
        }
        await _mirrorToCatalogue(created);
      }

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e, stack) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              getIt<UserErrors>().message(e, 'product.saveError'.tr(), stack),
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  });

  /// Mirrors the saved product into the owner's personal catalogue registry
  /// when the catalogue domain is registered (#712 AC 5): the private
  /// registration survives independent entry actions, and later edits
  /// refresh it. Best effort — the product already saved, so a catalogue
  /// hiccup never fails the save; the next save mirrors it again.
  Future<void> _mirrorToCatalogue(Product product) async {
    final catalogue = _catalogue;
    final userId = _userId;
    if (catalogue == null || userId == null) return;
    try {
      await catalogue.savePersonal(
        CatalogueEntry(
          id: product.id,
          ownerId: OwnerId(userId),
          name: product.name,
          barcode: product.barcode,
          category: product.category,
          imageUrl: product.imageUrl,
          source: product.source?.name,
          notes: product.description,
          tags: product.tags,
        ),
      );
    } on Object catch (error) {
      debugPrint('Personal catalogue save failed: ${error.runtimeType}');
    }
  }

  /// Proposes the form's current draft for the FoodSavr global registry
  /// (#712 AC 6) and reports the quality gate's verdict locally.
  Future<void> _suggestGlobal() => _suggestGuard.run(() async {
    final catalogue = _catalogue;
    final userId = _userId;
    if (catalogue == null || userId == null) return;
    final outcome = await catalogue.submitGlobalCandidate(
      CatalogueEntry(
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
          const SizedBox(height: 8),
          SizedBox(
            height: 400,
            child: GlobalEssentialsPicker(
              productService: _productService,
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
        Flexible(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              shrinkWrap: true,
              children: [
                if (!_isEditing) ...[
                  ProductLookupPanel(
                    productService: _productService,
                    authService: getIt<IAuthService>(),
                    catalogue: _catalogue,
                    keepBarcodeLabel: 'product.lookup.keepBarcode'.tr(),
                    onCandidate: (candidate) =>
                        setState(() => _fillFrom(candidate)),
                    onKeepBarcode: (barcode) => setState(
                      () => _barcode = ProductService.normalizeBarcode(barcode),
                    ),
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
                const SizedBox(height: 24),
                Text(
                  'product.inventory'.tr(),
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                QuantitySection(
                  quantity: _nonExpiringQuantity,
                  onChanged: (val) =>
                      setState(() => _nonExpiringQuantity = val),
                ),
                const SizedBox(height: 24),
                ExpiriesSection(
                  expiries: _expiries,
                  onAdd: _addExpiry,
                  onScan:
                      FeatureModuleScope.isEnabled(
                        context,
                        FeatureModuleIds.expiryTracking,
                      )
                      ? _scanExpiry
                      : null,
                  onRemove: (idx) => setState(() {
                    _expiriesEdited = true;
                    if (identical(_expiries[idx], _suggested)) {
                      _suggested = null;
                    }
                    _expiries.removeAt(idx);
                  }),
                ),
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
              if (_catalogue != null)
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
    return DateUtils.dateOnly(
      DateTime.now().add(Duration(days: estimate.days)),
    );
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
    if (_isEditing || _expiriesEdited) return;
    final untouched =
        _expiries.isEmpty ||
        (_expiries.length == 1 && identical(_expiries.first, _suggested));
    if (!untouched) return;
    _expiries.clear();
    _suggested = null;
    final date = _estimatedExpiry();
    if (date == null) return;
    _suggested = ExpiryEntry(
      quantity: 1,
      expirationDate: date,
      estimated: true,
      registeredAt: DateTime.now(),
    );
    _expiries.add(_suggested!);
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
          : _expiries.indexWhere((entry) => identical(entry, suggested));
      _suggested = null;
      if (index < 0) {
        _expiries.add(ExpiryEntry(quantity: 1, expirationDate: date));
        return;
      }
      _expiriesEdited = true;
      _expiries[index] = _expiries[index].copyWith(
        expirationDate: date,
        estimated: false,
        estimatedFromHistory: null,
      );
    });
  }
}
