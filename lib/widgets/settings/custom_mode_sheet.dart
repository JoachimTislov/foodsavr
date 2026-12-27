import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/stock_status.dart';
import '../../controllers/list_query.dart';
import '../../models/collection_model.dart';
import '../../models/custom_mode.dart';
import '../../utils/custom_mode_icons.dart';
import '../common/adaptive_sheet.dart';
import '../product/product_status_style.dart';

/// Result of [CustomModeSheet.show]: the edited fields, without an id.
class CustomModeDraft {
  final String name;
  final CustomModeBaseView baseView;
  final String? collectionId;
  final String? status;
  final String sort;
  final String icon;

  const CustomModeDraft({
    required this.name,
    required this.baseView,
    this.collectionId,
    this.status,
    this.sort = 'original',
    this.icon = 'star_outline',
  });
}

/// Add or edit a state-constrained custom mode.
class CustomModeSheet extends StatefulWidget {
  final CustomMode? existing;
  final List<Collection> inventories;
  final List<Collection> shoppingLists;

  const CustomModeSheet({
    super.key,
    this.existing,
    required this.inventories,
    required this.shoppingLists,
  });

  static Future<CustomModeDraft?> show(
    BuildContext context, {
    CustomMode? existing,
    required List<Collection> inventories,
    required List<Collection> shoppingLists,
  }) {
    return AdaptiveSheet.show<CustomModeDraft>(
      context,
      builder: (context) => CustomModeSheet(
        existing: existing,
        inventories: inventories,
        shoppingLists: shoppingLists,
      ),
    );
  }

  @override
  State<CustomModeSheet> createState() => _CustomModeSheetState();
}

class _CustomModeSheetState extends State<CustomModeSheet> {
  late final TextEditingController _name;
  late CustomModeBaseView _baseView;
  String? _collectionId;
  String? _status;
  late String _sort;
  late String _icon;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _name = TextEditingController(text: existing?.name ?? '');
    _baseView = existing?.baseView ?? CustomModeBaseView.inventory;
    _collectionId = existing?.collectionId;
    _status = existing?.status;
    _sort = existing?.sort ?? 'original';
    _icon = existing?.icon ?? 'star_outline';
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  List<Collection> get _collections => switch (_baseView) {
    CustomModeBaseView.shopping => widget.shoppingLists,
    CustomModeBaseView.inventory ||
    CustomModeBaseView.expiry => widget.inventories,
  };

  bool get _canSave => _name.text.trim().isNotEmpty;

  void _submit() {
    if (!_canSave) return;
    Navigator.pop(
      context,
      CustomModeDraft(
        name: _name.text.trim(),
        baseView: _baseView,
        collectionId: _collectionId,
        status: _status,
        sort: _sort,
        icon: _icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    context.locale;
    final editing = widget.existing != null;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            editing
                ? 'settings.modeSwitcher.editTitle'.tr()
                : 'settings.modeSwitcher.addTitle'.tr(),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            'settings.modeSwitcher.addSubtitle'.tr(),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: 'settings.modeSwitcher.name'.tr(),
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: 16),
          Text(
            'settings.modeSwitcher.baseView'.tr(),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 8),
          SegmentedButton<CustomModeBaseView>(
            segments: [
              ButtonSegment(
                value: CustomModeBaseView.inventory,
                label: Text('settings.modeSwitcher.inventory'.tr()),
              ),
              ButtonSegment(
                value: CustomModeBaseView.shopping,
                label: Text('settings.modeSwitcher.shopping'.tr()),
              ),
              ButtonSegment(
                value: CustomModeBaseView.expiry,
                label: Text('settings.modeSwitcher.expiry'.tr()),
              ),
            ],
            selected: {_baseView},
            onSelectionChanged: (value) {
              setState(() {
                _baseView = value.first;
                _collectionId = null;
                if (_baseView != CustomModeBaseView.expiry &&
                    _baseView != CustomModeBaseView.inventory) {
                  _status = null;
                }
              });
            },
          ),
          const SizedBox(height: 16),
          Text(
            _baseView == CustomModeBaseView.shopping
                ? 'settings.modeSwitcher.listFilter'.tr()
                : 'settings.modeSwitcher.locationFilter'.tr(),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: Text(
                  _baseView == CustomModeBaseView.shopping
                      ? 'settings.modeSwitcher.allLists'.tr()
                      : 'settings.modeSwitcher.allLocations'.tr(),
                ),
                selected: _collectionId == null,
                onSelected: (_) => setState(() => _collectionId = null),
              ),
              for (final collection in _collections)
                ChoiceChip(
                  label: Text(collection.name),
                  selected: _collectionId == collection.id,
                  onSelected: (_) =>
                      setState(() => _collectionId = collection.id),
                ),
            ],
          ),
          if (_baseView != CustomModeBaseView.shopping) ...[
            const SizedBox(height: 16),
            Text(
              'settings.modeSwitcher.windowFilter'.tr(),
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text('settings.modeSwitcher.anyWindow'.tr()),
                  selected: _status == null,
                  onSelected: (_) => setState(() => _status = null),
                ),
                for (final status in ProductStatus.values)
                  ChoiceChip(
                    label: Text(status.getMessage()),
                    selected: _status == status.name,
                    onSelected: (_) => setState(() => _status = status.name),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'settings.modeSwitcher.sort'.tr(),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final sort in ListSort.values)
                ChoiceChip(
                  label: Text(customModeSortLabel(sort.name)),
                  selected: _sort == sort.name,
                  onSelected: (_) => setState(() => _sort = sort.name),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'settings.modeSwitcher.icon'.tr(),
            style: Theme.of(context).textTheme.labelSmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final icon in CustomMode.icons)
                ChoiceChip(
                  avatar: Icon(customModeIcon(icon), size: 18),
                  label: Text(customModeIconLabel(icon)),
                  selected: _icon == icon,
                  onSelected: (_) => setState(() => _icon = icon),
                ),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('settings.modeSwitcher.cancel'.tr()),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _canSave ? _submit : null,
                child: Text(
                  editing
                      ? 'settings.modeSwitcher.save'.tr()
                      : 'settings.modeSwitcher.add'.tr(),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
