import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  group('WalletPassLink', () {
    test('round-trips through JSON', () {
      const link = WalletPassLink(
        platform: WalletPassPlatform.googleWallet,
        url: 'https://wallet.example.com/pass/abc123',
        label: 'Save to Google Wallet',
      );

      final restored = WalletPassLink.fromJson(link.toJson());
      expect(restored, link);
      expect(restored.hashCode, link.hashCode);
      expect(restored.toJson(), {
        'platform': 'googleWallet',
        'url': 'https://wallet.example.com/pass/abc123',
        'label': 'Save to Google Wallet',
      });
    });

    test('parses snake_case platform values', () {
      final apple = WalletPassLink.fromJson({
        'platform': 'apple_wallet',
        'url': 'https://wallet.example.com/pkpass/1',
      });

      expect(apple.platform, WalletPassPlatform.appleWallet);
      expect(apple.label, isNull);
    });

    test('throws FormatException on malformed input', () {
      expect(
        () => WalletPassLink.fromJson({
          'platform': 'unknownWallet',
          'url': 'https://wallet.example.com/1',
        }),
        throwsFormatException,
      );
      expect(
        () =>
            WalletPassLink.fromJson({'platform': 'googleWallet', 'url': '   '}),
        throwsFormatException,
      );
      expect(
        () => WalletPassLink.fromJson({
          'platform': 'appleWallet',
          'url': 'https://wallet.example.com/1',
          'label': 42,
        }),
        throwsFormatException,
      );
    });

    test('rejects javascript:, data:, http:, and hostless URLs', () {
      for (final unsafeUrl in const [
        'javascript:alert(1)',
        'JAVASCRIPT:alert(1)',
        'data:text/html,<script>alert(1)</script>',
        'http://wallet.example.com/pass/1',
        'https:///missing-host',
        'not a valid uri :::',
      ]) {
        expect(
          () => WalletPassLink.fromJson({
            'platform': 'googleWallet',
            'url': unsafeUrl,
          }),
          throwsFormatException,
          reason: 'Expected $unsafeUrl to be rejected',
        );
      }
    });

    test('accepts valid https:// URLs including uppercase scheme', () {
      final link = WalletPassLink.fromJson({
        'platform': 'googleWallet',
        'url': 'HTTPS://wallet.example.com/pass/123',
      });
      expect(link.url, 'HTTPS://wallet.example.com/pass/123');
      expect(isSafeExternalHttpsUri(Uri.parse(link.url)), isTrue);
      expect(
        isSafeExternalHttpsUri(Uri.parse('http://wallet.example.com/pass/123')),
        isFalse,
      );
      expect(isSafeExternalHttpsUri(Uri.parse('javascript:alert(1)')), isFalse);
      expect(isSafeExternalHttpsUri(Uri.parse('https:///no-host')), isFalse);
    });
  });

  group('LoyaltyCodePayload', () {
    test('round-trips static EAN-13 payload with wallet pass links', () {
      final fetchedAt = DateTime.utc(2026, 12, 22, 7, 30);
      final payload = LoyaltyCodePayload(
        sourceId: 'chain-alpha',
        chainName: 'Chain Alpha',
        format: LoyaltyCodeFormat.ean13,
        value: '2901234567892',
        mode: LoyaltyCodeMode.staticOffline,
        memberLabel: 'Member #42',
        walletPasses: const [
          WalletPassLink(
            platform: WalletPassPlatform.googleWallet,
            url: 'https://wallet.example.com/google/1',
            label: 'Google Wallet',
          ),
          WalletPassLink(
            platform: WalletPassPlatform.appleWallet,
            url: 'https://wallet.example.com/apple/1',
          ),
        ],
        fetchedAt: fetchedAt,
      );

      final json = payload.toJson();
      final restored = LoyaltyCodePayload.fromJson(json);

      expect(restored, payload);
      expect(restored.hashCode, payload.hashCode);
      expect(restored.isStatic, isTrue);
      expect(restored.isExpiredAt(fetchedAt), isFalse);
      expect(restored.remainingAt(fetchedAt), isNull);
      expect(restored.toString(), isNot(contains('2901234567892')));
      expect(restored.toString(), contains('chain-alpha'));
      expect(restored.toString(), contains('ean13'));
    });

    test('round-trips rotating QR payload with expiry and TTL', () {
      final fetchedAt = DateTime.utc(2026, 12, 22, 8, 0, 0);
      final expiresAt = DateTime.utc(2026, 12, 22, 8, 5, 0);
      final payload = LoyaltyCodePayload(
        sourceId: 'chain-beta',
        chainName: 'Chain Beta',
        format: LoyaltyCodeFormat.qr,
        value: 'TOKEN-ROTATING-XYZ',
        mode: LoyaltyCodeMode.payment,
        expiresAt: expiresAt,
        ttlSeconds: 300,
        refreshable: true,
        fetchedAt: fetchedAt,
      );

      final restored = LoyaltyCodePayload.fromJson(payload.toJson());
      expect(restored, payload);
      expect(restored.isStatic, isFalse);
      expect(
        restored.isExpiredAt(DateTime.utc(2026, 12, 22, 8, 4, 59)),
        isFalse,
      );
      expect(restored.isExpiredAt(expiresAt), isTrue);
      expect(restored.isExpiredAt(DateTime.utc(2026, 12, 22, 8, 6, 0)), isTrue);
      expect(
        restored.remainingAt(DateTime.utc(2026, 12, 22, 8, 3, 30)),
        const Duration(seconds: 90),
      );
      expect(
        restored.remainingAt(DateTime.utc(2026, 12, 22, 8, 6, 0)),
        Duration.zero,
      );
    });

    test('accepts snake_case JSON fields', () {
      final payload = LoyaltyCodePayload.fromJson({
        'source_id': 'chain-gamma',
        'chain_name': 'Chain Gamma',
        'format': 'code_128',
        'value': 'ABC-123456',
        'mode': 'bonus_id',
        'expires_at': '2026-12-22T09:00:00Z',
        'ttl_seconds': 60,
        'refreshable': true,
        'member_label': 'Gold',
        'wallet_passes': [
          {
            'platform': 'google_wallet',
            'url': 'https://wallet.example.com/g/99',
          },
        ],
        'fetched_at': '2026-12-22T08:59:00Z',
      });

      expect(payload.sourceId, 'chain-gamma');
      expect(payload.chainName, 'Chain Gamma');
      expect(payload.format, LoyaltyCodeFormat.code128);
      expect(payload.mode, LoyaltyCodeMode.bonusId);
      expect(payload.ttlSeconds, 60);
      expect(payload.refreshable, isTrue);
      expect(payload.memberLabel, 'Gold');
      expect(payload.walletPasses, hasLength(1));
      expect(payload.expiresAt, DateTime.utc(2026, 12, 22, 9, 0));
      expect(payload.fetchedAt, DateTime.utc(2026, 12, 22, 8, 59));
    });

    test('throws FormatException on malformed JSON', () {
      Map<String, dynamic> valid() => {
        'sourceId': 'chain-alpha',
        'chainName': 'Chain Alpha',
        'format': 'ean13',
        'value': '1234567890128',
        'mode': 'membership',
      };

      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'sourceId': ''}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'chainName': null}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'value': '   '}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'format': 'pdf417'}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'mode': 'unknown'}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({
          ...valid(),
          'expiresAt': 'not-a-timestamp',
        }),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'ttlSeconds': -1}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({...valid(), 'refreshable': 'yes'}),
        throwsFormatException,
      );
      expect(
        () => LoyaltyCodePayload.fromJson({
          ...valid(),
          'walletPasses': ['invalid'],
        }),
        throwsFormatException,
      );
    });

    test('equality and hashCode reflect all fields including walletPasses', () {
      const base = LoyaltyCodePayload(
        sourceId: 'chain-alpha',
        chainName: 'Chain Alpha',
        format: LoyaltyCodeFormat.ean13,
        value: '2901234567892',
        mode: LoyaltyCodeMode.staticOffline,
      );
      const differentPass = LoyaltyCodePayload(
        sourceId: 'chain-alpha',
        chainName: 'Chain Alpha',
        format: LoyaltyCodeFormat.ean13,
        value: '2901234567892',
        mode: LoyaltyCodeMode.staticOffline,
        walletPasses: [
          WalletPassLink(
            platform: WalletPassPlatform.appleWallet,
            url: 'https://wallet.example.com/a',
          ),
        ],
      );

      expect(base, isNot(differentPass));
      expect(base.hashCode, isNot(differentPass.hashCode));
    });

    test(
      'skips unsafe wallet pass URLs while preserving valid https links',
      () {
        final payload = LoyaltyCodePayload.fromJson({
          'sourceId': 'chain-alpha',
          'chainName': 'Chain Alpha',
          'format': 'ean13',
          'value': '2901234567892',
          'mode': 'staticOffline',
          'walletPasses': [
            {'platform': 'googleWallet', 'url': 'javascript:alert(1)'},
            {
              'platform': 'googleWallet',
              'url': 'http://insecure.example.com/1',
            },
            {'platform': 'appleWallet', 'url': 'https://wallet.example.com/ok'},
          ],
        });

        expect(payload.walletPasses, const [
          WalletPassLink(
            platform: WalletPassPlatform.appleWallet,
            url: 'https://wallet.example.com/ok',
          ),
        ]);
      },
    );
  });
}
