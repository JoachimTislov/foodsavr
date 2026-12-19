import 'dart:async';

import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/services/feature_module_remote_config.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _RemoteConfig extends Mock implements FirebaseRemoteConfig {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(
      RemoteConfigSettings(
        fetchTimeout: Duration.zero,
        minimumFetchInterval: Duration.zero,
      ),
    );
  });

  const defaults = {'module_a': true, 'module_b': false};
  late _RemoteConfig remoteConfig;
  late StreamController<RemoteConfigUpdate> updates;
  late Map<String, bool> server;

  setUp(() {
    remoteConfig = _RemoteConfig();
    updates = StreamController<RemoteConfigUpdate>.broadcast();
    server = {...defaults};
    when(() => remoteConfig.setDefaults(any())).thenAnswer((_) async {});
    when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {});
    when(() => remoteConfig.setConfigSettings(any())).thenAnswer((_) async {});
    when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) async => true);
    when(() => remoteConfig.activate()).thenAnswer((_) async => true);
    when(() => remoteConfig.getBool(any())).thenAnswer(
      (invocation) => server[invocation.positionalArguments.single as String]!,
    );
    when(() => remoteConfig.onConfigUpdated).thenAnswer((_) => updates.stream);
  });

  tearDown(() => updates.close());

  FeatureModuleRemoteConfig create([
    FirebaseRemoteConfig? config,
    bool production = false,
  ]) => FeatureModuleRemoteConfig(
    config,
    defaults,
    Logger(level: Level.off),
    production: production,
    retryDelays: const [Duration.zero, Duration.zero],
  );

  test('starts from the bundled defaults; unknown keys stay on', () {
    final config = create(remoteConfig);

    expect(config.isOn('module_a'), isTrue);
    expect(config.isOn('module_b'), isFalse);
    expect(config.isOn('module_unknown'), isTrue);
  });

  test('an unknown key fails closed in production', () async {
    final config = create(remoteConfig, true);
    addTearDown(config.dispose);

    await config.start();

    expect(config.isOn('module_a'), isTrue);
    expect(config.isOn('module_b'), isFalse);
    expect(config.isOn('module_unknown'), isFalse);
  });

  test('an unknown key stays on outside production', () {
    final config = create(remoteConfig);

    expect(config.isOn('module_unknown'), isTrue);
  });

  test(
    'a defaults registration failure keeps prod-off modules off in production',
    () async {
      when(
        () => remoteConfig.setDefaults(any()),
      ).thenThrow(Exception('no app'));
      final config = create(remoteConfig, true);
      addTearDown(config.dispose);

      await config.start();

      expect(config.isOn('module_b'), isFalse);
      expect(config.isOn('module_unknown'), isFalse);
      verifyNever(() => remoteConfig.getBool(any()));
    },
  );

  test(
    'a real-time update applies in production and unknown keys stay off',
    () async {
      final config = create(remoteConfig, true);
      addTearDown(config.dispose);
      await config.start();

      server['module_b'] = true;
      updates.add(RemoteConfigUpdate({'module_b'}));
      await pumpEventQueue();

      expect(config.isOn('module_b'), isTrue);
      expect(config.isOn('module_unknown'), isFalse);
    },
  );

  test('without Remote Config the bundled defaults stay', () async {
    final config = create();
    await config.start();

    expect(config.isOn('module_a'), isTrue);
    expect(config.isOn('module_b'), isFalse);
  });

  test('registers the bundled defaults and applies fetched values', () async {
    server = {'module_a': false, 'module_b': true};
    final config = create(remoteConfig);
    addTearDown(config.dispose);
    var notified = 0;
    config.addListener(() => notified++);

    await config.start();

    verify(() => remoteConfig.setDefaults(defaults)).called(1);
    expect(config.isOn('module_a'), isFalse);
    expect(config.isOn('module_b'), isTrue);
    expect(notified, 1);
  });

  test('an unreachable Remote Config keeps the defaults', () async {
    when(() => remoteConfig.fetchAndActivate()).thenThrow(Exception('offline'));
    final config = create(remoteConfig);
    addTearDown(config.dispose);

    await config.start();

    expect(config.isOn('module_a'), isTrue);
    expect(config.isOn('module_b'), isFalse);
  });

  test(
    'a transient fetch failure is retried; defaults apply meanwhile',
    () async {
      server = {'module_a': false, 'module_b': true};
      final second = Completer<bool>();
      var attempts = 0;
      when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) {
        attempts++;
        return attempts == 1
            ? Future<bool>.error(Exception('transient'))
            : second.future;
      });
      when(() => remoteConfig.getBool(any())).thenAnswer((invocation) {
        final key = invocation.positionalArguments.single as String;
        return attempts > 1 && second.isCompleted
            ? server[key]!
            : defaults[key]!;
      });
      final config = create(remoteConfig);
      addTearDown(config.dispose);

      final starting = config.start();
      await pumpEventQueue();

      expect(attempts, 2);
      expect(config.isOn('module_a'), isTrue);
      expect(config.isOn('module_b'), isFalse);

      second.complete(true);
      await starting;

      expect(config.isOn('module_a'), isFalse);
      expect(config.isOn('module_b'), isTrue);
    },
  );

  test(
    'retries are bounded; a persistent failure keeps the defaults',
    () async {
      when(
        () => remoteConfig.fetchAndActivate(),
      ).thenThrow(Exception('offline'));
      final config = create(remoteConfig);
      addTearDown(config.dispose);

      await config.start();

      verify(() => remoteConfig.fetchAndActivate()).called(3);
      expect(config.isOn('module_a'), isTrue);
      expect(config.isOn('module_b'), isFalse);
    },
  );

  test('the default retry schedule is short and bounded', () {
    final total = FeatureModuleRemoteConfig.defaultRetryDelays.fold(
      Duration.zero,
      (sum, delay) => sum + delay,
    );

    expect(FeatureModuleRemoteConfig.defaultRetryDelays, isNotEmpty);
    expect(total, lessThanOrEqualTo(const Duration(seconds: 30)));
  });

  test(
    'an offline relaunch applies previously activated values before fetching',
    () async {
      var storageLoaded = false;
      when(() => remoteConfig.ensureInitialized()).thenAnswer((_) async {
        storageLoaded = true;
        server = {'module_a': false, 'module_b': false};
      });
      when(() => remoteConfig.getBool(any())).thenAnswer((invocation) {
        final key = invocation.positionalArguments.single as String;
        return storageLoaded ? server[key]! : defaults[key]!;
      });
      final gate = Completer<bool>();
      when(
        () => remoteConfig.fetchAndActivate(),
      ).thenAnswer((_) => gate.future);
      final config = create(remoteConfig);
      addTearDown(config.dispose);

      await config.loadCached();

      verify(() => remoteConfig.ensureInitialized()).called(1);
      expect(config.isOn('module_a'), isFalse);
      verifyNever(() => remoteConfig.fetchAndActivate());

      final starting = config.start();
      await pumpEventQueue();
      expect(config.isOn('module_a'), isFalse);

      gate.completeError(Exception('offline'));
      await starting;

      verify(() => remoteConfig.setDefaults(defaults)).called(1);
      expect(config.isOn('module_a'), isFalse);
    },
  );

  test(
    'start applies cached kill switches while fetchAndActivate is still pending',
    () async {
      server = {'module_a': false, 'module_b': false};
      final gate = Completer<bool>();
      when(
        () => remoteConfig.fetchAndActivate(),
      ).thenAnswer((_) => gate.future);
      final config = create(remoteConfig);
      addTearDown(config.dispose);

      final starting = config.start();
      await pumpEventQueue();

      expect(config.isOn('module_a'), isFalse);
      gate.completeError(Exception('timeout'));
      await starting;

      expect(config.isOn('module_a'), isFalse);
    },
  );

  test('a failure to register defaults never reads unset values', () async {
    when(() => remoteConfig.setDefaults(any())).thenThrow(Exception('no app'));
    final config = create(remoteConfig);
    addTearDown(config.dispose);

    await config.start();

    expect(config.isOn('module_a'), isTrue);
    verifyNever(() => remoteConfig.getBool(any()));
  });

  test(
    'a real-time update of a module key applies without a restart',
    () async {
      final config = create(remoteConfig);
      addTearDown(config.dispose);
      await config.start();
      var notified = 0;
      config.addListener(() => notified++);

      server['module_a'] = false;
      updates.add(RemoteConfigUpdate({'module_a'}));
      await pumpEventQueue();

      verify(() => remoteConfig.activate()).called(1);
      expect(config.isOn('module_a'), isFalse);
      expect(notified, 1);
    },
  );

  test('updates of unrelated keys are ignored', () async {
    final config = create(remoteConfig);
    addTearDown(config.dispose);
    await config.start();

    updates.add(RemoteConfigUpdate({'other_flag'}));
    await pumpEventQueue();

    verifyNever(() => remoteConfig.activate());
  });

  test(
    'falls back to fetch-only when real-time updates are unsupported',
    () async {
      server = {'module_a': false, 'module_b': true};
      when(
        () => remoteConfig.onConfigUpdated,
      ).thenThrow(UnsupportedError('not supported on this platform'));
      final config = create(remoteConfig);
      addTearDown(config.dispose);

      await config.start();

      expect(config.isOn('module_a'), isFalse);
      expect(config.isOn('module_b'), isTrue);
    },
  );

  test(
    'refresh fetches again after start so a resume can pick up a kill switch',
    () async {
      final config = create(remoteConfig);
      addTearDown(config.dispose);
      await config.start();

      server['module_a'] = false;
      await config.refresh();

      verify(() => remoteConfig.fetchAndActivate()).called(2);
      expect(config.isOn('module_a'), isFalse);
    },
  );

  test('start uses the five-minute fetch interval', () async {
    final intervals = <Duration>[];
    when(() => remoteConfig.setConfigSettings(any())).thenAnswer((invocation) {
      intervals.add(
        (invocation.positionalArguments.single as RemoteConfigSettings)
            .minimumFetchInterval,
      );
      return Future<void>.value();
    });
    final config = create(remoteConfig);
    addTearDown(config.dispose);

    await config.start();

    expect(intervals, [FeatureModuleRemoteConfig.minimumFetchInterval]);
    expect(
      FeatureModuleRemoteConfig.minimumFetchInterval,
      const Duration(minutes: 5),
    );
  });

  test(
    'resume bypasses the fetch interval and applies a kill switch',
    () async {
      final intervals = <Duration>[];
      when(() => remoteConfig.setConfigSettings(any())).thenAnswer((
        invocation,
      ) {
        intervals.add(
          (invocation.positionalArguments.single as RemoteConfigSettings)
              .minimumFetchInterval,
        );
        return Future<void>.value();
      });
      final config = create(remoteConfig);
      addTearDown(config.dispose);
      await config.start();

      server['module_a'] = false;
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await pumpEventQueue();

      verify(() => remoteConfig.fetchAndActivate()).called(2);
      expect(intervals, contains(Duration.zero));
      expect(intervals.last, FeatureModuleRemoteConfig.minimumFetchInterval);
      expect(config.isOn('module_a'), isFalse);
    },
  );

  test('concurrent start calls fetch and subscribe only once', () async {
    final gate = Completer<bool>();
    when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) => gate.future);
    final config = create(remoteConfig);
    addTearDown(config.dispose);

    final first = config.start();
    final second = config.start();
    gate.complete(true);
    await Future.wait([first, second]);

    verify(() => remoteConfig.setDefaults(defaults)).called(1);
    verify(() => remoteConfig.fetchAndActivate()).called(1);
    verify(() => remoteConfig.onConfigUpdated).called(1);
  });

  test('disposing while start is in flight skips refresh and listen', () async {
    final gate = Completer<bool>();
    when(() => remoteConfig.fetchAndActivate()).thenAnswer((_) => gate.future);
    final config = create(remoteConfig);

    final starting = config.start();
    config.dispose();
    gate.complete(true);
    await starting;

    verifyNever(() => remoteConfig.onConfigUpdated);
  });
}
