import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_lifecycle.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/contracts/product_snapshot.dart';
import 'package:foodsavr/domains/suggestions/api.dart';
import 'package:foodsavr/domains/suggestions/testing.dart';
import 'package:foodsavr/models/dashboard_insights.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_insights_section.dart';

import '../../support/localized_app.dart';

/// A [SuggestionsApi] whose read is rejected, as when the domain is paused.
class _PausedSuggestionsApi implements SuggestionsApi {
  @override
  Future<List<ShoppingSuggestion>> getShoppingSuggestions(
    OwnerId ownerId, {
    int limit = 20,
    bool refresh = false,
  }) async => throw const DomainPausedException(
    domainId: 'suggestions',
    mode: DomainMode.paused,
  );

  @override
  Future<LearnedShelfLife?> getLearnedShelfLife(
    OwnerId ownerId,
    ProductId productId, {
    bool refresh = false,
  }) => throw UnimplementedError();

  @override
  Future<Map<ProductId, LearnedShelfLife>> listLearnedShelfLives(
    OwnerId ownerId, {
    bool refresh = false,
  }) => throw UnimplementedError();

  @override
  Future<void> invalidateCache(OwnerId ownerId) => throw UnimplementedError();
}

ShoppingSuggestion _suggestion(String name, int quantity) => ShoppingSuggestion(
  product: ProductSnapshot(productId: ProductId('p-$name'), name: name),
  suggestedQuantity: quantity,
  reason: ShoppingSuggestionReason.depleted,
  score: 1,
);

void main() {
  setUpAll(setUpLocalizedApp);

  Future<void> pump(
    WidgetTester tester,
    SuggestionsApi? api, {
    bool useFirst = false,
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLocalized(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: DashboardInsightsSection(
            actions: _Actions(),
            camera: CameraCapability(
              CameraPreferenceService(),
              CameraPermissionService(CameraPreferenceService()),
            ),
            insights: const DashboardInsights(productCount: 3),
            suggestionsApi: api,
            useFirst: useFirst,
            userId: api == null ? null : 'user',
            onChanged: () async {},
          ),
        ),
      ),
    );
  }

  testWidgets('renders a chip per suggestion when the domain has some', (
    tester,
  ) async {
    final api = FakeSuggestionsApi()
      ..suggestionsByOwner['user'] = [
        _suggestion('Milk', 2),
        _suggestion('Bread', 1),
      ];
    await pump(tester, api);

    expect(find.text('Suggested for your shopping list'), findsOneWidget);
    expect(find.text('Milk ×2'), findsOneWidget);
    expect(find.text('Bread ×1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'use-first path does not lead with the shopping suggestion strip',
    (tester) async {
      final api = FakeSuggestionsApi()
        ..suggestionsByOwner['user'] = [_suggestion('Milk', 2)];
      await pump(tester, api, useFirst: true);

      expect(find.text('Insights'), findsOneWidget);
      expect(find.text('Suggested for your shopping list'), findsNothing);
      expect(find.text('Milk ×2'), findsNothing);
      expect(find.byIcon(Icons.shopping_basket_outlined), findsNothing);
    },
  );

  testWidgets('stays hidden when the domain has no suggestions', (
    tester,
  ) async {
    await pump(tester, FakeSuggestionsApi());

    expect(find.text('Suggested for your shopping list'), findsNothing);
    expect(find.byType(Chip), findsNothing);
  });

  testWidgets('stays hidden when the suggestions domain is paused', (
    tester,
  ) async {
    await pump(tester, _PausedSuggestionsApi());

    expect(find.text('Suggested for your shopping list'), findsNothing);
    expect(find.byType(Chip), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stays hidden without a suggestions api', (tester) async {
    await pump(tester, null);

    expect(find.text('Suggested for your shopping list'), findsNothing);
    expect(find.byType(Chip), findsNothing);
  });

  testWidgets('stays hidden when autoShoppingList module is disabled', (
    tester,
  ) async {
    final api = FakeSuggestionsApi()
      ..suggestionsByOwner['user'] = [_suggestion('Milk', 2)];
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final modules = FeatureModuleRegistry.parse(
      File(featureModuleCatalogAsset).readAsStringSync(),
    );
    await pumpLocalized(
      tester,
      FeatureModuleScope(
        modules: modules,
        child: Scaffold(
          body: SingleChildScrollView(
            child: DashboardInsightsSection(
              actions: _Actions(),
              camera: CameraCapability(
                CameraPreferenceService(),
                CameraPermissionService(CameraPreferenceService()),
              ),
              insights: const DashboardInsights(productCount: 3),
              suggestionsApi: api,
              userId: 'user',
              onChanged: () async {},
            ),
          ),
        ),
      ),
    );

    expect(find.text('Suggested for your shopping list'), findsNothing);
    expect(find.byType(Chip), findsNothing);
  });
}

class _Actions implements DashboardActions {
  @override
  Future<bool> run(BuildContext context, DashboardAction action) async => false;
}
