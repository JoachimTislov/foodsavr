import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/loyalty_code.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/clients/integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/source_adapter.dart';
import 'package:foodsavr/features/third_party_integration/services/bff_loyalty_code_provider.dart';
import 'package:foodsavr/interfaces/i_auth_service.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:logger/logger.dart';
import 'package:mocktail/mocktail.dart';

class _MockAuthService extends Mock implements IAuthService {}

void main() {
  final logger = Logger(level: Level.off);
  late _MockAuthService authService;

  setUp(() {
    authService = _MockAuthService();
  });

  IntegrationBffClient createClient({
    required Future<http.Response> Function(http.Request) handler,
    String? baseUrl = 'https://bff.example.com/',
    String? idToken = 'firebase-jwt-token',
    Duration timeout = const Duration(seconds: 5),
  }) => IntegrationBffClient(
    authService,
    MockClient(handler),
    logger,
    resolveBaseUrl: () => baseUrl,
    getIdToken: () async => idToken,
    timeout: timeout,
  );

  Matcher throwsSourceError(SourceErrorKind kind) => throwsA(
    isA<SourceException>().having((error) => error.kind, 'kind', kind),
  );

  group('URL resolution and configuration', () {
    test('normalizes trailing slashes and preserves base path', () {
      final client = createClient(
        baseUrl: 'https://bff.example.com/proxy///',
        handler: (_) async => http.Response('{}', 200),
      );

      expect(client.isConfigured, isTrue);
      expect(client.baseUri.toString(), 'https://bff.example.com/proxy');
    });

    test('allows loopback http when injected and rejects public http', () {
      final local = createClient(
        baseUrl: 'http://127.0.0.1:8080/',
        handler: (_) async => http.Response('{}', 200),
      );
      expect(local.isConfigured, isTrue);
      expect(local.baseUri.toString(), 'http://127.0.0.1:8080');

      final insecurePublic = createClient(
        baseUrl: 'http://bff.example.com',
        handler: (_) async => http.Response('{}', 200),
      );
      expect(insecurePublic.isConfigured, isFalse);
      expect(insecurePublic.baseUri, isNull);
    });

    test('unconfigured client degrades gracefully and never crashes', () async {
      final client = createClient(
        baseUrl: null,
        handler: (_) async => fail('must not make network calls'),
      );

      expect(client.isConfigured, isFalse);
      expect(client.baseUri, isNull);
      expect(await client.lookupProductEnrichment('7038010001234'), isNull);
      expect(await client.listConnections(), isEmpty);
      expect((await client.fetchCapabilities()).stores, isEmpty);

      final status = await client.getConnectionStatus('chain-alpha');
      expect(status.sourceId, 'chain-alpha');
      expect(status.state, BffConnectionState.unavailable);

      await expectLater(
        client.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.unavailable),
      );
      await expectLater(
        client.listTransactions('chain-alpha'),
        throwsSourceError(SourceErrorKind.unavailable),
      );
      await expectLater(
        client.handoffTokens(
          sourceId: 'chain-alpha',
          accessToken: 'at',
          refreshToken: 'rt',
          consentVersion: 'v1',
        ),
        throwsSourceError(SourceErrorKind.unavailable),
      );
      await expectLater(
        client.disconnect('chain-alpha'),
        throwsSourceError(SourceErrorKind.unavailable),
      );
    });

    test('missing Firebase auth token throws notConnected or returns null for '
        'enrichment', () async {
      final client = createClient(
        idToken: null,
        handler: (_) async => fail('must not make network calls'),
      );

      expect(await client.lookupProductEnrichment('7038010001234'), isNull);

      await expectLater(
        client.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );
      await expectLater(
        client.listTransactions('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );
      await expectLater(
        client.getConnectionStatus('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );
      await expectLater(
        client.listConnections(),
        throwsSourceError(SourceErrorKind.notConnected),
      );
      await expectLater(
        client.fetchCapabilities(),
        throwsSourceError(SourceErrorKind.notConnected),
      );
      await expectLater(
        client.handoffTokens(
          sourceId: 'chain-alpha',
          accessToken: 'at',
          refreshToken: 'rt',
          consentVersion: 'v1',
        ),
        throwsSourceError(SourceErrorKind.notConnected),
      );
      await expectLater(
        client.disconnect('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );
    });
  });

  group('Loyalty codes', () {
    test('fetches static EAN-13 loyalty code with wallet passes', () async {
      late http.Request sent;
      final client = createClient(
        baseUrl: 'https://bff.example.com/',
        handler: (request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'sourceId': 'chain-alpha',
              'chainName': 'Chain Alpha',
              'format': 'ean13',
              'value': '2901234567892',
              'mode': 'staticOffline',
              'memberLabel': 'Member 1001',
              'walletPasses': [
                {
                  'platform': 'googleWallet',
                  'url': 'https://wallet.example.com/google/1',
                  'label': 'Add to Google Wallet',
                },
                {
                  'platform': 'appleWallet',
                  'url': 'https://wallet.example.com/apple/1',
                },
              ],
            }),
            200,
          );
        },
      );

      final payload = await client.fetchLoyaltyCode('chain-alpha');

      expect(sent.method, 'GET');
      expect(
        sent.url.toString(),
        'https://bff.example.com/v1/integrations/chain-alpha/loyalty-code',
      );
      expect(sent.headers['Authorization'], 'Bearer firebase-jwt-token');
      expect(sent.headers['Accept'], 'application/json');

      expect(payload.sourceId, 'chain-alpha');
      expect(payload.chainName, 'Chain Alpha');
      expect(payload.format, LoyaltyCodeFormat.ean13);
      expect(payload.value, '2901234567892');
      expect(payload.mode, LoyaltyCodeMode.staticOffline);
      expect(payload.isStatic, isTrue);
      expect(payload.walletPasses, hasLength(2));
      expect(
        payload.walletPasses.first.platform,
        WalletPassPlatform.googleWallet,
      );
    });

    test('fetches rotating QR loyalty code with mode query parameter', () async {
      late http.Request sent;
      final client = createClient(
        handler: (request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'sourceId': 'chain-beta',
              'chainName': 'Chain Beta',
              'format': 'qr',
              'value': 'ROTATING-QR-TOKEN',
              'mode': 'payment',
              'expiresAt': '2026-12-22T09:05:00Z',
              'ttlSeconds': 120,
              'refreshable': true,
            }),
            200,
          );
        },
      );

      final payload = await client.fetchLoyaltyCode(
        'chain-beta',
        mode: LoyaltyCodeMode.payment,
      );

      expect(
        sent.url.toString(),
        'https://bff.example.com/v1/integrations/chain-beta/loyalty-code?mode=payment',
      );
      expect(payload.format, LoyaltyCodeFormat.qr);
      expect(payload.mode, LoyaltyCodeMode.payment);
      expect(payload.ttlSeconds, 120);
      expect(payload.refreshable, isTrue);
      expect(payload.isStatic, isFalse);
      expect(payload.expiresAt, DateTime.utc(2026, 12, 22, 9, 5));
    });

    test('BffLoyaltyCodeProvider delegates fetchLoyaltyCode', () async {
      final client = createClient(
        handler: (_) async => http.Response(
          jsonEncode({
            'sourceId': 'chain-alpha',
            'chainName': 'Chain Alpha',
            'format': 'code128',
            'value': 'MEMBER-77',
            'mode': 'bonusId',
          }),
          200,
        ),
      );
      final provider = BffLoyaltyCodeProvider(client, 'chain-alpha');

      expect(provider.sourceId, 'chain-alpha');
      final payload = await provider.fetchLoyaltyCode(
        mode: LoyaltyCodeMode.bonusId,
      );
      expect(payload.format, LoyaltyCodeFormat.code128);
      expect(payload.mode, LoyaltyCodeMode.bonusId);
    });
  });

  group('Transactions', () {
    test('parses TransactionPage with cursor and line items', () async {
      late http.Request sent;
      final client = createClient(
        handler: (request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'cursor': 'cursor-next-2',
              'transactions': [
                {
                  'externalId': 'tx-100',
                  'chain': 'Chain Alpha',
                  'lines': [
                    {
                      'externalId': 'item-1',
                      'name': 'Organic Milk 1L',
                      'quantity': 2,
                      'barcode': '7038010001234',
                    },
                    {'externalId': 'item-2', 'name': 'Wholegrain Bread'},
                  ],
                },
              ],
            }),
            200,
          );
        },
      );

      final page = await client.listTransactions(
        'chain-alpha',
        since: 'cursor-1',
      );

      expect(
        sent.url.toString(),
        'https://bff.example.com/v1/integrations/chain-alpha/transactions?since=cursor-1',
      );
      expect(page.cursor, 'cursor-next-2');
      expect(page.transactions, hasLength(1));
      final tx = page.transactions.single;
      expect(tx.externalId, 'tx-100');
      expect(tx.chain, 'Chain Alpha');
      expect(tx.lines, hasLength(2));
      expect(tx.lines.first.quantity, 2);
      expect(tx.lines.first.barcode, '7038010001234');
      expect(tx.lines.last.quantity, 1);
      expect(tx.lines.last.barcode, isNull);
    });
  });

  group('Product enrichment', () {
    test('returns ProductEnrichmentHint when found', () async {
      late http.Request sent;
      final client = createClient(
        handler: (request) async {
          sent = request;
          return http.Response(
            jsonEncode({
              'gtin': '7038010001234',
              'shelfLifeDays': 10,
              'storageTemperature': 'chilled',
              'minTempCelsius': 2.0,
              'maxTempCelsius': 4.0,
              'category': 'dairy',
              'source': 'bff',
            }),
            200,
          );
        },
      );

      final ProductEnrichmentProvider provider = client;
      expect(provider.id, 'integration_bff');

      final hint = await provider.lookupGtin('7038010001234');

      expect(
        sent.url.toString(),
        'https://bff.example.com/v1/enrichment/products/7038010001234',
      );
      expect(hint, isNotNull);
      expect(hint!.shelfLifeDays, 10);
      expect(hint.storageTemperature, StorageTemperatureHint.chilled);
    });

    test(
      'returns null on 404, server error, invalid JSON, or network error',
      () async {
        final notFoundClient = createClient(
          handler: (_) async => http.Response('', 404),
        );
        expect(
          await notFoundClient.lookupProductEnrichment('7038010001234'),
          isNull,
        );

        final errorClient = createClient(
          handler: (_) async => http.Response('', 503),
        );
        expect(
          await errorClient.lookupProductEnrichment('7038010001234'),
          isNull,
        );

        final badJsonClient = createClient(
          handler: (_) async => http.Response('not-json', 200),
        );
        expect(
          await badJsonClient.lookupProductEnrichment('7038010001234'),
          isNull,
        );

        final networkFailClient = createClient(
          handler: (_) async => throw http.ClientException('offline'),
        );
        expect(
          await networkFailClient.lookupProductEnrichment('7038010001234'),
          isNull,
        );
      },
    );
  });

  group('Connections and token lifecycle', () {
    test('gets single connection status and lists connections', () async {
      final requests = <http.Request>[];
      final client = createClient(
        handler: (request) async {
          requests.add(request);
          if (request.url.path.endsWith('/status')) {
            return http.Response(
              jsonEncode({
                'sourceId': 'chain-alpha',
                'state': 'connected',
                'capabilities': ['purchaseHistory', 'loyaltyCode'],
                'updatedAt': '2026-12-22T08:00:00Z',
                'memberLabel': 'Gold',
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'connections': [
                {
                  'sourceId': 'chain-alpha',
                  'state': 'connected',
                  'capabilities': ['purchaseHistory', 'loyaltyCode'],
                },
                {
                  'sourceId': 'chain-beta',
                  'state': 'needs_reconnect',
                  'capabilities': ['loyalty_code'],
                },
              ],
            }),
            200,
          );
        },
      );

      final status = await client.getConnectionStatus('chain-alpha');
      expect(status.sourceId, 'chain-alpha');
      expect(status.state, BffConnectionState.connected);
      expect(status.capabilities, {
        SourceCapability.purchaseHistory,
        SourceCapability.loyaltyCode,
      });
      expect(status.memberLabel, 'Gold');

      final list = await client.listConnections();
      expect(list, hasLength(2));
      expect(list[1].sourceId, 'chain-beta');
      expect(list[1].state, BffConnectionState.needsReconnect);
      expect(list[1].capabilities, {SourceCapability.loyaltyCode});

      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'GET /v1/integrations/chain-alpha/status',
        'GET /v1/integrations/connections',
      ]);
    });

    test('handoffTokens sends JSON POST and disconnect sends DELETE', () async {
      final requests = <http.Request>[];
      final client = createClient(
        handler: (request) async {
          requests.add(request);
          return http.Response('', 204);
        },
      );

      final expiresAt = DateTime.utc(2026, 12, 23, 12, 0);
      await client.handoffTokens(
        sourceId: 'chain-alpha',
        accessToken: 'store-access',
        refreshToken: 'store-refresh',
        idToken: 'store-id',
        expiresAt: expiresAt,
        consentVersion: '2026-12',
      );
      await client.disconnect('chain-alpha');

      expect(requests, hasLength(2));
      final post = requests[0];
      expect(post.method, 'POST');
      expect(
        post.url.toString(),
        'https://bff.example.com/v1/integrations/chain-alpha/tokens',
      );
      expect(post.headers['Authorization'], 'Bearer firebase-jwt-token');
      expect(post.headers['Content-Type'], startsWith('application/json'));
      expect(jsonDecode(post.body), {
        'accessToken': 'store-access',
        'refreshToken': 'store-refresh',
        'idToken': 'store-id',
        'expiresAt': '2026-12-23T12:00:00.000Z',
        'consentVersion': '2026-12',
      });

      final del = requests[1];
      expect(del.method, 'DELETE');
      expect(
        del.url.toString(),
        'https://bff.example.com/v1/integrations/chain-alpha/tokens',
      );
      expect(del.headers['Authorization'], 'Bearer firebase-jwt-token');
    });
  });

  group('Error mapping', () {
    test('maps 401 to unauthorized', () async {
      final client = createClient(handler: (_) async => http.Response('', 401));
      await expectLater(
        client.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.unauthorized),
      );
    });

    test('maps 403 by optional error code', () async {
      final notConnected = createClient(
        handler: (_) async =>
            http.Response(jsonEncode({'code': 'not_connected'}), 403),
      );
      await expectLater(
        notConnected.listTransactions('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );

      final reconnect = createClient(
        handler: (_) async =>
            http.Response(jsonEncode({'error': 'reconnect_required'}), 403),
      );
      await expectLater(
        reconnect.listTransactions('chain-alpha'),
        throwsSourceError(SourceErrorKind.unauthorized),
      );
    });

    test('maps 404 and 412 appropriately', () async {
      final loyaltyNotFound = createClient(
        handler: (_) async => http.Response('', 404),
      );
      await expectLater(
        loyaltyNotFound.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );

      final statusNotConnected = createClient(
        handler: (_) async =>
            http.Response(jsonEncode({'code': 'not_connected'}), 404),
      );
      await expectLater(
        statusNotConnected.getConnectionStatus('chain-alpha'),
        throwsSourceError(SourceErrorKind.notConnected),
      );

      final statusUnavailable = createClient(
        handler: (_) async => http.Response('', 404),
      );
      await expectLater(
        statusUnavailable.getConnectionStatus('chain-alpha'),
        throwsSourceError(SourceErrorKind.unavailable),
      );

      final preconditionFailed = createClient(
        handler: (_) async => http.Response('', 412),
      );
      await expectLater(
        preconditionFailed.listConnections(),
        throwsSourceError(SourceErrorKind.notConnected),
      );
    });

    test('maps 429 to rateLimited', () async {
      final client = createClient(handler: (_) async => http.Response('', 429));
      await expectLater(
        client.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.rateLimited),
      );
    });

    test(
      'maps 500, timeout, ClientException, and IOException to unavailable',
      () async {
        final serverErr = createClient(
          handler: (_) async => http.Response('', 500),
        );
        await expectLater(
          serverErr.fetchLoyaltyCode('chain-alpha'),
          throwsSourceError(SourceErrorKind.unavailable),
        );

        final timeoutClient = createClient(
          handler: (_) async => throw TimeoutException('slow'),
        );
        await expectLater(
          timeoutClient.listTransactions('chain-alpha'),
          throwsSourceError(SourceErrorKind.unavailable),
        );

        final netErr = createClient(
          handler: (_) async => throw http.ClientException('offline'),
        );
        await expectLater(
          netErr.listConnections(),
          throwsSourceError(SourceErrorKind.unavailable),
        );

        final ioErr = createClient(
          handler: (_) async => throw const SocketException('reset'),
        );
        await expectLater(
          ioErr.disconnect('chain-alpha'),
          throwsSourceError(SourceErrorKind.unavailable),
        );
      },
    );

    test('maps malformed JSON and wrong JSON shape to schemaChanged', () async {
      final malformed = createClient(
        handler: (_) async => http.Response('<html>error</html>', 200),
      );
      await expectLater(
        malformed.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.schemaChanged),
      );

      final wrongShape = createClient(
        handler: (_) async => http.Response('{"unexpected":true}', 200),
      );
      await expectLater(
        wrongShape.listTransactions('chain-alpha'),
        throwsSourceError(SourceErrorKind.schemaChanged),
      );
      await expectLater(
        wrongShape.fetchLoyaltyCode('chain-alpha'),
        throwsSourceError(SourceErrorKind.schemaChanged),
      );
      await expectLater(
        wrongShape.fetchCapabilities(),
        throwsSourceError(SourceErrorKind.schemaChanged),
      );
    });
  });

  group('Capabilities', () {
    test(
      'fetches per-store and per-capability states with reasons and retryAfter',
      () async {
        late http.Request sent;
        final client = createClient(
          handler: (request) async {
            sent = request;
            return http.Response(
              jsonEncode({
                'fetchedAt': '2026-12-22T09:15:00Z',
                'stores': {
                  'chain-alpha': {
                    'storeState': {'availability': 'enabled'},
                    'capabilities': {
                      'receipts': {'availability': 'enabled'},
                      'loyaltyStatic': {'availability': 'enabled'},
                      'loyaltyRotatingQr': {
                        'availability': 'quarantined',
                        'reason': 'transientOutage',
                        'retryAfterSeconds': 300,
                        'consecutiveFailures': 3,
                      },
                    },
                  },
                  'chain-beta': {
                    'storeState': {
                      'availability': 'degraded',
                      'reason': 'probeFailure',
                    },
                    'capabilities': {
                      'receipts': {
                        'availability': 'disabled',
                        'reason': 'manualOverride',
                      },
                    },
                  },
                },
              }),
              200,
            );
          },
        );

        final snapshot = await client.fetchCapabilities();

        expect(sent.method, 'GET');
        expect(
          sent.url.toString(),
          'https://bff.example.com/v1/integrations/capabilities',
        );
        expect(sent.headers['Authorization'], 'Bearer firebase-jwt-token');
        expect(snapshot.fetchedAt, DateTime.utc(2026, 12, 22, 9, 15));

        final alpha = snapshot.forStore('chain-alpha')!;
        expect(
          alpha.stateFor(IntegrationCapabilityKey.loyaltyRotatingQr),
          const CapabilityState(
            availability: CapabilityAvailability.quarantined,
            reason: CapabilityReason.transientOutage,
            retryAfter: Duration(seconds: 300),
            consecutiveFailures: 3,
          ),
        );
        expect(
          alpha.stateFor(IntegrationCapabilityKey.loyaltyStatic).availability,
          CapabilityAvailability.enabled,
        );
        expect(
          alpha.stateFor(IntegrationCapabilityKey.receipts).availability,
          CapabilityAvailability.enabled,
        );

        final beta = snapshot.forStore('chain-beta')!;
        expect(
          beta.stateFor(IntegrationCapabilityKey.receipts).availability,
          CapabilityAvailability.disabled,
        );
        expect(
          beta.stateFor(IntegrationCapabilityKey.receipts).reason,
          CapabilityReason.manualOverride,
        );
        expect(
          beta.stateFor(IntegrationCapabilityKey.loyaltyStatic).availability,
          CapabilityAvailability.degraded,
        );
      },
    );

    test('maps 401, 429, 503, and malformed JSON to SourceException', () async {
      final unauthorized = createClient(
        handler: (_) async => http.Response('', 401),
      );
      await expectLater(
        unauthorized.fetchCapabilities(),
        throwsSourceError(SourceErrorKind.unauthorized),
      );

      final rateLimited = createClient(
        handler: (_) async => http.Response('', 429),
      );
      await expectLater(
        rateLimited.fetchCapabilities(),
        throwsSourceError(SourceErrorKind.rateLimited),
      );

      final unavailable = createClient(
        handler: (_) async => http.Response('', 503),
      );
      await expectLater(
        unavailable.fetchCapabilities(),
        throwsSourceError(SourceErrorKind.unavailable),
      );

      final malformed = createClient(
        handler: (_) async => http.Response('not-json', 200),
      );
      await expectLater(
        malformed.fetchCapabilities(),
        throwsSourceError(SourceErrorKind.schemaChanged),
      );
    });
  });
}
