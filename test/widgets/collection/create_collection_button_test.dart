import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/services/error_reporting_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/collection_types.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/widgets/collection/create_collection_button.dart';
import 'package:logger/logger.dart';
import 'package:foodsavr/app/route_intents.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}

class _Collections extends Mock implements CollectionService {}

class _Routes extends Mock implements IntentRoutes {}

void main() {
  setUpAll(() async {
    registerFallbackValue(CollectionType.shoppingList);
    await setUpLocalizedApp();
  });

  testWidgets('rapid taps on a slow create make one collection', (
    tester,
  ) async {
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
    var created = 0;

    await pumpLocalized(
      tester,
      Scaffold(
        body: CreateCollectionButton(
          type: CollectionType.shoppingList,
          createFlow: flow,
          onCreated: () async => created++,
        ),
      ),
    );

    final button = find.byType(CreateCollectionButton);
    for (var i = 0; i < 3; i++) {
      await tester.tap(button, warnIfMissed: false);
    }
    await tester.pump();

    verify(
      () => collections.createWithDefaultName(
        'user',
        CollectionType.shoppingList,
        baseName: any(named: 'baseName'),
      ),
    ).called(1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(created, 0);
  });
}
