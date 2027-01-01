import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/error_reporting_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:foodsavr/widgets/common/action_dock.dart';
import 'package:foodsavr/widgets/dashboard/dashboard_collections_section.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Collections extends Mock implements CollectionService {}

class _Routes extends Mock implements IntentRoutes {}

class _ProductAdd extends Mock implements ProductAddHelper {}

class _QuickImport extends Mock implements QuickImportShopping {}

class _Camera extends Mock implements CameraCapability {
  _Camera() {
    when(() => hasCamera()).thenAnswer((_) async => false);
  }
}

void main() {
  setUpAll(() async {
    registerFallbackValue(CollectionType.inventory);
    await setUpLocalizedApp();
  });

  testWidgets(
    'inline add button disables and shows progress while create is in flight',
    (tester) async {
      final auth = _Auth();
      when(() => auth.getUserId()).thenReturn('user');
      final collections = _Collections();
      final pending = Completer<Collection>();
      when(
        () => collections.createWithDefaultName(
          any(),
          any(),
          baseName: any(named: 'baseName'),
        ),
      ).thenAnswer((_) => pending.future);
      final flow = CollectionCreateFlow(
        auth,
        collections,
        UserErrors(Logger(level: Level.off), const NoopErrorReporter()),
        _Routes(),
      );

      await pumpLocalized(
        tester,
        Scaffold(
          body: DashboardCollectionsSection(
            type: CollectionType.inventory,
            collections: const [
              Collection(
                id: 'inv-1',
                name: 'Fridge',
                productIds: [],
                userId: 'user',
                type: CollectionType.inventory,
              ),
            ],
            productCounts: const {},
            onChanged: () async {},
            productAdd: _ProductAdd(),
            createFlow: flow,
            quickImport: _QuickImport(),
            camera: _Camera(),
            routes: _Routes(),
          ),
        ),
      );

      final addButton = find.ancestor(
        of: find.byTooltip('Add Inventory'),
        matching: find.byType(IconButton),
      );
      expect(addButton, findsOneWidget);
      expect(tester.widget<IconButton>(addButton).onPressed, isNotNull);

      await tester.tap(addButton);
      await tester.pump();

      expect(tester.widget<IconButton>(addButton).onPressed, isNull);
      expect(
        find.descendant(
          of: addButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );

      pending.completeError(StateError('offline'));
      await tester.pumpAndSettle();

      expect(tester.widget<IconButton>(addButton).onPressed, isNotNull);
      expect(
        find.descendant(
          of: addButton,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
    },
  );

  testWidgets('expanded inventory header keeps the standard layout without the '
      'bespoke Add Product button', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final auth = _Auth();
    when(() => auth.getUserId()).thenReturn('user');
    final flow = CollectionCreateFlow(
      auth,
      _Collections(),
      UserErrors(Logger(level: Level.off), const NoopErrorReporter()),
      _Routes(),
    );

    await pumpLocalized(
      tester,
      Scaffold(
        body: DashboardCollectionsSection(
          type: CollectionType.inventory,
          collections: const [
            Collection(
              id: 'inv-1',
              name: 'Fridge',
              productIds: [],
              userId: 'user',
              type: CollectionType.inventory,
            ),
          ],
          productCounts: const {},
          onChanged: () async {},
          productAdd: _ProductAdd(),
          createFlow: flow,
          quickImport: _QuickImport(),
          camera: _Camera(),
          routes: _Routes(),
        ),
      ),
    );

    final header = find.ancestor(
      of: find.text('My Inventory'),
      matching: find.byType(ActionDock),
    );
    expect(
      find.descendant(of: header, matching: find.text('Add Product')),
      findsNothing,
    );
    expect(
      find.descendant(of: header, matching: find.byType(TextButton)),
      findsNothing,
    );
    // The standard header action is the icon-only create.
    expect(
      find.descendant(of: header, matching: find.byTooltip('Add Inventory')),
      findsOneWidget,
    );
  });

  testWidgets('header actions dock to the preferred action edge', (
    tester,
  ) async {
    final auth = _Auth();
    when(() => auth.getUserId()).thenReturn('user');
    final flow = CollectionCreateFlow(
      auth,
      _Collections(),
      UserErrors(Logger(level: Level.off), const NoopErrorReporter()),
      _Routes(),
    );

    Future<void> pump(ActionEdge edge) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpLocalized(
        tester,
        Scaffold(
          body: DashboardCollectionsSection(
            type: CollectionType.inventory,
            collections: const [
              Collection(
                id: 'inv-1',
                name: 'Fridge',
                productIds: [],
                userId: 'user',
                type: CollectionType.inventory,
              ),
            ],
            productCounts: const {},
            onChanged: () async {},
            productAdd: _ProductAdd(),
            createFlow: flow,
            quickImport: _QuickImport(),
            camera: _Camera(),
            routes: _Routes(),
            actionEdge: edge,
          ),
        ),
      );
    }

    await pump(ActionEdge.trailing);
    final trailingTitle = tester.getRect(find.text('My Inventory'));
    final trailingAdd = tester.getRect(find.byTooltip('Add Inventory'));
    expect(trailingAdd.left, greaterThan(trailingTitle.right));

    await pump(ActionEdge.leading);
    final leadingTitle = tester.getRect(find.text('My Inventory'));
    final leadingAdd = tester.getRect(find.byTooltip('Add Inventory'));
    expect(leadingTitle.left, greaterThan(leadingAdd.right));
  });
}
