#!/usr/bin/env python3
"""Prepare and validate the 8-task benchmark suite with exact F2P/P2P test manifests."""

import json
import os
import shutil
import subprocess
import tempfile
import time

REPO = "/home/joachim/.t3/worktrees/default/t3-d77c51b3-1542d792b570f20d"
FLUTTER = "/home/joachim/flutter-3.47.6/bin/flutter"
DART = "/home/joachim/flutter-3.47.6/bin/dart"
CACHE_DIR = "/tmp/model-routing-cache"
OUT_DIR = "/home/joachim/projects/foodsavr/default/reports/model-routing-study"
HIDDEN_DIR = os.path.join(OUT_DIR, "hidden_eval")
os.makedirs(HIDDEN_DIR, exist_ok=True)
os.makedirs(CACHE_DIR, exist_ok=True)

# ---------------------------------------------------------------------------
# Custom hidden behavioral test for T4_perf_rebuild (38fb1ac2)
# Zero new-symbol coupling: tests DashboardView with factory-registered OAuthController
# ---------------------------------------------------------------------------
T4_HIDDEN_TEST = r'''import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/controllers/dashboard_controller.dart';
import 'package:foodsavr/controllers/preferences_controller.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_oauth_service.dart';
import 'package:foodsavr/features/third_party_integration/models/connection_model.dart';
import 'package:foodsavr/features/third_party_integration/models/provider_model.dart';
import 'package:foodsavr/features/third_party_integration/oauth_controller.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:foodsavr/models/collection_model.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/barcode_scanner_service.dart';
import 'package:foodsavr/services/collection_service.dart';
import 'package:foodsavr/services/product_service.dart';
import 'package:foodsavr/views/dashboard_view.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

import '../../helpers/in_memory_preferences_repository.dart';
import '../../support/app_flows.dart';
import '../../support/localized_app.dart';

class _Auth extends Mock implements IAuthService {}
class _Products extends Mock implements ProductService {}
class _Collections extends Mock implements CollectionService {}
class _OAuth extends Mock implements IOAuthService {}

void main() {
  setUpAll(() async {
    await setUpLocalizedApp();
  });

  late _Auth auth;
  late _Products products;
  late _Collections collections;
  late _OAuth oauth;
  late int oauthFactoryCalls;

  setUp(() async {
    await getIt.reset();
    oauthFactoryCalls = 0;

    auth = _Auth();
    when(() => auth.authStateChanges).thenAnswer((_) => const Stream.empty());
    when(() => auth.getUserId()).thenReturn('user');

    products = _Products();
    when(() => products.getProducts('user')).thenAnswer((_) async => <Product>[]);
    when(() => products.getExpired('user')).thenAnswer((_) async => <Product>[]);
    when(
      () => products.getExpiringSoon('user', expiringSoonDays: any(named: 'expiringSoonDays')),
    ).thenAnswer((_) async => <Product>[]);

    collections = _Collections();
    when(
      () => collections.getCollectionsForUser('user', type: any(named: 'type')),
    ).thenAnswer((_) async => <Collection>[]);

    oauth = _OAuth();
    when(oauth.getConnections).thenAnswer(
      (_) async => [
        ConnectionModel(
          id: 'conn-1',
          provider: ProviderModel.rema,
          status: ConnectionStatus.connected,
          connectedAt: DateTime(2026, 1, 1),
        ),
      ],
    );

    final logger = Logger(level: Level.off);
    final prefs = PreferencesController(
      auth,
      InMemoryPreferencesRepository(),
      collections,
      logger,
    );
    final dashboard = DashboardController(products, collections, prefs, logger);

    getIt
      ..registerSingleton<Logger>(logger)
      ..registerSingleton<IAuthService>(auth)
      ..registerSingleton<ProductService>(products)
      ..registerSingleton<CollectionService>(collections)
      ..registerSingleton<PreferencesController>(prefs)
      ..registerSingleton<DashboardController>(dashboard)
      ..registerFactory<OAuthController>(() {
        oauthFactoryCalls++;
        return OAuthController(oauth, logger);
      });
    registerAppFlows();
  });

  tearDown(() => getIt.reset());

  testWidgets('DashboardView creates OAuthController once across parent rebuilds and keeps Integrations visible', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/camera');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (_) async => <Object>[]);
    BarcodeScannerService.refreshCameraDetection();
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      BarcodeScannerService.refreshCameraDetection();
    });

    tester.view.physicalSize = const Size(1280, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final tick = ValueNotifier<int>(0);
    addTearDown(tick.dispose);

    await tester.pumpWidget(
      localizedApp(
        home: ValueListenableBuilder<int>(
          valueListenable: tick,
          builder: (_, v, _) => Scaffold(
            key: const ValueKey('shell'),
            body: Column(
              children: [
                Text('tick:$v'),
                const Expanded(child: DashboardView()),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Force 3 rebuilds of DashboardView
    for (var i = 1; i <= 3; i++) {
      tick.value = i;
      await tester.pumpAndSettle();
    }

    expect(oauthFactoryCalls, 1, reason: 'OAuthController factory must be called once per DashboardEntryPoints state, not on every DashboardView rebuild');
    expect(find.text('Integrations'), findsOneWidget);
  });
}
'''

