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
decodeAndVerifyIso18004(QrMatrix matrix) {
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
