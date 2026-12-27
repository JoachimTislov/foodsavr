import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/legal_docs.dart';
import 'package:foodsavr/views/legal_document_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_translation_loader.dart';

final _translations = MultiLocaleTestTranslationLoader();

Widget _app(Widget child, {Locale locale = const Locale('en')}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('nb')],
    path: 'assets/translations',
    assetLoader: _translations,
    fallbackLocale: const Locale('en'),
    startLocale: locale,
    saveLocale: false,
    child: Builder(
      builder: (context) => MaterialApp(
        localizationsDelegates: context.localizationDelegates,
        supportedLocales: context.supportedLocales,
        locale: context.locale,
        home: Scaffold(body: child),
      ),
    ),
  );
}

Future<void> _pumpDocument(
  WidgetTester tester,
  LegalDoc document, {
  required String environment,
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.runAsync(() async {
    await tester.pumpWidget(
      _app(
        LegalDocumentView(document: document, environment: environment),
        locale: locale,
      ),
    );
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await tester.pump();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('a development build shows the tester terms', (tester) async {
    await _pumpDocument(tester, LegalDoc.terms, environment: 'development');

    expect(
      find.textContaining('Test Environment Terms of Service'),
      findsOneWidget,
    );
  });

  testWidgets('a production build shows the terms of service', (tester) async {
    await _pumpDocument(tester, LegalDoc.terms, environment: 'production');

    expect(find.textContaining('Terms of Service for LettMat'), findsOneWidget);
    expect(find.textContaining('Test Environment'), findsNothing);
  });

  testWidgets('a Bokmål user sees the Bokmål text', (tester) async {
    await _pumpDocument(
      tester,
      LegalDoc.terms,
      environment: 'development',
      locale: const Locale('nb'),
    );

    expect(find.textContaining('Vilkår for bruk i testmiljø'), findsOneWidget);
  });

  testWidgets('shows the contact email of the manifest', (tester) async {
    late LegalDocumentManifest manifest;
    await tester.runAsync(() async {
      manifest = await LegalDocs.loadManifest(environment: 'production');
    });
    await _pumpDocument(tester, LegalDoc.privacy, environment: 'production');

    expect(
      find.textContaining(manifest.operator.contactEmail, findRichText: true),
      findsOneWidget,
    );
  });
}