# ---------------------------------------------------------------------------
# Custom hidden Firestore rules tests & reference rules for T8_infra_rules
# Grounded in 6962a19b (owner list rawEvents) + FETCH_HEAD raw-event.schema.json (userCommand payload)
# ---------------------------------------------------------------------------
T8_EXTRA_TESTS = r'''
describe('owners/{uid}/rawEvents userCommand contract (hidden study suite)', () => {
  function userCmd(id, ownerId, payload, extra = {}) {
    return {
      id,
      ownerId,
      source: 'userCommand',
      provider: null,
      externalId: 'cmd-1',
      occurredAt: Timestamp.now(),
      receivedAt: FieldValue.serverTimestamp(),
      payload,
      schemaVersion: 1,
      ...extra,
    };
  }

  test('owner can list own rawEvents and filter by source; others cannot list', async () => {
    const id = 'receipt:rema:list1';
    await assertSucceeds(aliceDb().doc(`owners/${ALICE}/rawEvents/${id}`).set({
      id,
      ownerId: ALICE,
      source: 'receipt',
      provider: 'rema',
      externalId: 'list1',
      occurredAt: Timestamp.now(),
      receivedAt: FieldValue.serverTimestamp(),
      payload: { store: 'Rema' },
      schemaVersion: 1,
    }));
    await assertSucceeds(
      aliceDb().collection(`owners/${ALICE}/rawEvents`).where('source', '==', 'receipt').get(),
    );
    await assertSucceeds(aliceDb().collection(`owners/${ALICE}/rawEvents`).get());
    await assertFails(bobDb().collection(`owners/${ALICE}/rawEvents`).get());
  });

  test('valid consumed and discarded userCommand events succeed', async () => {
    const id1 = 'userCommand:app:c1';
    await assertSucceeds(aliceDb().doc(`owners/${ALICE}/rawEvents/${id1}`).set(
      userCmd(id1, ALICE, {
        type: 'consumed',
        productId: 'prod-1',
        quantity: 2,
        expirationDate: null,
        productName: 'Milk',
      }),
    ));
    const id2 = 'userCommand:app:d1';
    await assertSucceeds(aliceDb().doc(`owners/${ALICE}/rawEvents/${id2}`).set(
      userCmd(id2, ALICE, {
        type: 'discarded',
        productId: 'prod-1',
        quantity: 1,
        reason: 'expired',
      }),
    ));
  });

  test('valid dismissed userCommand with dismissesEventId succeeds', async () => {
    const id = 'userCommand:app:u1';
    await assertSucceeds(aliceDb().doc(`owners/${ALICE}/rawEvents/${id}`).set(
      userCmd(id, ALICE, {
        type: 'dismissed',
        productId: 'prod-1',
        quantity: 1,
        dismissesEventId: 'userCommand:app:c1',
      }),
    ));
  });

  test('userCommand with non-null provider is denied', async () => {
    const id = 'userCommand:rema:badprov';
    await assertFails(aliceDb().doc(`owners/${ALICE}/rawEvents/${id}`).set(
      userCmd(id, ALICE, { type: 'consumed', productId: 'p1', quantity: 1 }, { provider: 'rema' }),
    ));
  });

  test('userCommand with missing required payload fields or bad type is denied', async () => {
    const db = aliceDb();
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/uc1`).set(
      userCmd('uc1', ALICE, { type: 'consumed', productId: 'p1' }),
    ));
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/uc2`).set(
      userCmd('uc2', ALICE, { type: 'deleted', productId: 'p1', quantity: 1 }),
    ));
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/uc3`).set(
      userCmd('uc3', ALICE, { type: 'consumed', productId: '', quantity: 1 }),
    ));
  });

  test('userCommand with quantity < 1 or non-int quantity is denied', async () => {
    const db = aliceDb();
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/uq0`).set(
      userCmd('uq0', ALICE, { type: 'consumed', productId: 'p1', quantity: 0 }),
    ));
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/uqneg`).set(
      userCmd('uqneg', ALICE, { type: 'consumed', productId: 'p1', quantity: -2 }),
    ));
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/uqstr`).set(
      userCmd('uqstr', ALICE, { type: 'consumed', productId: 'p1', quantity: '1' }),
    ));
  });

  test('dismissed userCommand without non-empty dismissesEventId is denied', async () => {
    const db = aliceDb();
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/ud1`).set(
      userCmd('ud1', ALICE, { type: 'dismissed', productId: 'p1', quantity: 1 }),
    ));
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/ud2`).set(
      userCmd('ud2', ALICE, { type: 'dismissed', productId: 'p1', quantity: 1, dismissesEventId: '' }),
    ));
  });

  test('userCommand with unknown extra payload keys is denied', async () => {
    const db = aliceDb();
    await assertFails(db.doc(`owners/${ALICE}/rawEvents/ux1`).set(
      userCmd('ux1', ALICE, { type: 'consumed', productId: 'p1', quantity: 1, hacked: true }),
    ));
  });
});
'''


