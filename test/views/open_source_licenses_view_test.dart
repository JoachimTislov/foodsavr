import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/views/open_source_licenses_view.dart';
import 'package:foodsavr/widgets/common/master_detail_layout.dart';
import 'package:foodsavr/widgets/settings/about_section.dart';
import 'package:foodsavr/widgets/settings/license_row.dart';
import 'package:foodsavr/widgets/settings/license_text_viewer.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Entry extends LicenseEntry {
  _Entry(this.packages, this._text);

  @override
  final Iterable<String> packages;
  final String _text;

  @override
  Iterable<LicenseParagraph> get paragraphs => [LicenseParagraph(_text, 0)];
}

const _mit =
    'MIT License\n\nPermission is hereby granted, free of charge, to any person obtaining a copy.';
const _bsd3 =
    'BSD 3-Clause License\n\nRedistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:\nNeither the name of the copyright holder nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.';

final _entries = [
  _Entry(const ['firebase_core'], _bsd3),
  _Entry(const ['go_router'], _bsd3),
  _Entry(const ['get_it'], _mit),
];

Widget _app(Widget child) {
  return EasyLocalization(
    supportedLocales: const [Locale('en'), Locale('nb')],
    path: 'assets/translations',
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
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

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.runAsync(() async {
    await tester.pumpWidget(_app(child));
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await tester.pumpAndSettle();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  EasyLocalization.logger.enableBuildModes = [];
  EasyLocalization.logger.enableLevels = [];

  setUp(() async {
    PackageInfo.setMockInitialValues(
      appName: 'LettMat',
      packageName: 'app.foodsavr',
      version: '1.15.5',
      buildNumber: '52',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets('About lists Open-source licenses without loading the registry', (
    tester,
  ) async {
    var loads = 0;
    await _pump(
      tester,
      AboutSection(
        pwaInstallController: null,
        version: '1.0.0 (1)',
        showLegal: false,
        showChangelog: false,
      ),
    );

    expect(find.text('Open-source licenses'), findsOneWidget);
    expect(loads, 0);

    await _pump(
      tester,
      OpenSourceLicensesView(
        loadLicenses: () async* {
          loads += 1;
          yield* Stream.fromIterable(_entries);
        },
      ),
    );
    expect(loads, 1);
    expect(find.text('go_router'), findsOneWidget);
  });

  testWidgets('search and SPDX chips filter the package list', (tester) async {
    await _pump(
      tester,
      OpenSourceLicensesView(loadLicenses: () => Stream.fromIterable(_entries)),
    );

    expect(find.widgetWithText(LicenseRow, 'firebase_core'), findsOneWidget);
    expect(find.widgetWithText(LicenseRow, 'get_it'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'get_it');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(LicenseRow, 'get_it'), findsOneWidget);
    expect(find.widgetWithText(LicenseRow, 'firebase_core'), findsNothing);
    expect(find.widgetWithText(LicenseRow, 'go_router'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'MIT 1'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(LicenseRow, 'get_it'), findsOneWidget);
    expect(find.widgetWithText(LicenseRow, 'go_router'), findsNothing);
  });

  testWidgets('compact windows open a full-page verbatim notice', (
    tester,
  ) async {
    await _pump(
      tester,
      OpenSourceLicensesView(loadLicenses: () => Stream.fromIterable(_entries)),
    );

    await tester.tap(find.text('go_router'));
    await tester.pumpAndSettle();

    expect(find.byType(LicenseTextViewer), findsOneWidget);
    expect(find.textContaining('Redistribution and use'), findsOneWidget);
    expect(find.text('Copy text'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('expanded windows show the list and notice side by side', (
    tester,
  ) async {
    await _pump(
      tester,
      OpenSourceLicensesView(loadLicenses: () => Stream.fromIterable(_entries)),
      size: const Size(1280, 800),
    );

    expect(
      MasterDetailLayout.isSplit(
        tester.element(find.byType(OpenSourceLicensesView)),
      ),
      isTrue,
    );
    expect(find.widgetWithText(LicenseRow, 'go_router'), findsOneWidget);
    expect(find.byType(LicenseTextViewer), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.textContaining('Redistribution and use'), findsOneWidget);

    await tester.tap(find.widgetWithText(LicenseRow, 'get_it'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Permission is hereby granted'), findsOneWidget);
    expect(find.widgetWithText(LicenseRow, 'go_router'), findsOneWidget);
  });
}
