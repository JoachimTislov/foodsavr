import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:foodsavr/widgets/auth/social_auth_section.dart';

import '../../helpers/feature_modules.dart';
import '../../helpers/in_memory_preferences_repository.dart';
import '../../helpers/test_translation_loader.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    EasyLocalization.logger.enableBuildModes = [];
    EasyLocalization.logger.enableLevels = [];
  });

  Future<void> pumpSection(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
    FeatureModuleResolver? moduleResolver,
    bool? credentialsConfigured,
  }) async {
    final section = SocialAuthSection(
      isLoading: false,
      onGooglePressed: () {},
      onFacebookPressed: () {},
      moduleResolver: moduleResolver,
      credentialsConfigured: credentialsConfigured,
    );
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: const [Locale('en')],
        startLocale: const Locale('en'),
        saveLocale: false,
        path: 'assets/translations',
        assetLoader: TestTranslationLoader(),
        child: Builder(
          builder: (context) => MaterialApp(
            locale: context.locale,
            supportedLocales: context.supportedLocales,
            localizationsDelegates: context.localizationDelegates,
            home: Scaffold(
              body: modules == null
                  ? section
                  : FeatureModuleScope(modules: modules, child: section),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hides Continue with Facebook when the module is off', (
    tester,
  ) async {
    await pumpSection(tester, modules: _facebookModule(enabled: false));

    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Continue with Facebook'), findsNothing);
  });

  testWidgets('shows Continue with Facebook when the module is on', (
    tester,
  ) async {
    await pumpSection(tester, modules: _facebookModule(enabled: true));

    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Continue with Facebook'), findsOneWidget);
  });

  testWidgets('hides Continue with Facebook when Android credentials are '
      'missing', (tester) async {
    await pumpSection(tester, credentialsConfigured: false);

    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.text('Continue with Facebook'), findsNothing);
  });

  testWidgets('a sign-in resolver with the module off hides Facebook', (
    tester,
  ) async {
    final preferences = signedInPreferences(InMemoryPreferencesRepository());
    final resolver = bundledResolver(
      preferences,
      off: {'module_facebook_auth'},
    );
    addTearDown(() {
      resolver.dispose();
      preferences.dispose();
    });

    await pumpSection(tester, moduleResolver: resolver);

    expect(find.text('Continue with Facebook'), findsNothing);
    expect(find.text('Continue with Google'), findsOneWidget);
  });
}

FeatureModuleRegistry _facebookModule({required bool enabled}) =>
    FeatureModuleRegistry([
      const FeatureModule(
        id: 'facebookAuth',
        dependencies: [],
        costClass: 'onDevice',
        entitlement: 'standard',
        userHideable: false,
        trialable: false,
        killSwitchable: true,
        remoteConfigKey: 'module_facebook_auth',
        productionDefault: false,
        status: 'built',
      ),
    ], remoteEnabled: (_) => enabled);
