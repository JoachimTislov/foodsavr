import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/domain_event.dart';
import 'package:foodsavr/contracts/ids.dart';
import 'package:foodsavr/domains/intake/api.dart';
import 'package:foodsavr/domains/intake/src/external_intake_sync.dart';
import 'package:foodsavr/domains/intake/src/session_intake_api.dart';
import 'package:foodsavr/domains/inventory/testing.dart';
import 'package:foodsavr/platform/events/domain_event_bus.dart';

const owner = OwnerId('owner-1');
final purchasedAt = DateTime.utc(2026, 12, 9, 10);

ExternalPurchaseTransaction _tx(
  String externalId, {
  String chain = 'Rema 1000',
  List<ExternalPurchaseLine> lines = const [],
}) => ExternalPurchaseTransaction(
  externalId: externalId,
  chain: chain,
  purchasedAt: purchasedAt,
  lines: lines,
);

/// A source that answers with [pages] in order, repeating the last page, and
/// records every listing it was asked for.
class _FakeSource implements ExternalPurchaseSource {
  _FakeSource(
    this.id,
    this.displayName, {
    this.pages = const [],
    this.connected = true,
    this.supportsHistory = true,
    this.failure,
  });

  @override
  final String id;

  @override
  final String displayName;

  final List<ExternalPurchasePage> pages;
  final bool connected;
  final bool supportsHistory;
  final Object? failure;

  final List<String?> sinceRequests = [];

  @override
  bool get supportsPurchaseHistory => supportsHistory;

  @override
  Future<ExternalPurchasePage> listTransactions({String? since}) async {
    sinceRequests.add(since);
    if (failure != null) {
      throw failure!;
    }
    if (!connected) {
      throw ExternalSourceNotConnectedException(id);
    }
    return pages.isEmpty
        ? const ExternalPurchasePage([])
        : pages[(sinceRequests.length - 1).clamp(0, pages.length - 1)];
  }
}

class _Recorder implements DomainEventSubscriber {
  final events = <DomainEvent>[];

  @override
  String get name => 'recorder';

  @override
  void onEvent(DomainEvent event) {
    events.add(event);
  }
}