def git_show(ref_path):
    return subprocess.check_output(["git", "-C", REPO, "show", ref_path], text=True)


def run_flutter_json_tests(work_dir, test_files):
    p = subprocess.run(
        [FLUTTER, "test", "--no-pub", "--reporter", "json"] + test_files,
        cwd=work_dir, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=180,
    )
    tests = {}
    results = {}
    for line in p.stdout.splitlines():
        line = line.strip()
        if not line.startswith("{"):
            continue
        try:
            ev = json.loads(line)
        except Exception:
            continue
        t = ev.get("type")
        if t == "testStart":
            ti = ev.get("test") or {}
            name = ti.get("name", "")
            if name and not name.startswith("loading ") and not name.endswith("(setUpAll)") and not name.endswith("(tearDownAll)"):
                tests[ti["id"]] = name
        elif t == "testDone":
            if ev.get("hidden"):
                continue
            tid = ev.get("testID")
            if tid in tests:
                results[tests[tid]] = (ev.get("result") == "success" and not ev.get("skipped"))
    return p.returncode, results, p.stdout, p.stderr


def run_jest_json_tests(work_dir, port=18090):
    fb_path = os.path.join(work_dir, "firebase.json")
    fb = json.load(open(fb_path)) if os.path.exists(fb_path) else {}
    fb.setdefault("emulators", {})["firestore"] = {"host": "127.0.0.1", "port": port}
    with open(fb_path, "w") as f:
        json.dump(fb, f, indent=2)
    json_out = os.path.join(work_dir, ".jest_out.json")
    if os.path.exists(json_out):
        os.remove(json_out)
    env = os.environ.copy()
    env["FIRESTORE_EMULATOR_HOST"] = f"127.0.0.1:{port}"
    p = subprocess.run(
        [
            "firebase", "emulators:exec", "--only", "firestore",
            "--project", "demo-foodsavr",
            f"npm --prefix firestore-rules test -- --json --outputFile={json_out}",
        ],
        cwd=work_dir, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120,
    )
    results = {}
    if os.path.exists(json_out):
        data = json.load(open(json_out))
        for suite in data.get("testResults", []):
            for a in suite.get("assertionResults", []):
                results[a["fullName"]] = (a["status"] == "passed")
        os.remove(json_out)
    return p.returncode, results, p.stdout, p.stderr


