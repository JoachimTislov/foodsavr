import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/domains/catalog/api.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/widgets/inventory/list_sort_menu.dart';
import 'package:foodsavr/widgets/product/view_mode_toggle.dart';
import 'package:foodsavr/interfaces/i_bulk_items_repository.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/services/bulk_items_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/views/product_list_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:foodsavr/views/receipt_scan_view.dart';
import 'package:foodsavr/widgets/common/feature_module_resolver_scope.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/feature_modules.dart';
import '../support/add_product_harness.dart';
import '../support/localized_app.dart';

void main() {
  late AddProductHarness harness;

  setUpAll(setUpLocalizedApp);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    harness = AddProductHarness();
    await harness.register();
  });
  tearDown(() => getIt.reset());

  /// The bundled catalog with the Remote Config [key] switched off.
  FeatureModuleRegistry without(String key) => FeatureModuleRegistry.parse(
    File(featureModuleCatalogAsset).readAsStringSync(),
    remoteEnabled: (candidate) => candidate != key,
  );

  Future<void> pump(WidgetTester tester, FeatureModuleRegistry modules) async {
    harness.mockDeviceCamera(tester);
    harness.useTallWindow(tester);
    await pumpLocalized(
      tester,
      FeatureModuleScope(modules: modules, child: const ProductListView()),
    );
  }

  Future<void> pumpLive(WidgetTester tester, FeatureModuleResolver resolver) {
    harness.mockDeviceCamera(tester);
    harness.useTallWindow(tester);
    return pumpLocalized(
      tester,
      FeatureModuleResolverScope(
        resolver: resolver,
        child: const ProductListView(),
      ),
    );
  }

  final android = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets('docks sort and view mode on the preferred edge', (tester) async {
    await pump(tester, without('none'));

    void expectCluster(ActionEdge edge) {
      final title = tester.getRect(find.text('My products'));
      final sort = tester.getRect(find.byType(ListSortMenu));
      final mode = tester.getRect(find.byType(ViewModeToggle));
      expect(mode.left, greaterThanOrEqualTo(sort.right - 1));
      expect(mode.left - sort.right, lessThan(24));
      if (edge == ActionEdge.trailing) {
        expect(sort.left, greaterThan(title.right - 1));
      } else {
        expect(title.left, greaterThan(mode.right - 1));
      }
    }

    expectCluster(ActionEdge.trailing);

    await getIt<PreferencesController>().setActionEdge(ActionEdge.leading);
    await tester.pumpAndSettle();

    expectCluster(ActionEdge.leading);
  });

  testWidgets('the products header is a compact band on phone and desktop', (
    tester,
  ) async {
    for (final size in [const Size(360, 800), const Size(1200, 900)]) {
      await pump(tester, without('none'));
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();

      final title = find.text('My products');
      expect(title, findsOneWidget);
      expect(find.byType(ListSortMenu), findsOneWidget);
      expect(find.byType(ViewModeToggle), findsOneWidget);
      expect(decorativeBanners(tester, title), isEmpty);
      expect(
        (tester.getRect(title).center.dy -
                tester.getRect(find.byType(ListSortMenu)).center.dy)
            .abs(),
        lessThan(12),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('offers both scanners while their modules are on', (
    tester,
  ) async {
    await pump(tester, without('none'));

    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.text('Scan Barcode'), findsOneWidget);
  }, variant: android);

  testWidgets('receipt scanning off hides only the receipt button', (
    tester,
  ) async {
    await pump(tester, without('module_receipt_scan'));

    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.text('Scan Barcode'), findsOneWidget);
  }, variant: android);

  testWidgets('barcode scanning off turns the scan button into Add', (
    tester,
  ) async {
    await pump(tester, without('module_barcode_scan'));

    expect(find.text('Scan Barcode'), findsNothing);
    expect(find.text('Scan Receipt'), findsOneWidget);
    expect(find.byIcon(Icons.qr_code_scanner), findsNothing);
  }, variant: android);

  testWidgets('hiding receipt scanning removes the receipt button at once', (
    tester,
  ) async {
    final resolver = liveResolver();
    await pumpLive(tester, resolver);
    expect(find.text('Scan Receipt'), findsOneWidget);

    await resolver.setHidden(FeatureModuleIds.receiptScan, true);
    await tester.pumpAndSettle();

    expect(find.text('Scan Receipt'), findsNothing);
    expect(find.byType(ReceiptScanView), findsNothing);
    expect(find.text('Scan Barcode'), findsOneWidget);
  }, variant: android);

  testWidgets('expiry tracking off hides expiry sort and filters', (
    tester,
  ) async {
    await pump(tester, without('module_expiry_tracking'));

    expect(find.text('Expires Soon'), findsNothing);
    expect(find.text('Expired'), findsNothing);
    expect(find.text('Fresh'), findsNothing);
    await tester.tap(find.byTooltip('Sort products'));
    await tester.pumpAndSettle();
    expect(find.text('Soonest expiry'), findsNothing);
    expect(find.text('Name'), findsOneWidget);
  });

  testWidgets(
    'expiry tracking off keeps stock visible under a leftover expired filter',
    (tester) async {
      const owner = OwnerId('user');
      harness.catalog.personal['user'] = {
        'milk': const CatalogEntry(id: 'milk', ownerId: owner, name: 'Milk'),
      };
      await harness.inventory.addEntry(
        owner,
        product: harness.catalog.personal['user']!['milk']!.toSnapshot(),
        quantity: 1,
        operationId: const OperationId('seed-fresh'),
        expiryDate: DateTime.utc(2027, 1, 15),
      );
      SharedPreferences.setMockInitialValues({
        'listQuery.products.user': jsonEncode({
          'status': 'expired',
          'sort': 'original',
        }),
      });
      await pump(tester, without('module_expiry_tracking'));
      await tester.pumpAndSettle();

      expect(find.text('Milk'), findsOneWidget);
    },
  );

  testWidgets('expiry tracking off hides select by status', (tester) async {
    const owner = OwnerId('user');
    harness.catalog.personal['user'] = {
      'milk': const CatalogEntry(id: 'milk', ownerId: owner, name: 'Milk'),
    };
    await harness.inventory.addEntry(
      owner,
      product: harness.catalog.personal['user']!['milk']!.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed-milk'),
      expiryDate: DateTime.utc(2026, 12, 20),
    );
    await pump(tester, without('module_expiry_tracking'));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Milk'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Select all'), findsOneWidget);
    expect(find.byTooltip('Select by status'), findsNothing);
  });

  testWidgets('expiry tracking off hides expired status on product cards', (
    tester,
  ) async {
    const owner = OwnerId('user');
    harness.catalog.personal['user'] = {
      'milk': const CatalogEntry(id: 'milk', ownerId: owner, name: 'Milk'),
    };
    await harness.inventory.addEntry(
      owner,
      product: harness.catalog.personal['user']!['milk']!.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed-expired'),
      expiryDate: DateTime.utc(2026, 12, 1),
    );
    await pump(tester, without('module_expiry_tracking'));
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Expired'), findsNothing);
  });

  testWidgets('inventory off keeps products and hides adding', (tester) async {
    const owner = OwnerId('user');
    harness.catalog.personal['user'] = {
      'milk': const CatalogEntry(id: 'milk', ownerId: owner, name: 'Milk'),
    };
    await harness.inventory.addEntry(
      owner,
      product: harness.catalog.personal['user']!['milk']!.toSnapshot(),
      quantity: 1,
      operationId: const OperationId('seed-inventory-off'),
    );
    await pump(tester, without('module_inventory'));
    await tester.pumpAndSettle();

    expect(find.text('Milk'), findsOneWidget);
    expect(find.text('Add Product'), findsNothing);
    expect(find.text('Scan Barcode'), findsNothing);
  });

  testWidgets(
    'inventory off hides Move on an open selection and keeps Delete',
    (tester) async {
      const owner = OwnerId('user');
      harness.catalog.personal['user'] = {
        'milk': const CatalogEntry(id: 'milk', ownerId: owner, name: 'Milk'),
      };
      await harness.inventory.addEntry(
        owner,
        product: harness.catalog.personal['user']!['milk']!.toSnapshot(),
        quantity: 1,
        operationId: const OperationId('seed-selection-move'),
      );
      final resolver = liveResolver();
      await pumpLive(tester, resolver);
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Milk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Move to…'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pumpAndSettle();

      expect(find.text('Milk'), findsOneWidget);
      expect(find.byTooltip('Move to…'), findsNothing);
      expect(find.byTooltip('Delete'), findsOneWidget);
    },
  );

  testWidgets(
    'selection move writes nothing when inventory turns off while the dialog is open',
    (tester) async {
      const owner = OwnerId('user');
      harness.catalog.personal['user'] = {
        'milk': const CatalogEntry(id: 'milk', ownerId: owner, name: 'Milk'),
      };
      await harness.inventory.addEntry(
        owner,
        product: harness.catalog.personal['user']!['milk']!.toSnapshot(),
        quantity: 1,
        operationId: const OperationId('seed-late-move'),
      );
      final collections = getIt<CollectionService>();
      when(
        () => collections.getCollectionsForUser(
          'user',
          type: CollectionType.inventory,
        ),
      ).thenAnswer(
        (_) async => const [
          Collection(id: 'inv', name: 'Fridge', productIds: [], userId: 'user'),
          Collection(
            id: 'pantry',
            name: 'Pantry',
            productIds: [],
            userId: 'user',
          ),
        ],
      );
      final moves = <String>[];
      getIt.registerSingleton<BulkItemsService>(
        BulkItemsService(
          _RecordingBulkRepository(moves),
          getIt<ProductService>(),
          Logger(level: Level.off),
        ),
      );
      final resolver = liveResolver();
      await pumpLive(tester, resolver);
      await tester.pumpAndSettle();

      await tester.longPress(find.text('Milk'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Move to…'));
      await tester.pumpAndSettle();
      expect(find.text('Pantry'), findsOneWidget);

      await resolver.setHidden(FeatureModuleIds.inventory, true);
      await tester.pump();
      expect(find.text('Pantry'), findsOneWidget);
      await tester.tap(find.text('Pantry'));
      await tester.pump();

      expect(moves, isEmpty);
    },
  );
}

class _RecordingBulkRepository implements IBulkItemsRepository {
  _RecordingBulkRepository(this.moves);

  final List<String> moves;

  @override
  Future<BulkUndo> move(
    String userId,
    Set<String> productIds, {
    required String toId,
    String? fromId,
    void Function()? onRejected,
  }) async {
    moves.add(toId);
    return () async {};
  }

  @override
  Future<BulkDeletion> delete(
    String userId,
    Set<String> productIds, {
    String? listId,
    Set<String> textItemIds = const {},
    void Function()? onRejected,
  }) => throw UnimplementedError();
}

/// Full-width rounded banner behind [title].
Iterable<Container> decorativeBanners(WidgetTester tester, Finder title) {
  return tester
      .widgetList<Container>(
        find.ancestor(of: title, matching: find.byType(Container)),
      )
      .where((container) {
        final decoration = container.decoration;
        if (decoration is! BoxDecoration) return false;
        final radius = decoration.borderRadius;
        return radius is BorderRadius &&
            radius.topLeft.x == 0 &&
            radius.bottomLeft.x >= 16;
      });
}
