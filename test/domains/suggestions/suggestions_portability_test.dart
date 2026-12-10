import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/domains/suggestions/src/suggestions_portability.dart';

import 'helpers.dart';

void main() {
  test('exports one owner cached snapshot and none of another', () async {
    final h = SuggestionsHarness();
    // Owner A: milk depleted and a learned shelf life.
    await h.rawHistory.record(
      stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 10)), [
        line(milk, 2),
      ]),
    );
    await h.rawHistory.record(
      stockConsumed('c-milk', ownerA, now.subtract(const Duration(days: 5)), [
        line(milk, 2),
      ]),
    );
    // Owner B: bread depleted.
    await h.rawHistory.record(
      stockAdded('a-bread', ownerB, now.subtract(const Duration(days: 10)), [
        line(bread, 1),
      ]),
    );
    await h.rawHistory.record(
      stockConsumed('c-bread', ownerB, now.subtract(const Duration(days: 5)), [
        line(bread, 1),
      ]),
    );
    await h.api.getShoppingSuggestions(ownerA);
    await h.api.getShoppingSuggestions(ownerB);
    await h.api.getLearnedShelfLife(ownerA, milkId);

    final contributor = SuggestionsExportContributor(h.store);

    final sectionA = await contributor.export(ownerA);
    expect(sectionA.domain, 'suggestions');
    final encodedA = jsonEncode(sectionA.data);
    expect(encodedA, contains('p-milk'));
    expect(encodedA, isNot(contains('p-bread')));
    final suggestionsA = sectionA.data['shoppingSuggestions'];
    expect(suggestionsA, isA<Map<String, dynamic>>());
    expect(
      (suggestionsA as Map<String, dynamic>)['suggestions'],
      isA<List<dynamic>>().having((l) => l.length, 'length', 1),
    );
    final shelfLivesA = sectionA.data['shelfLives'];
    expect(
      (shelfLivesA as Map<String, dynamic>)['shelfLives'],
      isA<Map<String, dynamic>>().having((m) => m.keys, 'keys', ['p-milk']),
    );

    final sectionB = await contributor.export(ownerB);
    final encodedB = jsonEncode(sectionB.data);
    expect(encodedB, contains('p-bread'));
    expect(encodedB, isNot(contains('p-milk')));
    // Owner B never built a shelf-life cache, so theirs exports as absent.
    expect(sectionB.data['shelfLives'], isNull);
  });

  test('an owner with no cache exports an empty snapshot', () async {
    final h = SuggestionsHarness();
    final contributor = SuggestionsExportContributor(h.store);

    final section = await contributor.export(ownerA);

    expect(section.domain, 'suggestions');
    expect(section.data['shoppingSuggestions'], isNull);
    expect(section.data['shelfLives'], isNull);
  });

  test('erase clears one owner, repeats safely, and keeps the other', () async {
    final h = SuggestionsHarness();
    await h.rawHistory.record(
      stockAdded('a-milk', ownerA, now.subtract(const Duration(days: 10)), [
        line(milk, 1),
      ]),
    );
    await h.rawHistory.record(
      stockConsumed('c-milk', ownerA, now.subtract(const Duration(days: 5)), [
        line(milk, 1),
      ]),
    );
    await h.rawHistory.record(
      stockAdded('a-bread', ownerB, now.subtract(const Duration(days: 10)), [
        line(bread, 1),
      ]),
    );
    await h.rawHistory.record(
      stockConsumed('c-bread', ownerB, now.subtract(const Duration(days: 5)), [
        line(bread, 1),
      ]),
    );
    await h.api.getShoppingSuggestions(ownerA);
    await h.api.getShoppingSuggestions(ownerB);
    final contributor = SuggestionsExportContributor(h.store);
    final handler = SuggestionsErasureHandler(h.store);

    await handler.erase(ownerA);
    // Erasure must be safe to repeat: a rerun reports success on nothing.
    await handler.erase(ownerA);

    final afterEraseA = await contributor.export(ownerA);
    expect(afterEraseA.data['shoppingSuggestions'], isNull);
    expect(await h.store.keysWithPrefix('owner:owner-a:suggestions:'), isEmpty);

    final afterEraseB = await contributor.export(ownerB);
    expect(jsonEncode(afterEraseB.data), contains('p-bread'));
    expect(
      await h.store.keysWithPrefix('owner:owner-b:suggestions:'),
      isNotEmpty,
    );

    // An erased cache is replaceable: the next read rebuilds it.
    final rebuilt = await h.api.getShoppingSuggestions(ownerA);
    expect(rebuilt.map((s) => s.product.productId.value), ['p-milk']);
  });
}
