import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/interfaces/i_activity_repository.dart';
import 'package:foodsavr/models/inbox_event.dart';
import 'package:foodsavr/models/registration_draft.dart';
import 'package:foodsavr/routes/page_trail.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/ui/app_theme.dart';
import 'package:foodsavr/utils/app_scroll_behavior.dart';
import 'package:foodsavr/utils/app_locales.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/startup_loader.dart';
import 'package:foodsavr/utils/theme_notifier.dart';
import 'package:foodsavr/views/activity_view.dart';
import 'package:foodsavr/views/collection_list_view.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:foodsavr/views/expiry_tracking_view.dart';
import 'package:foodsavr/views/inventory_detail_view.dart';
import 'package:foodsavr/views/main_navigation_view.dart';
import 'package:foodsavr/views/product_detail_view.dart';
import 'package:foodsavr/views/product_form_view.dart';
import 'package:foodsavr/views/settings_view.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/widgets/settings/settings_task_bar.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../widgetbook/fixtures/kitchen_fixtures.dart';
import '../widgetbook/fixtures/widgetbook_di.dart';

/// Headless snapshot harness for the legacy UI (`design/legacy/`).
///
/// Renders one real legacy screen per request, selected with
/// `?screen=<id>&theme=light|dark`, using the same in-memory fixtures as
/// `tool/widgetbook/`. `scripts/design/snapshot_legacy.py` builds this
/// entrypoint for web and screenshots it with headless Chrome at the
/// Compact/Medium/Expanded breakpoints, producing the browsable legacy
/// snapshot committed under `design/legacy/`.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await EasyLocalization.ensureInitialized();
  await Future.wait([
    initializeDateFormatting('en'),
    initializeDateFormatting('nb'),
  ]);
  ensureWidgetbookDependencies();
  getIt.registerSingleton<IActivityRepository>(_SnapshotActivityRepository());
  await applyWidgetbookScenario(emptyAccount: false);

  final params = Uri.base.queryParameters;
  final screenId = params['screen'] ?? 'dashboard';
  final dark = params['theme'] == 'dark';
  final builder = snapshotScreens[screenId] ?? snapshotScreens['dashboard']!;

  runApp(
    EasyLocalization(
      supportedLocales: supportedAppLocales,
      path: 'assets/translations',
      fallbackLocale: enLocale,
      startLocale: enLocale,
      saveLocale: false,
      child: _SnapshotApp(dark: dark, screenBuilder: builder),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => dismissStartupLoader());
}

/// Legacy screens captured by `scripts/design/snapshot_legacy.py`, keyed by
/// the `?screen=` id used in the manifest and gallery.
final Map<String, Widget Function()> snapshotScreens = {
  'dashboard': () => const DashboardView(),
  'shell': () => const _ShellPreview(),
  'inventory': () =>
      const CollectionListView(typeFilter: CollectionType.inventory),
  'inventory-detail': () =>
      InventoryDetailView(collection: KitchenFixtures.fridgeCollection),
  'shopping-list': () =>
      const CollectionListView(typeFilter: CollectionType.shoppingList),
  'expiry': () => const ExpiryTrackingView(),
  'activity': () => const ActivityView(),
  'settings': () => const SettingsView(),
  'product-detail': () => ProductDetailView(
    product: KitchenFixtures.stockedMilk(),
    onChanged: () {},
  ),
  'product-form': () => const _ProductFormModalPreview(),
  'import-modal': () => const _ImportModalPreview(),
};

class _SnapshotApp extends StatelessWidget {
  const _SnapshotApp({required this.dark, required this.screenBuilder});

  final bool dark;
  final Widget Function() screenBuilder;

  @override
  Widget build(BuildContext context) {
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => screenBuilder())],
    );
    return MaterialApp.router(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      title: 'LettMat legacy snapshot',
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      scrollBehavior: const AppScrollBehavior(),
      routerConfig: router,
    );
  }
}

/// Opens the legacy product form (an AdaptiveSheet modal, as launched from the
/// inventory screen) so the Product Form surface is captured as users see it.
class _ProductFormModalPreview extends StatefulWidget {
  const _ProductFormModalPreview();

  @override
  State<_ProductFormModalPreview> createState() =>
      _ProductFormModalPreviewState();
}

