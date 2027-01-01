import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:watch_it/watch_it.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/stock_status.dart';
import '../../interfaces/i_auth_service.dart';
import '../../models/collection_model.dart';
import '../../models/custom_mode.dart';
import '../../models/mode_switcher_preferences.dart';
import '../../platform/feature_modules/feature_module_scope.dart';
import '../../services/collection_service.dart';
import '../../services/feature_module_resolver.dart';
import '../../services/mode_switcher_preferences.dart';
import '../../utils/collection_types.dart';
import '../../utils/custom_mode_icons.dart';
import '../product/product_status_style.dart';
import 'custom_mode_sheet.dart';
import 'mode_config_row.dart';
import 'segmented_pill.dart';
import 'settings_action_row.dart';
import 'settings_section.dart';

/// Inline Settings card for predefined mode order, enable flags, custom
/// modes (#1127), FAB edge, start mode (#1126), and the mode button
/// visibility toggle (#1242, #1247).
class ModeSwitcherSection extends WatchingWidget {
  final FeatureModuleResolver? modules;
  final CollectionService? collections;
  final IAuthService? auth;
  final Logger? logger;

  const ModeSwitcherSection({
    super.key,
    this.modules,
    this.collections,
    this.auth,
    this.logger,
  });

  @override
  Widget build(BuildContext context) {
    final switcher = watchIt<ModeSwitcherService>();
    context.locale;
    final prefs = switcher.preferences;
    final width = MediaQuery.sizeOf(context).width;
    final showReorder = !WindowSize.fromWidth(width).isCompact;
    final rows = [
      for (final id in prefs.order)
        if (ShellModeIds.predefined.contains(id)) id,
    ];
    final active = prefs.activeModes;
    final sole = active.length == 1 ? active.single : null;

    bool moduleOff(String id) {
      final module = ModeSwitcherService.moduleFor(id);
      if (module == null) return false;
      return !FeatureModuleScope.offersUi(context, module);
    }

    void sync(Future<void> update) {
      final messenger = ScaffoldMessenger.of(context);
      update.catchError((Object _) {
        messenger.showSnackBar(
          SnackBar(content: Text('settings.behavior.syncError'.tr())),
        );
      });
    }

    Widget row(String id) => ModeConfigRow(
      modeId: id,
      enabled: prefs.isEnabled(id),
      pinned: id == ShellModeIds.dashboard && prefs.pinsDashboard,
      soleMode: id == sole,
      moduleOff: moduleOff(id),
      showReorder: showReorder,
      canMoveUp: rows.indexOf(id) > (prefs.pinsDashboard ? 1 : 0),
      canMoveDown:
          rows.contains(id) &&
          rows.indexOf(id) < rows.length - 1 &&
          !(id == ShellModeIds.dashboard && prefs.pinsDashboard),
      onToggle: (shown) => sync(switcher.setEnabled(id, shown)),
      onMoveUp: () => sync(switcher.move(id, -1)),
      onMoveDown: () => sync(switcher.move(id, 1)),
      onEnableModule: () {
        final module = ModeSwitcherService.moduleFor(id);
        final resolver = modules;
        if (module == null || resolver == null) return;
        sync(resolver.setHidden(module, false));
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: 'settings.modeSwitcher.title'.tr(),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Text(
                'settings.modeSwitcher.help'.tr(),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (sole != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'settings.modeSwitcher.singleModeNotice'.tr(
                    namedArgs: {'mode': ModeConfigRow.labelOf(sole).$1},
                  ),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (prefs.pinsDashboard) row(ShellModeIds.dashboard),
            if (showReorder) ...[
              for (final id in rows)
                if (!(id == ShellModeIds.dashboard && prefs.pinsDashboard))
                  row(id),
            ] else
              ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                onReorderItem: (oldIndex, newIndex) {
                  sync(switcher.reorder(oldIndex, newIndex));
                },
                children: [
                  for (final id in rows)
                    if (!(id == ShellModeIds.dashboard && prefs.pinsDashboard))
                      KeyedSubtree(
                        key: ValueKey('mode-row-$id'),
                        child: row(id),
                      ),
                ],
              ),
            const Divider(height: 1),
            _CustomModesList(
              modes: switcher,
              collections: collections,
              auth: auth,
              logger: logger,
            ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsSection(
          title: 'settings.modeSwitcher.behaviorTitle'.tr(),
          children: [
            // The mode button lives here with its sibling behavior settings
            // (#1242, #1247): one preference source, one place to look.
            SettingsActionRow(
              icon: Icons.visibility_outlined,
              title: 'settings.behavior.showModeButton'.tr(),
              subtitle: 'settings.behavior.showModeButtonHelp'.tr(),
              action: Switch(
                key: const ValueKey('show-mode-button-switcher'),
                value: switcher.showModeButton,
                onChanged: (shown) => sync(switcher.setShowModeButton(shown)),
              ),
            ),
            SettingsActionRow(
              icon: Icons.swap_horiz,
              title: 'settings.modeSwitcher.fabSide'.tr(),
              subtitle: 'settings.modeSwitcher.fabSideHelp'.tr(),
              action: _FitWidth(
                child: SegmentedPill<ModeFabEdge>(
                  selected: prefs.fabEdge,
                  onSelected: (edge) => sync(switcher.setFabEdge(edge)),
                  segments: [
                    (
                      value: ModeFabEdge.left,
                      label: 'settings.modeSwitcher.fabLeft'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.fabLeft'.tr(),
                    ),
                    (
                      value: ModeFabEdge.right,
                      label: 'settings.modeSwitcher.fabRight'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.fabRight'.tr(),
                    ),
                  ],
                ),
              ),
            ),
            SettingsActionRow(
              icon: Icons.flag_outlined,
              title: 'settings.modeSwitcher.startOn'.tr(),
              subtitle: 'settings.modeSwitcher.startHelp'.tr(),
              action: _FitWidth(
                child: SegmentedPill<ModeStart>(
                  selected: prefs.start,
                  onSelected: (start) => sync(switcher.setStart(start)),
                  segments: [
                    (
                      value: ModeStart.dashboard,
                      label: 'settings.modeSwitcher.startDashboard'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.startDashboard'
                          .tr(),
                    ),
                    (
                      value: ModeStart.lastUsed,
                      label: 'settings.modeSwitcher.startLastUsed'.tr(),
                      icon: null,
                      semanticLabel: 'settings.modeSwitcher.startLastUsed'.tr(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CustomModesList extends StatefulWidget {
  final ModeSwitcherService modes;
  final CollectionService? collections;
  final IAuthService? auth;
  final Logger? logger;

  const _CustomModesList({
    required this.modes,
    this.collections,
    this.auth,
    this.logger,
  });

  @override
  State<_CustomModesList> createState() => _CustomModesListState();
}

class _CustomModesListState extends State<_CustomModesList> {
  List<Collection> _inventories = const [];
  List<Collection> _shoppingLists = const [];

  @override
  void initState() {
    super.initState();
    _loadCollections();
  }

  Future<void> _loadCollections() async {
    final collections = widget.collections;
    final userId = widget.auth?.getUserId();
    if (collections == null || userId == null) return;
    try {
      final inventories = await collections.getCollectionsForUser(
        userId,
        type: CollectionType.inventory,
      );
      final lists = await collections.getCollectionsForUser(
        userId,
        type: CollectionType.shoppingList,
      );
      if (!mounted) return;
      setState(() {
        _inventories = inventories;
        _shoppingLists = lists;
      });
    } catch (e) {
      widget.logger?.w('Failed to load collections for custom modes: $e');
    }
  }

  String _subtitle(CustomMode mode) {
    final parts = <String>[
      switch (mode.baseView) {
        CustomModeBaseView.inventory => 'settings.modeSwitcher.inventory'.tr(),
        CustomModeBaseView.shopping => 'settings.modeSwitcher.shopping'.tr(),
        CustomModeBaseView.expiry => 'settings.modeSwitcher.expiry'.tr(),
      },
    ];
    final collections = mode.baseView == CustomModeBaseView.shopping
        ? _shoppingLists
        : _inventories;
    final location = collections
        .where((collection) => collection.id == mode.collectionId)
        .firstOrNull
        ?.name;
    if (location != null) parts.add(location);
    if (mode.status != null) {
      final label =
          ProductStatus.values.asNameMap()[mode.status]?.getMessage() ??
          mode.status!;
      parts.add(label);
    }
    if (mode.sort != 'original') {
      parts.add(customModeSortLabel(mode.sort));
    }
    return parts.join(' · ');
  }

  Future<void> _openSheet({CustomMode? existing}) async {
    final draft = await CustomModeSheet.show(
      context,
      existing: existing,
      inventories: _inventories,
      shoppingLists: _shoppingLists,
    );
    if (draft == null || !mounted) return;
    try {
      if (existing == null) {
        final created = await widget.modes.addCustomMode(
          name: draft.name,
          baseView: draft.baseView,
          collectionId: draft.collectionId,
          status: draft.status,
          sort: draft.sort,
          icon: draft.icon,
        );
        if (!mounted) return;
        _goToMode(created);
      } else {
        await widget.modes.updateCustomMode(
          existing.copyWith(
            name: draft.name,
            baseView: draft.baseView,
            collectionId: draft.collectionId,
            clearCollectionId: draft.collectionId == null,
            status: draft.status,
            clearStatus: draft.status == null,
            sort: draft.sort,
            icon: draft.icon,
          ),
        );
      }
    } catch (e) {
      widget.logger?.e('Failed to save custom mode: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('settings.behavior.syncError'.tr())),
      );
    }
  }

  void _goToMode(CustomMode mode) {
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    switch (mode.baseView) {
      case CustomModeBaseView.shopping:
        router.go('/shopping-lists');
      case CustomModeBaseView.expiry:
        router.go('/dashboard/my-products');
      case CustomModeBaseView.inventory:
        router.go('/my-inventory');
    }
  }

  Future<void> _delete(CustomMode mode) async {
    final removed = await widget.modes.deleteCustomMode(mode.id);
    if (removed == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'settings.modeSwitcher.deleted'.tr(namedArgs: {'name': mode.name}),
        ),
        action: SnackBarAction(
          label: 'settings.modeSwitcher.undo'.tr(),
          onPressed: () {
            widget.modes.restoreCustomMode(removed.$1, removed.$2);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final custom = widget.modes.customModes;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final mode in custom)
          CustomModeConfigRow(
            name: mode.name,
            subtitle: _subtitle(mode),
            icon: mode.icon,
            onEdit: () => _openSheet(existing: mode),
            onDelete: () => _delete(mode),
            onOpen: () {
              widget.modes.activate(mode.id);
              _goToMode(mode);
            },
          ),
        ListTile(
          enabled: widget.modes.canAddCustomMode,
          leading: const Icon(Icons.add),
          title: Text(
            custom.isEmpty
                ? 'settings.modeSwitcher.addCustom'.tr()
                : 'settings.modeSwitcher.addCustomCount'.tr(
                    namedArgs: {
                      'count': '${custom.length}',
                      'max': '${CustomMode.maxCustomModes}',
                    },
                  ),
          ),
          subtitle: widget.modes.canAddCustomMode
              ? null
              : Text('settings.modeSwitcher.capReached'.tr()),
          onTap: widget.modes.canAddCustomMode ? () => _openSheet() : null,
        ),
      ],
    );
  }
}

/// Scales [child] down when the parent width is bounded and too narrow.
class _FitWidth extends StatelessWidget {
  final Widget child;

  const _FitWidth({required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth) return child;
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: child,
        );
      },
    );
  }
}