void main() {
  group('ExternalSourceRegistry', () {
    test('sorts the sources alphabetically and rejects a duplicate id', () {
      final zeta = _FakeSource('zeta', 'Zeta Store');
      final alpha = _FakeSource('alpha', 'Alpha Market');
      final registry = ExternalSourceRegistry([zeta, alpha]);

      expect(registry.sources.map((s) => s.id), ['alpha', 'zeta']);
      expect(registry.byId('alpha'), same(alpha));
      expect(registry.byId('missing'), isNull);

      expect(
        () => ExternalSourceRegistry([
          _FakeSource('dup', 'One'),
          _FakeSource('dup', 'Two'),
        ]),
        throwsArgumentError,
      );
    });

    test('withPurchaseHistory lists only the sources that can list', () {
      final registry = ExternalSourceRegistry([
        _FakeSource('a', 'A', supportsHistory: true),
        _FakeSource('b', 'B', supportsHistory: false),
      ]);

      expect(registry.withPurchaseHistory.map((s) => s.id), ['a']);
    });
  });

  group('SessionExternalIntakeSync', () {
    test(
      'reviews and applies every listed transaction through IntakeApi',
      () async {
        final inventory = FakeInventoryApi();
        final intake = SessionIntakeApi(inventory);
        final recorder = _Recorder();
        final bus = InMemoryDomainEventBus(subscribers: [recorder]);
        final source = _FakeSource(
          'rema',
          'Rema 1000',
          pages: [
            ExternalPurchasePage([
              _tx(
                'tx-1',
                lines: [
                  const ExternalPurchaseLine(
                    externalId: 'p-1',
                    name: '2 STK TINE HELMELK',
                    quantity: 2,
                    barcode: '7038010000737',
                    price: 21.5,
                    currency: 'NOK',
                  ),
                ],
              ),
              _tx(
                'tx-2',
                lines: [
                  const ExternalPurchaseLine(
                    externalId: 'p-2',
                    name: 'GROVBRØD',
                    quantity: 1,
                  ),
                ],
              ),
            ]),
          ],
        );
        final intakeSync = SessionExternalIntakeSync(
          ExternalSourceRegistry([source]),
          intake,
          eventBus: bus,
        );

        final result = await intakeSync.sync(owner, apply: true);

        // One review per transaction, one applied stock effect each; the
        // only writes are those inventory effects, and the source payload
        // itself went nowhere.
        expect(result.reviews.map((r) => r.submission.externalId), [
          'tx-1',
          'tx-2',
        ]);
        expect(result.applied, hasLength(2));
        expect(inventory.appliedCommands, hasLength(2));
        expect(inventory.stockOf(const ProductId('p-1')), 2);
        expect(inventory.stockOf(const ProductId('p-2')), 1);
        // Line names are normalized by `core`.
        expect(result.reviews.first.items.single.product.name, 'tine helmelk');
        // What was observed reached the bus in the normalized shape, under
        // a deterministic observation id per transaction.
        expect(recorder.events, hasLength(2));
        final event = recorder.events.first;
        expect(event.type, 'purchase.recorded');
        expect(event.eventId, 'purchase:rema:tx-1');
        expect(event.ownerId, owner);
        final observation = (event as PurchaseRecorded).observation;
        expect(observation.observationId, 'purchase:rema:tx-1');
        expect(observation.store, 'Rema 1000');
        expect(observation.items.single.product.name, 'tine helmelk');
        expect(observation.items.single.quantity, 2);
        expect(observation.items.single.unitPrice, 21.5);
        expect(observation.items.single.currency, 'NOK');
      },
    );

    test('a replay of the same listing applies once: the deterministic '
        'operation id is a duplicate', () async {
      final inventory = FakeInventoryApi();
      final intake = SessionIntakeApi(inventory);
      final source = _FakeSource(
        'rema',
        'Rema 1000',
        pages: [
          ExternalPurchasePage([
            _tx(
              'tx-1',
              lines: [
                const ExternalPurchaseLine(
                  externalId: 'p-1',
                  name: 'TINE HELMELK',
                  quantity: 2,
                ),
              ],
            ),
          ]),
        ],
      );
      final intakeSync = SessionExternalIntakeSync(
        ExternalSourceRegistry([source]),
        intake,
      );

      await intakeSync.sync(owner, apply: true);
      final replay = await intakeSync.sync(owner, apply: true);

      // The same (source, externalId) derives the same operation id, so
      // the replay reports a duplicate and adds no stock.
      expect(replay.applied.single.outcome.duplicate, isTrue);
      expect(inventory.appliedCommands, hasLength(1));
      expect(inventory.stockOf(const ProductId('p-1')), 2);
    });

    test('follows the cursors and stops on a repeated cursor', () async {
      final intake = SessionIntakeApi(FakeInventoryApi());
      final source = _FakeSource(
        'rema',
        'Rema 1000',
        pages: [
          ExternalPurchasePage([
            _tx(
              'tx-1',
              lines: [
                const ExternalPurchaseLine(externalId: 'p-1', name: 'Melk'),
              ],
            ),
          ], nextCursor: 'c1'),
          // A source that keeps handing back its latest cursor: read once.
          ExternalPurchasePage([
            _tx(
              'tx-2',
              lines: [
                const ExternalPurchaseLine(externalId: 'p-2', name: 'Brød'),
              ],
            ),
          ], nextCursor: 'c1'),
        ],
      );
      final intakeSync = SessionExternalIntakeSync(
        ExternalSourceRegistry([source]),
        intake,
      );

      final result = await intakeSync.sync(owner);

      expect(result.reviews.map((r) => r.submission.externalId), [
        'tx-1',
        'tx-2',
      ]);
      expect(source.sinceRequests, [null, 'c1']);
    });

    test('an empty page ends the cursor loop', () async {
      final intake = SessionIntakeApi(FakeInventoryApi());
      final source = _FakeSource(
        'rema',
        'Rema 1000',
        pages: [
          ExternalPurchasePage([], nextCursor: 'c1'),
          ExternalPurchasePage([
            _tx(
              'tx-9',
              lines: [
                const ExternalPurchaseLine(externalId: 'p-9', name: 'Melk'),
              ],
            ),
          ]),
        ],
      );
      final intakeSync = SessionExternalIntakeSync(
        ExternalSourceRegistry([source]),
        intake,
      );

      final result = await intakeSync.sync(owner);

      expect(result.reviews, isEmpty);
      expect(source.sinceRequests, [null]);
    });

    test(
      'an unconnected source is skipped and a failing one stops nobody',
      () async {
        final intake = SessionIntakeApi(FakeInventoryApi());
        final working = _FakeSource(
          'rema',
          'Rema 1000',
          pages: [
            ExternalPurchasePage([
              _tx(
                'tx-1',
                lines: [
                  const ExternalPurchaseLine(externalId: 'p-1', name: 'Melk'),
                ],
              ),
            ]),
          ],
        );
        final unconnected = _FakeSource('coop', 'Coop', connected: false);
        final failing = _FakeSource(
          'trumf',
          'Trumf',
          failure: StateError('source down'),
        );
        final intakeSync = SessionExternalIntakeSync(
          ExternalSourceRegistry([failing, unconnected, working]),
          intake,
        );

        final result = await intakeSync.sync(owner, apply: true);

        expect(result.reviews.map((r) => r.submission.externalId), ['tx-1']);
        expect(result.skippedSources, ['coop']);
        expect(result.failedSources, ['trumf']);
      },
    );
  });
}
