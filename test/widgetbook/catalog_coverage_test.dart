import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Current Shell, Dashboard, Lists, Products, and Settings surfaces the app
/// ships. Widgetbook stories must mention each path so the live catalog stays
/// aligned with `lib/` (#1081).
const _requiredCatalogPaths = <String>[
  'lib/views/main_navigation_view.dart',
  'lib/widgets/common/app_navigation_rail.dart',
  'lib/widgets/common/app_breadcrumbs.dart',
  'lib/widgets/common/lettmat_logo.dart',
  'lib/widgets/settings/settings_task_bar.dart',
  'lib/views/dashboard_view.dart',
  'lib/widgets/dashboard/dashboard_insights_section.dart',
  'lib/widgets/dashboard/insight_tile.dart',
  'lib/widgets/dashboard/expiring_soon_section.dart',
  'lib/widgets/dashboard/expired_items_section.dart',
  'lib/widgets/dashboard/dashboard_collections_section.dart',
  'lib/widgets/dashboard/dashboard_entry_points.dart',
  'lib/widgets/dashboard/dashboard_action_button.dart',
  'lib/widgets/dashboard/estimated_count_banner.dart',
  'lib/widgets/dashboard/expiring_item_card.dart',
  'lib/widgets/dashboard/dashboard_section_grid.dart',
  'lib/widgets/collection/account_kickstart_card.dart',
  'lib/widgets/collection/collection_kickstart_card.dart',
  'lib/widgets/common/kickstart_card.dart',
  'lib/widgets/insights/waste_insight_card.dart',
  'lib/widgets/product/product_list_item.dart',
  'lib/widgets/product/product_card_compact.dart',
  'lib/widgets/product/product_card_normal.dart',
  'lib/widgets/product/product_card_details.dart',
  'lib/widgets/product/view_mode_toggle.dart',
  'lib/widgets/collection/shopping_list_item_card.dart',
  'lib/widgets/collection/collection_card.dart',
  'lib/widgets/collection/add_text_item_field.dart',
  'lib/widgets/inventory/list_query_controls.dart',
  'lib/widgets/inventory/list_sort_menu.dart',
  'lib/widgets/common/search_field.dart',
  'lib/widgets/common/empty_state_widget.dart',
  'lib/widgets/common/inline_submit_field.dart',
  'lib/widgets/activity/activity_tile.dart',
  'lib/widgets/common/adaptive_sheet.dart',
  'lib/views/collection_list_view.dart',
  'lib/views/product_detail_view.dart',
  'lib/widgets/product/product_details_card.dart',
  'lib/widgets/product/expiries_section.dart',
  'lib/widgets/product/stock_actions.dart',
  'lib/widgets/product/quantity_section.dart',
  'lib/widgets/product/estimated_expiry_indicator.dart',
  'lib/widgets/product/product_detail_item.dart',
  'lib/widgets/product/product_lookup_panel.dart',
  'lib/views/catalog_review_queue_view.dart',
  'lib/views/settings_view.dart',
  'lib/views/profile_view.dart',
  'lib/widgets/settings/settings_hub.dart',
  'lib/widgets/settings/appearance_section.dart',
  'lib/widgets/settings/shorthand_toggles.dart',
  'lib/widgets/settings/about_section.dart',
  'lib/widgets/settings/functionality_section.dart',
  'lib/widgets/settings/feature_modules_section.dart',
  'lib/widgets/settings/data_export_section.dart',
  'lib/widgets/settings/social_connections_section.dart',
  'lib/widgets/settings/domain_lifecycle_section.dart',
  'lib/widgets/settings/action_edge_section.dart',
  'lib/widgets/settings/dashboard_action_section.dart',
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

bool _mentionsPath(String sources, String libPath) {
  final packagePath = libPath.replaceFirst('lib/', 'package:foodsavr/');
  return sources.contains(libPath) || sources.contains(packagePath);
}

void main() {
  test('WIDGETS.md lists every current lib/widgets and lib/views file', () {
    final inventory = File('design/WIDGETS.md').readAsStringSync();
    final missing = <String>[];

    for (final file
        in Directory('lib/views').listSync().whereType<File>().where(
          (file) => file.path.endsWith('.dart'),
        )) {
      final path = 'lib/views/${file.uri.pathSegments.last}';
      if (!inventory.contains(path)) missing.add(path);
    }

    for (final entity in Directory('lib/widgets').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      final relative = path.substring(path.indexOf('lib/widgets/'));
      if (!inventory.contains(relative)) missing.add(relative);
    }

    expect(missing, isEmpty, reason: missing.join('\n'));
  });

  test(
    'Widgetbook stories cover current Shell, Dashboard, Lists, Products, and Settings widgets',
    () {
      final sources = _storySources();
      final missing = [
        for (final path in _requiredCatalogPaths)
          if (!_mentionsPath(sources, path)) path,
      ];
      expect(missing, isEmpty, reason: missing.join('\n'));
    },
  );

  test('Widgetbook stories do not catalog unshipped PAGES widgets', () {
    final sources = _storySources();
    expect(sources.contains('mode_fab.dart'), isFalse);
    expect(sources.contains('open_source_licenses_view.dart'), isFalse);
    expect(sources.contains('catalog_product_detail_view.dart'), isFalse);
    expect(sources.contains('mode_switcher_section.dart'), isFalse);
  });
}