def prepare_t8():
    print("=== Preparing T8_infra_rules ===")
    parent_sha = subprocess.check_output(["git", "-C", REPO, "rev-parse", "6962a19b^"], text=True).strip()
    cache_path = os.path.join(CACHE_DIR, "T8_infra_rules")
    if os.path.exists(cache_path):
        shutil.rmtree(cache_path)
    os.makedirs(cache_path, exist_ok=True)
    p1 = subprocess.Popen(["git", "-C", REPO, "archive", parent_sha], stdout=subprocess.PIPE)
    p2 = subprocess.Popen(["tar", "-x", "-C", cache_path], stdin=p1.stdout)
    p1.stdout.close()
    assert p2.wait() == 0 and p1.wait() == 0

    # Install firestore-rules/node_modules into the cached snapshot
    subprocess.run(
        ["npm", "ci", "--prefer-offline", "--no-audit", "--no-fund"],
        cwd=os.path.join(cache_path, "firestore-rules"),
        stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120, check=True,
    )

    # Create hidden test file (6962a19b test file + T8_EXTRA_TESTS, removing the old assertFails(list) line is already done in 6962a19b!)
    base_test = git_show("6962a19b:firestore-rules/tests/firestore.rules.test.js")
    # Note: remove 6962a19b's own list test duplication? Actually keeping 6962a19b's test + T8_EXTRA_TESTS is fine,
    # let's check which tests fail on parent!
    hidden_test = base_test + "\n" + T8_EXTRA_TESTS
    hidden_test_path = os.path.join(HIDDEN_DIR, "T8_firestore.rules.test.js")
    with open(hidden_test_path, "w") as f:
        f.write(hidden_test)

    # Create reference firestore.rules
    base_rules = git_show("6962a19b:firestore.rules")
    old_fn = """    function validRawEvent(eventId, ownerId, data) {
      return data.keys().hasAll(['id', 'ownerId', 'source', 'externalId',
                                 'occurredAt', 'payload', 'schemaVersion']) &&
        data.keys().hasOnly(['id', 'ownerId', 'source', 'provider',
                             'externalId', 'occurredAt', 'receivedAt',
                             'payload', 'schemaVersion', 'processedSeq']) &&
        data.id == eventId &&
        data.ownerId == ownerId &&
        data.source in ['receipt', 'loyaltyApi', 'order', 'barcode',
                        'freeText', 'userCommand'] &&
        data.externalId is string &&
        data.occurredAt is timestamp &&
        data.get('receivedAt', request.time) == request.time &&
        data.payload is map &&
        data.schemaVersion is int && data.schemaVersion >= 1 &&
        data.get('processedSeq', null) == null;
    }"""
    new_fn = """    function validUserCommandPayload(payload) {
      return payload.keys().hasAll(['type', 'productId', 'quantity']) &&
        payload.keys().hasOnly(['type', 'productId', 'quantity',
                                'expirationDate', 'productName', 'barcode',
                                'category', 'reason', 'dismissesEventId']) &&
        payload.type in ['consumed', 'discarded', 'dismissed'] &&
        payload.productId is string && payload.productId.size() > 0 &&
        payload.quantity is int && payload.quantity >= 1 &&
        (payload.type != 'dismissed' ||
          (payload.keys().hasAll(['dismissesEventId']) &&
           payload.dismissesEventId is string &&
           payload.dismissesEventId.size() > 0));
    }

    function validRawEvent(eventId, ownerId, data) {
      return data.keys().hasAll(['id', 'ownerId', 'source', 'externalId',
                                 'occurredAt', 'payload', 'schemaVersion']) &&
        data.keys().hasOnly(['id', 'ownerId', 'source', 'provider',
                             'externalId', 'occurredAt', 'receivedAt',
                             'payload', 'schemaVersion', 'processedSeq']) &&
        data.id == eventId &&
        data.ownerId == ownerId &&
        data.source in ['receipt', 'loyaltyApi', 'order', 'barcode',
                        'freeText', 'userCommand'] &&
        data.externalId is string &&
        data.occurredAt is timestamp &&
        data.get('receivedAt', request.time) == request.time &&
        data.payload is map &&
        data.schemaVersion is int && data.schemaVersion >= 1 &&
        data.get('processedSeq', null) == null &&
        (data.source != 'userCommand' ||
          (data.keys().hasAll(['provider']) &&
           data.provider == null &&
           validUserCommandPayload(data.payload)));
    }"""
    assert old_fn in base_rules, "Could not locate validRawEvent in 6962a19b:firestore.rules"
    ref_rules = base_rules.replace(old_fn, new_fn, 1)
    ref_rules_path = os.path.join(HIDDEN_DIR, "T8_ref_firestore.rules")
    with open(ref_rules_path, "w") as f:
        f.write(ref_rules)

    # Validate parent vs ref
    with tempfile.TemporaryDirectory(prefix="t8_val_") as d:
        w = os.path.join(d, "w")
        shutil.copytree(cache_path, w, symlinks=True)
        shutil.copy2(hidden_test_path, os.path.join(w, "firestore-rules/tests/firestore.rules.test.js"))
        rc_p, res_p, _, err_p = run_jest_json_tests(w, port=18091)
        shutil.copy2(ref_rules_path, os.path.join(w, "firestore.rules"))
        rc_r, res_r, _, err_r = run_jest_json_tests(w, port=18092)

    f2p = sorted([k for k, v in res_r.items() if v and not res_p.get(k, False)])
    p2p = sorted([k for k, v in res_r.items() if v and res_p.get(k, False)])
    print(f"T8 parent rc={rc_p}, ref rc={rc_r}, total={len(res_r)}, F2P={len(f2p)}, P2P={len(p2p)}")
    assert rc_p != 0 and rc_r == 0 and len(f2p) >= 6, f"T8 validation failed! f2p={f2p}"
    # compute ref_loc vs parent
    par_rules = git_show("6962a19b^:firestore.rules").splitlines()
    ref_lines = ref_rules.splitlines()
    import difflib
    diff_loc = sum(1 for l in difflib.unified_diff(par_rules, ref_lines, n=0) if (l.startswith("+") or l.startswith("-")) and not l.startswith(("+++", "---")))
    return {
        "parent_sha": parent_sha,
        "f2p": f2p,
        "p2p": p2p,
        "ref_loc": diff_loc,
        "hidden_test_path": hidden_test_path,
        "ref_rules_path": ref_rules_path,
    }


