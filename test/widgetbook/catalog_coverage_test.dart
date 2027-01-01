import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:widgetbook/widgetbook.dart';

import '../../tool/widgetbook/catalog.dart';

/// Current Shell, Dashboard, Lists, Products, and Settings surfaces the app
/// ships. Widgetbook stories must construct each type so the live catalog
/// stays aligned with `lib/` (#1081).
const _requiredCatalogTypes = <String, String>{
  'lib/views/main_navigation_view.dart': 'MainNavigationView',
  'lib/widgets/common/app_navigation_rail.dart': 'AppNavigationRail',
  'lib/widgets/common/app_breadcrumbs.dart': 'AppBreadcrumbs',
  'lib/widgets/common/mode_fab.dart': 'ModeFab',
  'lib/widgets/common/lettmat_logo.dart': 'LettMatLogo',
  'lib/widgets/settings/settings_task_bar.dart': 'SettingsTaskBar',
  'lib/views/dashboard_view.dart': 'DashboardView',
  'lib/widgets/dashboard/dashboard_insights_section.dart':
      'DashboardInsightsSection',
  'lib/widgets/dashboard/insight_tile.dart': 'InsightTile',
  'lib/widgets/dashboard/expiring_soon_section.dart': 'ExpiringSoonSection',
  'lib/widgets/dashboard/expired_items_section.dart': 'ExpiredItemsSection',
  'lib/widgets/dashboard/dashboard_collections_section.dart':
      'DashboardCollectionsSection',
  'lib/widgets/dashboard/dashboard_entry_points.dart': 'DashboardEntryPoints',
  'lib/widgets/dashboard/dashboard_action_button.dart': 'DashboardActionButton',
  'lib/widgets/dashboard/estimated_count_banner.dart': 'EstimatedCountBanner',
  'lib/widgets/dashboard/expiring_item_card.dart': 'ExpiringItemCard',
  'lib/widgets/dashboard/dashboard_section_grid.dart': 'DashboardSectionGrid',
  'lib/widgets/collection/account_kickstart_card.dart': 'AccountKickstartCard',
  'lib/widgets/collection/collection_kickstart_card.dart':
      'CollectionKickstartCard',
  'lib/widgets/common/kickstart_card.dart': 'KickstartCard',
  'lib/widgets/insights/waste_insight_card.dart': 'WasteInsightCard',
  'lib/views/inventory_detail_view.dart': 'InventoryDetailView',
  'lib/views/collection_list_view.dart': 'CollectionListView',
  'lib/widgets/product/product_list_item.dart': 'ProductListItem',
  'lib/widgets/product/product_card_compact.dart': 'ProductCardCompact',
  'lib/widgets/product/product_card_normal.dart': 'ProductCardNormal',
  'lib/widgets/product/product_card_details.dart': 'ProductCardDetails',
  'lib/widgets/product/view_mode_toggle.dart': 'ViewModeToggle',
  'lib/widgets/collection/shopping_list_item_card.dart': 'ShoppingListItemCard',
  'lib/widgets/collection/collection_card.dart': 'CollectionCard',
  'lib/widgets/collection/add_text_item_field.dart': 'AddTextItemField',
  'lib/widgets/inventory/list_query_controls.dart': 'ListQueryControls',
  'lib/widgets/inventory/list_sort_menu.dart': 'ListSortMenu',
  'lib/widgets/common/search_field.dart': 'SearchField',
  'lib/widgets/common/empty_state_widget.dart': 'EmptyStateWidget',
  'lib/widgets/common/inline_submit_field.dart': 'InlineSubmitField',
  'lib/widgets/activity/activity_tile.dart': 'ActivityTile',
  'lib/widgets/activity/activity_tile.dart#domain': 'DomainActivityTile',
  'lib/widgets/common/adaptive_sheet.dart': 'AdaptiveSheet',
  'lib/views/personal_products_view.dart': 'PersonalProductsView',
  'lib/views/product_detail_view.dart': 'ProductDetailView',
  'lib/views/catalog_hub_view.dart': 'CatalogHubView',
  'lib/views/catalog_product_detail_view.dart': 'CatalogProductDetailView',
  'lib/views/entry_detail_view.dart': 'EntryDetailView',
  'lib/widgets/product/product_details_card.dart': 'ProductDetailsCard',
  'lib/widgets/product/expiries_section.dart': 'ExpiriesSection',
  'lib/widgets/product/stock_actions.dart': 'StockActionButtons',
  'lib/widgets/product/quantity_section.dart': 'QuantitySection',
  'lib/widgets/product/estimated_expiry_indicator.dart':
      'EstimatedExpiryIndicator',
  'lib/widgets/product/product_detail_item.dart': 'ProductDetailItem',
  'lib/widgets/product/product_lookup_panel.dart': 'ProductLookupPanel',
  'lib/views/catalog_review_queue_view.dart': 'CatalogReviewQueueView',
  'lib/views/settings_view.dart': 'SettingsView',
  'lib/views/open_source_licenses_view.dart': 'OpenSourceLicensesView',
  'lib/views/profile_view.dart': 'ProfileView',
  'lib/widgets/settings/appearance_section.dart': 'AppearanceSection',
  'lib/widgets/settings/shorthand_toggles.dart': 'LanguageTogglePill',
  'lib/widgets/settings/shorthand_toggles.dart#theme': 'ThemeTogglePill',
  'lib/widgets/settings/about_section.dart': 'AboutSection',
  'lib/widgets/settings/license_row.dart': 'LicenseRow',
  'lib/widgets/settings/license_text_viewer.dart': 'LicenseTextViewer',
  'lib/widgets/settings/functionality_section.dart': 'FunctionalitySection',
  'lib/widgets/settings/feature_modules_section.dart': 'FeatureModulesSection',
  'lib/widgets/settings/app_mode_section.dart': 'AppModeSection',
  'lib/widgets/settings/data_export_section.dart': 'DataExportSection',
  'lib/widgets/settings/social_connections_section.dart':
      'SocialConnectionsSection',
  'lib/widgets/settings/domain_lifecycle_section.dart':
      'DomainLifecycleSection',
  'lib/widgets/settings/action_edge_section.dart': 'ActionEdgeSettings',
  'lib/widgets/settings/dashboard_action_section.dart':
      'DashboardActionSettings',
  'lib/widgets/settings/mode_switcher_section.dart': 'ModeSwitcherSection',
  'lib/widgets/settings/mode_config_row.dart': 'ModeConfigRow',
  'lib/widgets/settings/custom_mode_sheet.dart': 'CustomModeSheet',
};

