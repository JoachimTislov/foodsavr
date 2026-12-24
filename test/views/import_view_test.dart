import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/views/import_view.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../support/localized_app.dart';

class _OAuth extends Mock implements IOAuthService {}

class _Actions extends Mock implements DashboardActions {}

class _QuickImport extends Mock implements QuickImportShopping {}

void main() {
  setUpAll(() async {
    registerFallbackValue(Provider.coop);
    await setUpLocalizedApp();
  });

  setUp(() async {
    await getIt.reset();
    final oauth = _OAuth();
    when(() => oauth.getConnection(any())).thenAnswer((_) async => null);
    when(() => oauth.signedInAccount).thenReturn('user');
    when(() => oauth.signedInSession).thenReturn(('user', 1));
    getIt
      ..registerSingleton<Logger>(Logger(level: Level.off))
      ..registerSingleton<DashboardActions>(_Actions())
      ..registerSingleton<QuickImportShopping>(_QuickImport())
      ..registerSingleton<OAuthController>(
        OAuthController(oauth, Logger(level: Level.off)),
      );
  });

  tearDown(() => getIt.reset());

  testWidgets('lists every Intake way in, including grocery stores', (
    tester,
  ) async {
    await pumpLocalized(tester, const ImportView());
    await tester.pumpAndSettle();

    expect(find.text('Import'), findsWidgets);
    expect(find.byKey(const Key('import_receipt_scan')), findsOneWidget);
    expect(find.byKey(const Key('import_barcode_scan')), findsOneWidget);
    expect(find.byKey(const Key('import_paste_list')), findsOneWidget);
    expect(find.byKey(const Key('import_catalog_pick')), findsOneWidget);
    expect(find.byKey(const Key('import_loyalty_cards')), findsOneWidget);
    expect(find.text('GROCERY INTEGRATIONS'), findsOneWidget);
  });
}
