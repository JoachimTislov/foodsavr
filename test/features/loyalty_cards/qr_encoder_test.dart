import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/loyalty_cards/utils/qr_encoder.dart';

/// Independent GF(256) (primitive poly 0x11D) + ISO/IEC 18004 Level M verifier.
({
  int eccLevel,
  int maskPattern,
  List<int> dataCodewords,
  List<int> eccCodewords,
  List<({List<int> data, List<int> ecc, List<int> expectedEcc})> blocks,
  String decodedUtf8,
})
_decodeAndVerifyIso18004(QrMatrix matrix) {
  final exp = Uint8List(512);
  final log = Uint8List(256);
  var x = 1;
  for (var i = 0; i < 255; i++) {
    exp[i] = x;
    log[x] = i;
    x <<= 1;
    if (x >= 256) x ^= 0x11D;
  }
  for (var i = 255; i < 512; i++) {
    exp[i] = exp[i - 255];
  }
  int gfMul(int a, int b) => (a == 0 || b == 0) ? 0 : exp[log[a] + log[b]];

  List<int> expectedRsEcc(List<int> data, int ecCount) {
    var gen = <int>[1];
    for (var i = 0; i < ecCount; i++) {
      final next = List<int>.filled(gen.length + 1, 0);
      final root = exp[i];
      for (var j = 0; j < gen.length; j++) {
        next[j] ^= gen[j];
        next[j + 1] ^= gfMul(gen[j], root);
      }
      gen = next;
    }
    final rem = List<int>.filled(ecCount, 0);
    for (final b in data) {
      final factor = b ^ rem[0];
      for (var i = 0; i < ecCount - 1; i++) {
        rem[i] = rem[i + 1];
      }
      rem[ecCount - 1] = 0;
      if (factor != 0) {
        for (var i = 0; i < ecCount; i++) {
          rem[i] ^= gfMul(gen[i + 1], factor);
        }
      }
    }
    return rem;
  }

  final n = matrix.size;

  // Read and verify Format Info Copy 1.
  var formatBits = 0;
  for (var i = 0; i <= 5; i++) {
    formatBits = (formatBits << 1) | (matrix.moduleAt(8, i) ? 1 : 0);
  }
  formatBits = (formatBits << 1) | (matrix.moduleAt(8, 7) ? 1 : 0);
  formatBits = (formatBits << 1) | (matrix.moduleAt(8, 8) ? 1 : 0);
  formatBits = (formatBits << 1) | (matrix.moduleAt(7, 8) ? 1 : 0);
  for (var i = 5; i >= 0; i--) {
    formatBits = (formatBits << 1) | (matrix.moduleAt(i, 8) ? 1 : 0);
  }
  final unmaskedFormat = formatBits ^ 0x5412;
  var bchRem = unmaskedFormat;
  for (var bit = 14; bit >= 10; bit--) {
    if ((bchRem & (1 << bit)) != 0) {
      bchRem ^= 0x537 << (bit - 10);
    }
  }
  expect(bchRem, 0, reason: 'Format info BCH(15,5) syndrome must be 0');

  final eccLevel = (unmaskedFormat >> 13) & 0x3;
  final maskPattern = (unmaskedFormat >> 10) & 0x7;
  expect(eccLevel, 0, reason: 'ECC Level M indicator must be 00');

  const specs =
      <
        int,
        ({
          int totalData,
          int ecPerBlock,
          int g1Blocks,
          int g1Data,
          int g2Blocks,
          int g2Data,
          List<int> align,
        })
      >{
        1: (
          totalData: 16,
          ecPerBlock: 10,
          g1Blocks: 1,
          g1Data: 16,
          g2Blocks: 0,
          g2Data: 0,
          align: [],
        ),
        2: (
          totalData: 28,
          ecPerBlock: 16,
          g1Blocks: 1,
          g1Data: 28,
          g2Blocks: 0,
          g2Data: 0,
          align: [6, 18],
        ),
        7: (
          totalData: 124,
          ecPerBlock: 18,
          g1Blocks: 4,
          g1Data: 31,
          g2Blocks: 0,
          g2Data: 0,
          align: [6, 22, 38],
        ),
      };
  final spec = specs[matrix.version]!;

  // Mark function modules so we extract only data+ECC bits.
  final isFunction = List<bool>.filled(n * n, false);
  void markFinder(int top, int left) {
    for (var dr = -1; dr <= 7; dr++) {
      for (var dc = -1; dc <= 7; dc++) {
        final r = top + dr;
        final c = left + dc;
        if (r >= 0 && r < n && c >= 0 && c < n) {
          isFunction[r * n + c] = true;
        }
      }
    }
  }

  markFinder(0, 0);
  markFinder(0, n - 7);
  markFinder(n - 7, 0);
  for (var i = 0; i < n; i++) {
    isFunction[6 * n + i] = true;
    isFunction[i * n + 6] = true;
  }
  for (final cy in spec.align) {
    for (final cx in spec.align) {
      if ((cy <= 8 && cx <= 8) ||
          (cy <= 8 && cx >= n - 9) ||
          (cy >= n - 9 && cx <= 8)) {
        continue;
      }
      for (var dr = -2; dr <= 2; dr++) {
        for (var dc = -2; dc <= 2; dc++) {
          isFunction[(cy + dr) * n + (cx + dc)] = true;
        }
      }
    }
  }
  for (var i = 0; i <= 8; i++) {
    isFunction[8 * n + i] = true;
    isFunction[i * n + 8] = true;
  }
  for (var i = 0; i < 8; i++) {
    isFunction[8 * n + (n - 1 - i)] = true;
    isFunction[(n - 1 - i) * n + 8] = true;
  }
  if (matrix.version >= 7) {
    for (var a = 0; a < 6; a++) {
      for (var b = 0; b < 3; b++) {
        isFunction[a * n + (n - 11 + b)] = true;
        isFunction[(n - 11 + b) * n + a] = true;
      }
    }
  }

  bool maskAt(int mask, int r, int c) => switch (mask) {
    0 => (r + c) % 2 == 0,
    1 => r % 2 == 0,
    2 => c % 3 == 0,
    3 => (r + c) % 3 == 0,
    4 => ((r ~/ 2) + (c ~/ 3)) % 2 == 0,
    5 => ((r * c) % 2) + ((r * c) % 3) == 0,
    6 => (((r * c) % 2) + ((r * c) % 3)) % 2 == 0,
    7 => (((r + c) % 2) + ((r * c) % 3)) % 2 == 0,
    _ => false,
  };

  final totalCodewords =
      spec.totalData + (spec.g1Blocks + spec.g2Blocks) * spec.ecPerBlock;
  final bits = <int>[];
  var upward = true;
  for (var rightCol = n - 1; rightCol >= 1; rightCol -= 2) {
    if (rightCol == 6) rightCol = 5;
    for (var step = 0; step < n; step++) {
      final row = upward ? n - 1 - step : step;
      for (var dx = 0; dx < 2; dx++) {
        final col = rightCol - dx;
        if (isFunction[row * n + col]) continue;
        if (bits.length < totalCodewords * 8) {
          final raw = matrix.moduleAt(row, col);
          final unmasked = maskAt(maskPattern, row, col) ? !raw : raw;
          bits.add(unmasked ? 1 : 0);
        }
      }
    }
    upward = !upward;
  }

  final allCodewords = List<int>.generate(totalCodewords, (i) {
    var b = 0;
    for (var k = 0; k < 8; k++) {
      b = (b << 1) | bits[i * 8 + k];
    }
    return b;
  });

  // De-interleave data and ECC codewords.
  final blockCount = spec.g1Blocks + spec.g2Blocks;
  final dataBlocks = <List<int>>[
    for (var i = 0; i < spec.g1Blocks; i++) [],
    for (var i = 0; i < spec.g2Blocks; i++) [],
  ];
  final eccBlocks = <List<int>>[for (var i = 0; i < blockCount; i++) []];
  var idx = 0;
  final maxDataLen = spec.g2Data > spec.g1Data ? spec.g2Data : spec.g1Data;
  for (var col = 0; col < maxDataLen; col++) {
    for (var b = 0; b < blockCount; b++) {
      final len = b < spec.g1Blocks ? spec.g1Data : spec.g2Data;
      if (col < len) {
        dataBlocks[b].add(allCodewords[idx++]);
      }
    }
  }
  for (var col = 0; col < spec.ecPerBlock; col++) {
    for (var b = 0; b < blockCount; b++) {
      eccBlocks[b].add(allCodewords[idx++]);
    }
  }

  final verifiedBlocks =
      <({List<int> data, List<int> ecc, List<int> expectedEcc})>[];
  final flatData = <int>[];
  final flatEcc = <int>[];
  for (var b = 0; b < blockCount; b++) {
    final data = dataBlocks[b];
    final ecc = eccBlocks[b];
    final expected = expectedRsEcc(data, spec.ecPerBlock);
    expect(
      ecc,
      expected,
      reason: 'RS ECC mismatch on block $b v${matrix.version}',
    );
    // Verify GF(256) syndrome evaluation at all roots alpha^0..alpha^(ec-1) == 0.
    final fullCodeword = [...data, ...ecc];
    for (var rootIdx = 0; rootIdx < spec.ecPerBlock; rootIdx++) {
      var eval = 0;
      final root = exp[rootIdx];
      for (final coeff in fullCodeword) {
        eval = gfMul(eval, root) ^ coeff;
      }
      expect(
        eval,
        0,
        reason: 'RS syndrome non-zero at alpha^$rootIdx on block $b',
      );
    }
    verifiedBlocks.add((data: data, ecc: ecc, expectedEcc: expected));
    flatData.addAll(data);
    flatEcc.addAll(ecc);
  }

  // Decode Byte-mode bit stream from flatData.
  final dataBits = <int>[
    for (final byte in flatData)
      for (var k = 7; k >= 0; k--) (byte >> k) & 1,
  ];
  int readBits(int start, int count) {
    var v = 0;
    for (var i = 0; i < count; i++) {
      v = (v << 1) | dataBits[start + i];
    }
    return v;
  }

  expect(readBits(0, 4), 0x4, reason: 'Expected Byte mode indicator 0100');
  final len = readBits(4, 8);
  final decodedBytes = <int>[
    for (var i = 0; i < len; i++) readBits(12 + i * 8, 8),
  ];

  return (
    eccLevel: eccLevel,
    maskPattern: maskPattern,
    dataCodewords: flatData,
    eccCodewords: flatEcc,
    blocks: verifiedBlocks,
    decodedUtf8: utf8.decode(decodedBytes),
  );
}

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
    // Must stay the very first test in main() to verify fresh-state first call
    // matches subsequent calls and computes valid RS ECC without lazy-init bugs.
    test(
      'first encode call in fresh state matches subsequent calls and produces valid ISO/IEC 18004 RS ECC',
      () {
        final first = QrEncoder.encode('HELLO WORLD');
        final second = QrEncoder.encode('HELLO WORLD');

        expect(first.version, 1);
        expect(first.size, 21);
        for (var r = 0; r < first.size; r++) {
          for (var c = 0; c < first.size; c++) {
            expect(
              first.moduleAt(r, c),
              second.moduleAt(r, c),
              reason: 'First call differed from second call at ($r, $c)',
            );
          }
        }

        final decoded = _decodeAndVerifyIso18004(first);
        expect(decoded.decodedUtf8, 'HELLO WORLD');
        // Golden ISO/IEC 18004 Version 1-M Byte-mode data + RS ECC codewords
        // for "HELLO WORLD":
        // Data: 40 B4 84 54 C4 C4 F2 05 74 F5 24 C4 40 EC 11 EC
        // ECC:  0C 4B CF 9A 89 4F 65 09 97 CC
        expect(decoded.dataCodewords, const [
          0x40,
          0xB4,
          0x84,
          0x54,
          0xC4,
          0xC4,
          0xF2,
          0x05,
          0x74,
          0xF5,
          0x24,
          0xC4,
          0x40,
          0xEC,
          0x11,
          0xEC,
        ]);
        expect(decoded.eccCodewords, const [
          0x0C,
          0x4B,
          0xCF,
          0x9A,
          0x89,
          0x4F,
          0x65,
          0x09,
          0x97,
          0xCC,
        ]);
      },
    );

    test(
      'verifies exact RS ECC and codeword decoding for Version 2 (https://example.com) and Version 7',
      () {
        const v2Input = 'https://example.com';
        final v2Matrix = QrEncoder.encode(v2Input);
        expect(v2Matrix.version, 2);
        expect(v2Matrix.size, 25);
        final v2Decoded = _decodeAndVerifyIso18004(v2Matrix);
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
        final v7Decoded = _decodeAndVerifyIso18004(v7Matrix);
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

    test('produces deterministic matrices for identical input', () {
      const token = 'FOODSAVR:LOYALTY:TOKEN:9876543210';
      final first = encodeQr(token);
      final second = QrEncoder.encode(token);

      expect(first.version, second.version);
      expect(first.size, second.size);
      for (var r = 0; r < first.size; r++) {
        for (var c = 0; c < first.size; c++) {
          expect(first.moduleAt(r, c), second.moduleAt(r, c));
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
