import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/action_edge.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/widgets/collection/collection_card.dart';
import 'package:foodsavr/widgets/collection/collection_header.dart';
import 'package:foodsavr/widgets/collection/collection_kickstart_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/test_translation_loader.dart';

import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/in_flight_guard.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:mocktail/mocktail.dart';

const _collection = Collection(
  id: 'c',
  name: 'Pantry',
  userId: 'user',
  type: CollectionType.inventory,
  productIds: [],
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableLevels = [];
    await EasyLocalization.ensureInitialized();
  });

  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: TestTranslationLoader(),
        child: Builder(
          builder: (context) => MaterialApp(
            localizationsDelegates: context.localizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('CollectionHeader', () {
    late List<String> renamed;

    Future<void> pumpHeader(
      WidgetTester tester, {
      bool startEditing = false,
    }) async {
      renamed = [];
      await pump(
        tester,
        CollectionHeader(
          collection: _collection,
          productCount: 3,
          startEditing: startEditing,
          onRename: (name) async => renamed.add(name),
          onDelete: () {},
        ),
      );
    }

    testWidgets('the trailing widget sits right-aligned at 320 px', (
      tester,
    ) async {
      await pump(
        tester,
        CollectionHeader(
          collection: _collection,
          productCount: 3,
          onDelete: () {},
          onBack: () {},
          trailing: const Text('Soonest expiry'),
        ),
      );
      tester.view.physicalSize = const Size(320, 800);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final trailing = tester.getRect(find.text('Soonest expiry'));
      expect(trailing.right, closeTo(320 - 8, 1));
      expect(
        trailing.top,
        greaterThan(tester.getRect(find.text('Pantry')).bottom),
      );
    });

    testWidgets('leading preference docks the actions on the left', (
      tester,
    ) async {
      await pump(
        tester,
        CollectionHeader(
          collection: _collection,
          productCount: 3,
          actionEdge: ActionEdge.leading,
          trailing: const Text('Soonest expiry'),
        ),
      );

      final actions = tester.getRect(find.text('Soonest expiry'));
      final count = tester.getRect(find.text('3 items'));
      expect(actions.left, closeTo(16, 1));
      expect(count.left, greaterThan(actions.right));
    });

    testWidgets('tapping the title edits it and Enter saves', (tester) async {
      await pumpHeader(tester);
      expect(find.byType(TextField), findsNothing);

      await tester.tap(find.text('Pantry'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);

      await tester.enterText(find.byType(TextField), '  Cellar ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(renamed, ['Cellar']);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('Escape cancels without saving', (tester) async {
      await pumpHeader(tester);
      await tester.tap(find.text('Pantry'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Cellar');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(renamed, isEmpty);
      expect(find.byType(TextField), findsNothing);
      expect(find.text('Pantry'), findsOneWidget);
    });

    testWidgets('an empty or unchanged name saves nothing', (tester) async {
      await pumpHeader(tester);
      await tester.tap(find.text('Pantry'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '   ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(renamed, isEmpty);
      expect(find.text('Pantry'), findsOneWidget);
    });

    testWidgets('an unnamed shopping list shows the default title', (
      tester,
    ) async {
      const unnamed = Collection(
        id: 'c',
        name: '',
        userId: 'user',
        type: CollectionType.shoppingList,
        productIds: [],
      );
      await pump(
        tester,
        CollectionHeader(collection: unnamed, productCount: 0),
      );

      expect(find.text('Shopping list'), findsOneWidget);
    });

    testWidgets('clearing a shopping-list title saves an empty stored name', (
      tester,
    ) async {
      const weekly = Collection(
        id: 'c',
        name: 'Weekly',
        userId: 'user',
        type: CollectionType.shoppingList,
        productIds: [],
      );
      renamed = [];
      await pump(
        tester,
        CollectionHeader(
          collection: weekly,
          productCount: 0,
          onRename: (name) async => renamed.add(name),
        ),
      );

      await tester.tap(find.text('Weekly'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '   ');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(renamed, ['']);
    });

    testWidgets('losing focus saves the name', (tester) async {
      await pumpHeader(tester);
      await tester.tap(find.text('Pantry'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Cellar');

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      expect(renamed, ['Cellar']);
    });

    testWidgets('startEditing focuses the title with its text selected', (
      tester,
    ) async {
      await pumpHeader(tester, startEditing: true);

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode!.hasFocus, isTrue);
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 6),
      );
    });

    testWidgets(
      'creating a shopping list shows the default name as the field hint',
      (tester) async {
        const unnamed = Collection(
          id: 'c',
          name: '',
          userId: 'user',
          type: CollectionType.shoppingList,
          productIds: [],
        );
        await pump(
          tester,
          CollectionHeader(
            collection: unnamed,
            productCount: 0,
            startEditing: true,
            onRename: (name) async {},
          ),
        );

        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.decoration!.hintText, 'Shopping list');
        expect(find.text('Shopping list'), findsOneWidget);
      },
    );

    testWidgets('creating an inventory shows a localized hint when empty', (
      tester,
    ) async {
      const unnamed = Collection(
        id: 'c',
        name: '',
        userId: 'user',
        type: CollectionType.inventory,
        productIds: [],
      );
      await pump(
        tester,
        CollectionHeader(
          collection: unnamed,
          productCount: 0,
          startEditing: true,
          onRename: (name) async {},
        ),
      );

      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.decoration!.hintText, 'Inventory name');
      expect(find.text('Inventory name'), findsOneWidget);
    });

    testWidgets(
      'renaming an inventory shows the hint when the name is cleared',
      (tester) async {
        await pumpHeader(tester);
        await tester.tap(find.text('Pantry'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '');

        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.decoration!.hintText, 'Inventory name');
        expect(find.text('Inventory name'), findsOneWidget);
      },
    );

    testWidgets(
      'renaming a shopping list shows the default name hint when cleared',
      (tester) async {
        const weekly = Collection(
          id: 'c',
          name: 'Weekly',
          userId: 'user',
          type: CollectionType.shoppingList,
          productIds: [],
        );
        renamed = [];
        await pump(
          tester,
          CollectionHeader(
            collection: weekly,
            productCount: 0,
            onRename: (name) async => renamed.add(name),
          ),
        );

        await tester.tap(find.text('Weekly'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '');

        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.decoration!.hintText, 'Shopping list');
        expect(find.text('Shopping list'), findsOneWidget);
      },
    );

    testWidgets('the count badge sits beside the title', (tester) async {
      await pumpHeader(tester);

      final title = tester.getRect(find.text('Pantry'));
      final badge = tester.getRect(find.text('3 items'));
      expect(badge.left, greaterThan(title.right));
      expect((badge.center.dy - title.center.dy).abs(), lessThan(8));
      expect(find.byIcon(Icons.edit), findsNothing);
    });

    testWidgets('the header is a compact band without a decorative surface', (
      tester,
    ) async {
      const described = Collection(
        id: 'c',
        name: 'Pantry',
        userId: 'user',
        type: CollectionType.inventory,
        productIds: [],
        description: 'Dry goods',
      );
      await pump(
        tester,
        CollectionHeader(
          collection: described,
          productCount: 3,
          onDelete: () {},
          onBack: () {},
          trailing: const Text('Soonest expiry'),
        ),
      );

      expect(find.text('Pantry'), findsOneWidget);
      expect(find.text('3 items'), findsOneWidget);
      expect(find.text('Soonest expiry'), findsOneWidget);
      expect(find.text('Dry goods'), findsOneWidget);
      expect(find.text('My Inventory'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      expect(
        _decorativeBanners(tester, find.byType(CollectionHeader)),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a wide window keeps the actions on the title line', (
      tester,
    ) async {
      await pump(
        tester,
        CollectionHeader(
          collection: _collection,
          productCount: 3,
          onDelete: () {},
          onBack: () {},
          trailing: const Text('Soonest expiry'),
        ),
      );
      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpAndSettle();

      final title = tester.getRect(find.text('Pantry'));
      final trailing = tester.getRect(find.text('Soonest expiry'));
      expect((trailing.center.dy - title.center.dy).abs(), lessThan(8));
      expect(trailing.left, greaterThan(title.right));
      expect(find.byIcon(Icons.arrow_back), findsOneWidget);
      expect(find.byIcon(Icons.delete_outline), findsOneWidget);
      expect(find.text('3 items'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('CollectionCard shows the count badge beside the title', (
    tester,
  ) async {
    await pump(
      tester,
      const CollectionCard(collection: _collection, productCount: 12),
    );

    final title = tester.getRect(find.text('Pantry'));
    final badge = tester.getRect(find.text('12 items'));
    expect(badge.left, greaterThan(title.right));
    expect((badge.center.dy - title.center.dy).abs(), lessThan(8));
  });

  testWidgets('CollectionCard shows the default title for an unnamed list', (
    tester,
  ) async {
    const unnamed = Collection(
      id: 'c',
      name: '',
      userId: 'user',
      type: CollectionType.shoppingList,
      productIds: [],
    );
    await pump(
      tester,
      const CollectionCard(collection: unnamed, productCount: 2),
    );

    expect(find.text('Shopping list'), findsOneWidget);
    expect(find.text('2 items'), findsOneWidget);
  });

  testWidgets('a kickstart card can fill the width of its section', (
    tester,
  ) async {
    await pump(
      tester,
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CollectionKickstartCard(
            type: CollectionType.inventory,
            onChanged: () async {},
            productAdd: _ProductAdd(),
            createFlow: _CreateFlow(),
            camera: _Camera(),
            fillWidth: true,
          ),
        ],
      ),
    );

    expect(tester.getSize(find.byType(Card)).width, 400);
  });
}

/// Full-width rounded banner inside [scope]. A small count chip is not one.
Iterable<Container> _decorativeBanners(WidgetTester tester, Finder scope) {
  return tester
      .widgetList<Container>(
        find.descendant(of: scope, matching: find.byType(Container)),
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

class _ProductAdd extends Mock implements ProductAddHelper {}

class _Camera extends Mock implements CameraCapability {
  _Camera() {
    when(() => hasCamera()).thenAnswer((_) async => false);
  }
}

class _CreateFlow extends Mock implements CollectionCreateFlow {
  @override
  final InFlightGuard guard = InFlightGuard();
}
