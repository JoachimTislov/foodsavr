import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/platform/feature_modules/feature_module_scope.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/widgets/settings/social_connections_section.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MockAuthService auth;

  setUp(() async {
    await setUpSettingsWidgetTest();
    auth = MockAuthService();
  });

  Future<void> pumpSection(
    WidgetTester tester, {
    FeatureModuleRegistry? modules,
    bool? credentialsConfigured,
  }) {
    final section = SocialConnectionsSection(
      authService: auth,
      logger: Logger(level: Level.off),
      credentialsConfigured: credentialsConfigured,
    );
    return pumpSettingsWidget(
      tester,
      modules == null
          ? section
          : FeatureModuleScope(modules: modules, child: section),
    );
  }

  testWidgets('hides the Facebook connect option when the module is off', (
    tester,
  ) async {
    final user = signedInUser([providerInfo('password')]);
    when(() => auth.currentUser).thenReturn(user);
    await pumpSection(tester, modules: _facebookModule(enabled: false));

    expect(find.text('Google'), findsOneWidget);
    expect(find.text('Facebook'), findsNothing);
    expect(find.text('Connect'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'keeps a linked Facebook account visible when the module is off',
    (tester) async {
      final user = signedInUser([
        providerInfo('password'),
        providerInfo('facebook.com', email: 'kari@facebook.com'),
      ]);
      when(() => auth.currentUser).thenReturn(user);
      await pumpSection(tester, modules: _facebookModule(enabled: false));

      expect(find.text('Facebook'), findsOneWidget);
      expect(find.text('kari@facebook.com'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('shows Facebook connect when the module is on', (tester) async {
    final user = signedInUser([providerInfo('password')]);
    when(() => auth.currentUser).thenReturn(user);
    await pumpSection(tester, modules: _facebookModule(enabled: true));

    expect(find.text('Facebook'), findsOneWidget);
    expect(find.text('Connect'), findsNWidgets(2));
  });

  testWidgets('hides Facebook connect when Android credentials are missing', (
    tester,
  ) async {
    final user = signedInUser([providerInfo('password')]);
    when(() => auth.currentUser).thenReturn(user);
    await pumpSection(tester, credentialsConfigured: false);

    expect(find.text('Facebook'), findsNothing);
    expect(find.text('Connect'), findsOneWidget);
    expect(tester.takeException(), isNull);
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
