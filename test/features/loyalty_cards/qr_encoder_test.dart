import 'package:flutter_test/flutter_test.dart';

import 'package:foodsavr/features/loyalty_cards/utils/qr_encoder.dart';

import 'qr_iso18004_oracle.dart';

void main() {
  void expectFinderAt(QrMatrix matrix, int top, int left) {
    for (var dr = -1; dr <= 7; dr++) {
      for (var dc = -1; dc <= 7; dc++) {
        final r = top + dr;
        final c = left + dc;
        if (r < 0 || r >= matrix.size || c < 0 || c >= matrix.size) continue;
        final inPattern = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        final expected =
            inPattern &&
            (dr == 0 ||
                dr == 6 ||
                dc == 0 ||
                dc == 6 ||
                (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
        expect(
          matrix.moduleAt(r, c),
          expected,
          reason: 'Finder/separator mismatch at ($r, $c) v${matrix.version}',
        );
      }
    }
  }

  void expectAlignmentAt(QrMatrix matrix, int cy, int cx) {
    for (var dr = -2; dr <= 2; dr++) {
      for (var dc = -2; dc <= 2; dc++) {
        final expected = dr.abs() == 2 || dc.abs() == 2 || (dr == 0 && dc == 0);
        expect(
          matrix.moduleAt(cy + dr, cx + dc),
          expected,
          reason:
              'Alignment mismatch at (${cy + dr}, ${cx + dc}) v${matrix.version}',
        );
      }
    }
  }

  const alignmentCentersByVersion = <int, List<int>>{
    1: [],
    2: [6, 18],
    3: [6, 22],
    4: [6, 26],
    5: [6, 30],
    6: [6, 34],
    7: [6, 22, 38],
    8: [6, 24, 42],
    9: [6, 26, 46],
    10: [6, 28, 50],
  };

  group('ISO/IEC 18004 pure-Dart QR encoder (ECC M, Versions 1..10)', () {
    test(
      'verifies exact RS ECC and codeword decoding for Version 2 (https://example.com) and Version 7',
      () {
        const v2Input = 'https://example.com';
        final v2Matrix = QrEncoder.encode(v2Input);
        expect(v2Matrix.version, 2);
        expect(v2Matrix.size, 25);
        final v2Decoded = decodeAndVerifyIso18004(v2Matrix);
        expect(v2Decoded.decodedUtf8, v2Input);
        expect(v2Decoded.blocks, hasLength(1));
        expect(v2Decoded.eccCodewords, const [
          0xF6,
          0x5D,
          0x72,
          0xE3,
          0x2B,
          0x9B,
          0xEC,
          0x24,
          0xC9,
          0x2C,
          0x55,
          0xB8,
          0x85,
          0x92,
          0x8D,
          0xD7,
        ]);

        final v7Input =
            'https://foodsavr.app/cards/loyalty/v7-golden-token-0123456789abcdef0123456789abcdef0123456789abcdef-checkout-ok';
        expect(v7Input.length, inInclusiveRange(107, 122));
        final v7Matrix = QrEncoder.encode(v7Input);
        expect(v7Matrix.version, 7);
        expect(v7Matrix.size, 45);
        final v7Decoded = decodeAndVerifyIso18004(v7Matrix);
        expect(v7Decoded.decodedUtf8, v7Input);
        expect(v7Decoded.blocks, hasLength(4));
        expect(v7Decoded.dataCodewords, hasLength(124));
        expect(v7Decoded.eccCodewords, hasLength(72));
      },
    );

    test('encodes across versions 1..10 with valid structural invariants', () {
      const byteLengthsForVersions = <int, int>{
        1: 14,
        2: 26,
        3: 42,
        4: 62,
        5: 84,
        6: 106,
        7: 122,
        8: 152,
        9: 180,
        10: 213,
      };

      for (final entry in byteLengthsForVersions.entries) {
        final expectedVersion = entry.key;
        final payload = List<int>.generate(entry.value, (i) => 0x41 + (i % 26));
        final matrix = QrEncoder.encodeBytes(payload);

        expect(matrix.version, expectedVersion);
        final expectedSize = 21 + 4 * (expectedVersion - 1);
        expect(matrix.size, expectedSize);
        expect(matrix.quietZoneModules, 4);
        expect(matrix.totalSizeWithQuietZone, expectedSize + 8);

        // Finder patterns + 1-module white separators.
        expectFinderAt(matrix, 0, 0);
        expectFinderAt(matrix, 0, matrix.size - 7);
        expectFinderAt(matrix, matrix.size - 7, 0);

        // Timing patterns on row 6 and col 6 between separators.
        for (var i = 8; i < matrix.size - 8; i++) {
          expect(
            matrix.moduleAt(6, i),
            i.isEven,
            reason: 'Horizontal timing mismatch at col $i v$expectedVersion',
          );
          expect(
            matrix.moduleAt(i, 6),
            i.isEven,
            reason: 'Vertical timing mismatch at row $i v$expectedVersion',
          );
        }

        // Mandatory dark module at (size - 8, 8).
        expect(matrix.moduleAt(matrix.size - 8, 8), isTrue);

        // Alignment patterns for versions >= 2.
        final centers = alignmentCentersByVersion[expectedVersion]!;
        for (final cy in centers) {
          for (final cx in centers) {
            final overlapsFinder =
                (cy <= 8 && cx <= 8) ||
                (cy <= 8 && cx >= matrix.size - 9) ||
                (cy >= matrix.size - 9 && cx <= 8);
            if (!overlapsFinder) {
              expectAlignmentAt(matrix, cy, cx);
            }
          }
        }
      }
    });

    test('writes matching dual format-info strips with valid BCH', () {
      final matrix = QrEncoder.encode('https://example.invalid/pass/123');
      final n = matrix.size;

      // Read copy 1 (MSB bit 14 -> LSB bit 0).
      var copy1 = 0;
      for (var i = 0; i <= 5; i++) {
        copy1 = (copy1 << 1) | (matrix.moduleAt(8, i) ? 1 : 0);
      }
      copy1 = (copy1 << 1) | (matrix.moduleAt(8, 7) ? 1 : 0);
      copy1 = (copy1 << 1) | (matrix.moduleAt(8, 8) ? 1 : 0);
      copy1 = (copy1 << 1) | (matrix.moduleAt(7, 8) ? 1 : 0);
      for (var i = 5; i >= 0; i--) {
        copy1 = (copy1 << 1) | (matrix.moduleAt(i, 8) ? 1 : 0);
      }

      // Read copy 2 (MSB bit 14 -> LSB bit 0).
      var copy2 = 0;
      for (var i = 0; i < 7; i++) {
        copy2 = (copy2 << 1) | (matrix.moduleAt(n - 1 - i, 8) ? 1 : 0);
      }
      for (var i = 0; i < 8; i++) {
        copy2 = (copy2 << 1) | (matrix.moduleAt(8, n - 8 + i) ? 1 : 0);
      }

      expect(copy1, copy2);
      // Unmask with 0x5412 and verify ECC Level M = 00 in top 2 bits.
      final unmasked = copy1 ^ 0x5412;
      expect((unmasked >> 13) & 0x3, 0);
    });

    test('rejects empty, oversized, and out-of-range payloads', () {
      expect(() => QrEncoder.encode(''), throwsArgumentError);
      expect(() => QrEncoder.encodeBytes(const []), throwsArgumentError);
      expect(
        () => QrEncoder.encodeBytes(List<int>.filled(214, 0x41)),
        throwsArgumentError,
      );
      expect(() => QrEncoder.encodeBytes([-1]), throwsArgumentError);
      expect(() => QrEncoder.encodeBytes([256]), throwsArgumentError);
    });
  });
}