const _unshippedCatalogNames = <String>[];

final _tableRow = RegExp(r'^\| `([^`]+)` \| `([^`]+)` \|', multiLine: true);

String _currentInventory(String markdown) =>
    markdown.split('## Gaps against').first;

Set<String> _inventoryPaths(String markdown) => {
  for (final match in _tableRow.allMatches(_currentInventory(markdown)))
    if (match.group(2)!.startsWith('lib/')) match.group(2)!,
};

List<(String name, String path)> _inventoryRows(String markdown) => [
  for (final match in _tableRow.allMatches(_currentInventory(markdown)))
    if (match.group(2)!.startsWith('lib/')) (match.group(1)!, match.group(2)!),
];

String _storySources() {
  final storiesDir = Directory('tool/widgetbook/stories');
  expect(storiesDir.existsSync(), isTrue);
  return storiesDir
      .listSync()
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .map((file) => file.readAsStringSync())
      .join('\n');
}

String _sourceFor(String path) {
  final file = File(path);
  expect(file.existsSync(), isTrue, reason: path);
  final source = file.readAsStringSync();
  final export = RegExp(
    r"^export '([^']+)';",
    multiLine: true,
  ).firstMatch(source);
  if (export == null) return source;
  final resolved = file.parent.uri.resolve(export.group(1)!).toFilePath();
  return File(resolved).readAsStringSync();
}

bool _declaresPublicName(String source, String name) {
  return RegExp(
    '(?:class|enum|extension|mixin)\\s+$name\\b|'
    '(?:^|\\n)(?:[\\w<>,?\\s]+)\\s+$name\\s*\\(',
  ).hasMatch(source);
}

List<String> _catalogNames(List<WidgetbookNode> nodes) {
  final names = <String>[];
  for (final node in nodes) {
    names.add(node.name);
    if (node.children != null) {
      names.addAll(_catalogNames(node.children!));
    }
  }
  return names;
}

void main() {
  test('WIDGETS.md lists every current lib/widgets and lib/views file', () {
    final inventory = File('design/WIDGETS.md').readAsStringSync();
    final listed = _inventoryPaths(inventory);
    final missing = <String>[];

    for (final file
        in Directory('lib/views').listSync().whereType<File>().where(
          (file) => file.path.endsWith('.dart'),
        )) {
      final path = 'lib/views/${file.uri.pathSegments.last}';
      if (!listed.contains(path)) missing.add(path);
    }

    for (final entity in Directory('lib/widgets').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      final relative = path.substring(path.indexOf('lib/widgets/'));
      if (!listed.contains(relative)) missing.add(relative);
    }

    expect(missing, isEmpty, reason: missing.join('\n'));
  });

  test('WIDGETS.md names a public surface declared by each listed file', () {
    final inventory = File('design/WIDGETS.md').readAsStringSync();
    final mismatches = <String>[];

    for (final row in _inventoryRows(inventory)) {
      final source = _sourceFor(row.$2);
      if (row.$1.startsWith('_') || !_declaresPublicName(source, row.$1)) {
        mismatches.add('${row.$2} listed as ${row.$1}');
      }
    }

    expect(mismatches, isEmpty, reason: mismatches.join('\n'));
  });

  test(
    'Widgetbook stories cover current Shell, Dashboard, Lists, Products, and Settings widgets',
    () {
      final sources = _storySources();
      final missing = [
        for (final type in _requiredCatalogTypes.values)
          if (!sources.contains('$type(') && !sources.contains('$type.')) type,
      ];
      expect(missing, isEmpty, reason: missing.join('\n'));
    },
  );

  test('Widgetbook stories do not catalog unshipped PAGES widgets', () {
    final names = _catalogNames(buildWidgetbookDirectories());
    final present = [
      for (final name in _unshippedCatalogNames)
        if (names.contains(name)) name,
    ];
    expect(present, isEmpty, reason: present.join('\n'));
  });
}