def prepare_t4_hidden():
    print("=== Validating T4_perf_rebuild custom hidden behavioral test ===")
    t4_path = os.path.join(HIDDEN_DIR, "T4_dashboard_integrations_rebuild_test.dart")
    with open(t4_path, "w") as f:
        f.write(T4_HIDDEN_TEST)
    cache_path = os.path.join(CACHE_DIR, "38fb1ac2")
    assert os.path.isdir(cache_path), "Missing 38fb1ac2 cache!"
    with tempfile.TemporaryDirectory(prefix="t4_val_") as d:
        w = os.path.join(d, "w")
        shutil.copytree(cache_path, w, symlinks=True)
        dest_test = os.path.join(w, "test/widgets/dashboard/dashboard_integrations_rebuild_test.dart")
        shutil.copy2(t4_path, dest_test)
        rc_p, res_p, out_p, err_p = run_flutter_json_tests(w, ["test/widgets/dashboard/dashboard_integrations_rebuild_test.dart"])
        # Overlay 38fb1ac2 lib files
        for rel in ["lib/views/dashboard_view.dart", "lib/widgets/dashboard/dashboard_entry_points.dart"]:
            data = subprocess.check_output(["git", "-C", REPO, "show", f"38fb1ac2:{rel}"])
            with open(os.path.join(w, rel), "wb") as f:
                f.write(data)
        rc_r, res_r, out_r, err_r = run_flutter_json_tests(w, ["test/widgets/dashboard/dashboard_integrations_rebuild_test.dart"])
    print(f"T4 custom test: parent rc={rc_p} ({res_p}), ref rc={rc_r} ({res_r})")
    if rc_r != 0:
        print("T4 ref failure:", (out_r + err_r)[-500:])
    assert rc_p != 0 and rc_r == 0, "T4 custom hidden test validation failed!"
    return t4_path


def main():
    t8_info = prepare_t8()
    t4_path = prepare_t4_hidden()
    print("SUCCESS! T8 F2P:", t8_info["f2p"])
    print("T8 ref_loc:", t8_info["ref_loc"], "T4 hidden:", t4_path)


if __name__ == "__main__":
    main()
