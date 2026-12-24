import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/utils/app_locales.dart';
import 'package:foodsavr/utils/startup_loader.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:widgetbook/widgetbook.dart';

import 'catalog.dart';
import 'fixtures/widgetbook_di.dart';
import 'frames/render_image.dart';

/// Survives dart2js minify so Hosting can reject a release bundle that
/// accidentally compiled this entrypoint.
const String widgetbookBundleMarker = 'foodsavr.widgetbook.bundle';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (widgetbookBundleMarker.isEmpty) {
    throw StateError(widgetbookBundleMarker);
  }
  await EasyLocalization.ensureInitialized();
  await Future.wait([
    initializeDateFormatting('en'),
    initializeDateFormatting('nb'),
    preloadRenderAssetManifest(),
  ]);
  ensureWidgetbookDependencies();
  await applyWidgetbookScenario(emptyAccount: false);

  runApp(
    EasyLocalization(
      supportedLocales: supportedAppLocales,
      path: 'assets/translations',
      fallbackLocale: enLocale,
      startLocale: enLocale,
      saveLocale: false,
      child: const FoodSavrWidgetbookApp(),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => dismissStartupLoader());
}

/// Root Widgetbook application hosting FoodSavr's baseline `WIDGETS` catalog
/// without Firebase initialization.
class FoodSavrWidgetbookApp extends StatelessWidget {
  const FoodSavrWidgetbookApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Widgetbook.material(
      directories: buildWidgetbookDirectories(),
      addons: buildWidgetbookAddons(context),
    );
  }
}
