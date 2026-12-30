import 'dart:convert';
import 'dart:io';

import 'package:clock/clock.dart';
import 'package:foodsavr_cli/foodsavr_cli.dart';
import 'package:test/test.dart';

void main() {
  final fixedClock = Clock.fixed(DateTime.utc(2026, 4, 15, 10, 0));

  Future<({int code, String out, String err})> runCli(
    List<String> args, {
    bool isTty = false,
    List<String> inputLines = const [],
  }) async {
    final io = BufferedCliIo(isTty: isTty, inputLines: inputLines);
    final ctx = FoodSavrCliContext(io: io, clock: fixedClock);
    final runner = FoodSavrCliRunner(context: ctx);
    final code = await runner.run(args);
    return (code: code, out: io.stdoutText, err: io.stderrText);
  }

  test(
    'non-TTY empty invocation prints usage and exits 0 without blocking',
    () async {
      final res = await runCli(const [], isTty: false);
      expect(res.code, CliExitCode.ok);
      expect(res.out, contains('inventory'));
      expect(res.out, contains('shopping'));
      expect(res.err, isEmpty);
    },
  );

  test(
    'seeded --memory --json status, inventory, insights, suggestions, and history work',
    () async {
      final status = await runCli(['--memory', '--seed', '--json', 'status']);
      expect(status.code, CliExitCode.ok);
      final statusJson = jsonDecode(status.out) as Map<String, dynamic>;
      expect(statusJson['inStockEntryCount'], 5);
      expect(statusJson['expiredCount'], 1);
      expect(statusJson['expiringSoonCount'], 2);
      expect(statusJson['uncheckedShoppingCount'], 3);
      expect(statusJson['catalogCount'], 7);

      final expiring = await runCli([
        '--memory',
        '--seed',
        '--json',
        'insights',
        'expiring',
        '--days',
        '7',
      ]);
      expect(expiring.code, CliExitCode.ok);
      final expJson = jsonDecode(expiring.out) as Map<String, dynamic>;
      expect((expJson['expired'] as List), hasLength(1));
      expect((expJson['expiringSoon'] as List), hasLength(2));

      final suggestions = await runCli([
        '--memory',
        '--seed',
        '--json',
        'suggestions',
        'shopping',
      ]);
      expect(suggestions.code, CliExitCode.ok);
      final sugJson = jsonDecode(suggestions.out) as Map<String, dynamic>;
      expect(sugJson['count'], greaterThan(0));

      final shelfLife = await runCli([
        '--memory',
        '--seed',
        '--json',
        'suggestions',
        'shelf-life',
        'milk-whole',
      ]);
      expect(shelfLife.code, CliExitCode.ok);
      final shelfJson = jsonDecode(shelfLife.out) as Map<String, dynamic>;
      expect(shelfJson['medianDays'], greaterThan(0));

      final lookup = await runCli([
        '--memory',
        '--seed',
        '--json',
        'catalog',
        'lookup',
        '7038010009457',
      ]);
      expect(lookup.code, CliExitCode.ok);
      final lookupJson = jsonDecode(lookup.out) as Map<String, dynamic>;
      expect(lookupJson['found'], isTrue);
      expect((lookupJson['entry'] as Map)['name'], 'Whole Milk');

      final history = await runCli([
        '--memory',
        '--seed',
        '--json',
        'history',
        'list',
        '--limit',
        '5',
      ]);
      expect(history.code, CliExitCode.ok);
      final histJson = jsonDecode(history.out) as Map<String, dynamic>;
      expect(histJson['count'], 5);
    },
  );

  test(
    'persistent --store workflow across inventory, catalog, intake, and shopping',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'foodsavr_cli_test_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final store = '${tempDir.path}/workspace.json';

      // 1. Add a catalog item.
      final catAdd = await runCli([
        '--store',
        store,
        '--json',
        'catalog',
        'add',
        'Oat Milk',
        '--id',
        'oat-milk',
        '--barcode',
        '1234567890123',
        '--category',
        'dairy',
        '--shelf-life',
        '10',
        '--unit',
        'L',
      ]);
      expect(catAdd.code, CliExitCode.ok);

      // 2. Dry-run intake parse, then commit via intake ingest.
      final parsed = await runCli([
        '--store',
        store,
        '--json',
        'intake',
        'parse',
        '2x Oat Milk',
      ]);
      expect(parsed.code, CliExitCode.ok);
      final parsedJson = jsonDecode(parsed.out) as Map<String, dynamic>;
      expect((parsedJson['match'] as Map)['productId'], 'oat-milk');

      final ingested = await runCli([
        '--store',
        store,
        '--json',
        'intake',
        'ingest',
        '2x Oat Milk',
        '--commit',
        '--location',
        'fridge',
      ]);
      expect(ingested.code, CliExitCode.ok);
      final ingestedJson = jsonDecode(ingested.out) as Map<String, dynamic>;
      expect(ingestedJson['committed'], isTrue);
      final entryId = (ingestedJson['entry'] as Map)['id'] as String;

      // 3. Consume 1, move to pantry-shelf, update expiry.
      final consume = await runCli([
        '--store',
        store,
        '--json',
        'inventory',
        'consume',
        entryId,
        '--qty',
        '1',
      ]);
      expect(consume.code, CliExitCode.ok);
      expect(((jsonDecode(consume.out) as Map)['entry'] as Map)['quantity'], 1);

      final move = await runCli([
        '--store',
        store,
        '--json',
        'inventory',
        'move',
        entryId,
        '--location',
        'cellar',
      ]);
      expect(move.code, CliExitCode.ok);
      expect((jsonDecode(move.out) as Map)['locationId'], 'cellar');

      final expiry = await runCli([
        '--store',
        store,
        '--json',
        'inventory',
        'expiry',
        entryId,
        '--date',
        '2026-04-30',
      ]);
      expect(expiry.code, CliExitCode.ok);
      final expBody = jsonDecode(expiry.out) as Map<String, dynamic>;
      expect(expBody['expiryDate'], '2026-04-30');
      expect(expBody['estimated'], isFalse);

      // 4. Pause inventory, add & buy a shopping item (queued), resume & replay.
      final pause = await runCli([
        '--store',
        store,
        '--json',
        'domain',
        'pause',
        'inventory',
      ]);
      expect(pause.code, CliExitCode.ok);

      // Direct inventory write while paused returns exit code 4 (conflict).
      final blockedAdd = await runCli([
        '--store',
        store,
        '--json',
        'inventory',
        'add',
        'Blocked Apples',
      ]);
      expect(blockedAdd.code, CliExitCode.conflict);
      final blockedJson = jsonDecode(blockedAdd.out) as Map<String, dynamic>;
      expect(blockedJson['ok'], isFalse);
      expect((blockedJson['error'] as Map)['code'], 'domain_paused');

      final shopAdd = await runCli([
        '--store',
        store,
        '--json',
        'shopping',
        'add',
        'Apples',
        '--qty',
        '4',
      ]);
      expect(shopAdd.code, CliExitCode.ok);
      final shopEntryId = (jsonDecode(shopAdd.out) as Map)['id'] as String;

      final buyQueued = await runCli([
        '--store',
        store,
        '--json',
        'shopping',
        'buy',
        shopEntryId,
      ]);
      expect(buyQueued.code, CliExitCode.ok);
      expect((jsonDecode(buyQueued.out) as Map)['queued'], isTrue);

      final resume = await runCli([
        '--store',
        store,
        '--json',
        'domain',
        'resume',
        'inventory',
      ]);
      expect(resume.code, CliExitCode.ok);

      final replay = await runCli([
        '--store',
        store,
        '--json',
        'shopping',
        'replay-pending',
      ]);
      expect(replay.code, CliExitCode.ok);
      expect((jsonDecode(replay.out) as Map)['replayed'], 1);

      final invList = await runCli([
        '--store',
        store,
        '--json',
        'inventory',
        'list',
      ]);
      expect(invList.code, CliExitCode.ok);
      final invEntries = (jsonDecode(invList.out) as Map)['entries'] as List;
      expect(
        invEntries.map((e) => (e as Map)['product']['name']),
        contains('Apples'),
      );
    },
  );

  test('deterministic exit codes for usage and not-found errors', () async {
    final badCmd = await runCli(['--memory', '--json', 'nope-unknown']);
    expect(badCmd.code, CliExitCode.usage);
    final badCmdJson = jsonDecode(badCmd.out) as Map<String, dynamic>;
    expect(badCmdJson['ok'], isFalse);
    expect((badCmdJson['error'] as Map)['code'], 'usage');

    final missing = await runCli([
      '--memory',
      '--json',
      'inventory',
      'get',
      'does-not-exist',
    ]);
    expect(missing.code, CliExitCode.notFound);
    final missingJson = jsonDecode(missing.out) as Map<String, dynamic>;
    expect(missingJson['ok'], isFalse);
    expect((missingJson['error'] as Map)['code'], 'not_found');

    final badDate = await runCli([
      '--memory',
      '--json',
      'inventory',
      'add',
      'Milk',
      '--expiry',
      'not-a-date',
    ]);
    expect(badDate.code, CliExitCode.usage);
  });

  test('catalog search and global candidate review workflow', () async {
    final tempDir = await Directory.systemTemp.createTemp('foodsavr_cli_cat_');
    addTearDown(() => tempDir.delete(recursive: true));
    final store = '${tempDir.path}/catalog_workflow.json';
    await runCli(['--store', store, 'seed']);

    final searchAll = await runCli([
      '--store',
      store,
      '--json',
      'catalog',
      'search',
      'milk',
    ]);
    expect(searchAll.code, CliExitCode.ok);
    final searchJson = jsonDecode(searchAll.out) as Map<String, dynamic>;
    final scopes = (searchJson['results'] as List)
        .map((r) => (r as Map)['scope'] as String)
        .toSet();
    expect(scopes, containsAll(['personal', 'shared']));

    final suggest = await runCli([
      '--store',
      store,
      '--json',
      'catalog',
      'suggest',
      'Oat Barista',
      '--barcode',
      '7394376616501',
      '--brand',
      'Oatly',
      '--category',
      'dairy',
    ]);
    expect(suggest.code, CliExitCode.ok);
    final suggestJson = jsonDecode(suggest.out) as Map<String, dynamic>;
    expect(suggestJson['outcome'], 'pending_review');
    final candidateId = (suggestJson['candidate'] as Map)['id'] as String;

    final queue = await runCli([
      '--store',
      store,
      '--json',
      'catalog',
      'queue',
    ]);
    expect(queue.code, CliExitCode.ok);
    expect((jsonDecode(queue.out) as Map)['count'], 1);

    final approve = await runCli([
      '--store',
      store,
      '--json',
      'catalog',
      'review',
      candidateId,
      '--approve',
    ]);
    expect(approve.code, CliExitCode.ok);
    expect((jsonDecode(approve.out) as Map)['outcome'], 'approved');

    final searchGlobal = await runCli([
      '--store',
      store,
      '--json',
      'catalog',
      'search',
      'Oatly',
      '--scope',
      'global',
    ]);
    expect(searchGlobal.code, CliExitCode.ok);
    expect((jsonDecode(searchGlobal.out) as Map)['count'], 1);

    // Duplicate barcode in global registry is rejected with conflict code.
    final dup = await runCli([
      '--store',
      store,
      '--json',
      'catalog',
      'suggest',
      'Oat Barista Dup',
      '--barcode',
      '7394376616501',
    ]);
    expect(dup.code, CliExitCode.conflict);
  });

  test('shared-catalog list, get, upsert, and validation exit codes', () async {
    final tempDir = await Directory.systemTemp.createTemp('foodsavr_cli_sc_');
    addTearDown(() => tempDir.delete(recursive: true));
    final store = '${tempDir.path}/shared_catalog.json';
    await runCli(['--store', store, 'seed']);

    final listBefore = await runCli([
      '--store',
      store,
      '--json',
      'shared-catalog',
      'list',
    ]);
    expect(listBefore.code, CliExitCode.ok);
    expect((jsonDecode(listBefore.out) as Map)['count'], 3);

    final upsert1 = await runCli([
      '--store',
      store,
      '--json',
      'shared-catalog',
      'upsert',
      '7040513001234',
      '--name',
      'Free-Range Eggs',
      '--brand',
      'Prior',
      '--net-content',
      '12',
      '--unit',
      'pcs',
      '--source',
      'cli-test',
      '--confidence',
      '0.95',
      '--op-id',
      'op:eggs:1',
    ]);
    expect(upsert1.code, CliExitCode.ok);
    final upsertJson = jsonDecode(upsert1.out) as Map<String, dynamic>;
    expect(upsertJson['created'], isTrue);

    final fetched = await runCli([
      '--store',
      store,
      '--json',
      'shared-catalog',
      'get',
      '7040513001234',
    ]);
    expect(fetched.code, CliExitCode.ok);
    final fetchedJson = jsonDecode(fetched.out) as Map<String, dynamic>;
    expect(fetchedJson['name'], 'Free-Range Eggs');
    expect((fetchedJson['provenance'] as Map)['sourceId'], 'cli-test');

    final badGtin = await runCli([
      '--store',
      store,
      '--json',
      'shared-catalog',
      'get',
      'not-a-gtin',
    ]);
    expect(badGtin.code, CliExitCode.usage);

    final missingGtin = await runCli([
      '--store',
      store,
      '--json',
      'shared-catalog',
      'get',
      '12345678',
    ]);
    expect(missingGtin.code, CliExitCode.notFound);
  });

  test(
    'export and erase portability commands enforce safety and isolate owners',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'foodsavr_cli_port_',
      );
      addTearDown(() => tempDir.delete(recursive: true));
      final store = '${tempDir.path}/portability.json';
      final exportFile = '${tempDir.path}/owner_export.json';
      await runCli(['--store', store, 'seed']);

      // Add an item for a second owner so we verify owner-scoped erasure.
      await runCli([
        '--store',
        store,
        '--owner',
        'other-owner',
        'inventory',
        'add',
        'Rolled Oats',
        '--qty',
        '3',
      ]);

      final exportedJson = await runCli(['--store', store, '--json', 'export']);
      expect(exportedJson.code, CliExitCode.ok);
      final exportPayload =
          jsonDecode(exportedJson.out) as Map<String, dynamic>;
      final sections = exportPayload['sections'] as Map<String, dynamic>;
      expect(
        sections.keys,
        containsAll(['catalog', 'inventory', 'shopping_lists', 'history']),
      );

      final exportedToFile = await runCli([
        '--store',
        store,
        'export',
        '--domain',
        'inventory',
        '--out',
        exportFile,
      ]);
      expect(exportedToFile.code, CliExitCode.ok);
      final filePayload =
          jsonDecode(await File(exportFile).readAsString())
              as Map<String, dynamic>;
      expect((filePayload['sections'] as Map).keys, ['inventory']);

      final badDomain = await runCli([
        '--store',
        store,
        '--json',
        'export',
        '--domain',
        'nonexistent',
      ]);
      expect(badDomain.code, CliExitCode.usage);

      // Erase without --yes must fail safely.
      final refuseErase = await runCli(['--store', store, '--json', 'erase']);
      expect(refuseErase.code, CliExitCode.usage);

      // Erase with --yes clears default owner only.
      final erased = await runCli([
        '--store',
        store,
        '--json',
        'erase',
        '--yes',
      ]);
      expect(erased.code, CliExitCode.ok);
      expect((jsonDecode(erased.out) as Map)['erased'], isTrue);

      final invAfter = await runCli([
        '--store',
        store,
        '--json',
        'inventory',
        'list',
      ]);
      expect((jsonDecode(invAfter.out) as Map)['count'], 0);

      final otherInv = await runCli([
        '--store',
        store,
        '--owner',
        'other-owner',
        '--json',
        'inventory',
        'list',
      ]);
      expect((jsonDecode(otherInv.out) as Map)['count'], 1);
    },
  );
}