class _ProductFormModalPreviewState extends State<_ProductFormModalPreview> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ProductFormView.show(
          context,
          prefill: const RegistrationDraft(
            name: 'TINE Lettmelk 1 l',
            barcode: '7038010000843',
            category: 'dairy',
            tags: ['fridge', 'dairy'],
          ),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: CollectionListView(typeFilter: CollectionType.inventory),
    );
  }
}

/// Opens the quick-import modal above the shopping-list screen so the
/// Import/Modals surface is captured with its real dialog/sheet.
class _ImportModalPreview extends StatefulWidget {
  const _ImportModalPreview();

  @override
  State<_ImportModalPreview> createState() => _ImportModalPreviewState();
}

class _ImportModalPreviewState extends State<_ImportModalPreview> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        getIt<QuickImportShopping>().show(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: CollectionListView(typeFilter: CollectionType.shoppingList),
    );
  }
}

/// The legacy adaptive shell: navigation rail (extended on Expanded) plus the
/// Dashboard branch, mirroring `tool/widgetbook/stories/shell_stories.dart`.
class _ShellPreview extends StatelessWidget {
  const _ShellPreview();

  @override
  Widget build(BuildContext context) {
    final router = GoRouter(
      initialLocation: '/dashboard',
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (context, state, navigationShell) => MainNavigationView(
            navigationShell: navigationShell,
            taskBar: SettingsTaskBar(
              themeNotifier: getIt<ThemeNotifier>(),
              onSignOut: (_) {},
            ),
          ),
          branches: [
            StatefulShellBranch(
              observers: [PageTrail.branches[0]],
              routes: [
                GoRoute(
                  path: '/dashboard',
                  builder: (_, _) => const DashboardView(),
                  routes: [
                    GoRoute(
                      path: 'activity',
                      builder: (_, _) => const _ShellBranchPlaceholder(
                        title: 'Activity',
                        subtitle: 'Current /dashboard/activity route',
                      ),
                    ),
                  ],
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[1]],
              routes: [
                GoRoute(
                  path: '/my-inventory',
                  builder: (_, _) => const _ShellBranchPlaceholder(
                    title: 'Inventory',
                    subtitle: 'MainNavigationView branch 1',
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[2]],
              routes: [
                GoRoute(
                  path: '/shopping-lists',
                  builder: (_, _) => const _ShellBranchPlaceholder(
                    title: 'Shopping',
                    subtitle: 'MainNavigationView branch 2',
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[3]],
              routes: [
                GoRoute(
                  path: '/profile',
                  builder: (_, _) => const _ShellBranchPlaceholder(
                    title: 'Activity & Catalog',
                    subtitle: 'MainNavigationView branch 3',
                  ),
                ),
              ],
            ),
            StatefulShellBranch(
              observers: [PageTrail.branches[4]],
              routes: [
                GoRoute(
                  path: '/settings',
                  builder: (_, _) => const SettingsView(),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    return Router.withConfig(config: router);
  }
}

class _ShellBranchPlaceholder extends StatelessWidget {
  const _ShellBranchPlaceholder({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(subtitle, style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// One inbox page of kitchen-sink activity so the legacy Activity feed shows
/// real rows (receipt import + stock commands) instead of the empty state.
class _SnapshotActivityRepository implements IActivityRepository {
  static final DateTime _at = DateTime(2026, 11, 30, 12);

  @override
  Future<InboxPage> page(
    String userId, {
    Object? cursor,
    int limit = 30,
  }) async {
    return (
      events: [
        InboxEvent(
          id: 'receipt:rema:abc',
          source: 'receipt',
          receivedAt: _at,
          occurredAt: _at,
          payload: {
            'store': 'Rema 1000',
            'itemCount': 2,
            'productIds': ['prod-milk', 'prod-mince'],
          },
        ),
        InboxEvent(
          id: 'userCommand:app:consumed',
          source: 'userCommand',
          receivedAt: _at.subtract(const Duration(hours: 3)),
          occurredAt: _at.subtract(const Duration(hours: 3)),
          payload: {
            'type': 'consumed',
            'productId': 'prod-milk',
            'quantity': 1,
            'productName': 'TINE Lettmelk 1 l',
          },
        ),
        InboxEvent(
          id: 'userCommand:app:discarded',
          source: 'userCommand',
          receivedAt: _at.subtract(const Duration(days: 1)),
          occurredAt: _at.subtract(const Duration(days: 1)),
          payload: {
            'type': 'discarded',
            'productId': 'prod-bread',
            'quantity': 1,
            'productName': 'Grovbrød',
          },
        ),
      ],
      next: null,
    );
  }
}
