/// Pure-Dart ISO/IEC 18004 QR Code encoder (Byte mode, ECC Level M,
/// Versions 1 through 10).
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Immutable QR symbol matrix with a standard quiet zone.
final class QrMatrix {
  QrMatrix({
    required this.version,
    required this.size,
    required List<bool> modules,
    this.quietZoneModules = 4,
  }) : assert(version >= 1 && version <= 10),
       assert(size == 21 + 4 * (version - 1)),
       assert(modules.length == size * size),
       _modules = List<bool>.unmodifiable(modules);

  /// QR Code version (`1..10`).
  final int version;

  /// Width and height of the symbol in modules (`21 + 4 * (version - 1)`).
  final int size;

  /// Number of light quiet-zone modules surrounding the symbol on all 4 sides.
  final int quietZoneModules;

  final List<bool> _modules;

  /// Total width/height including quiet zones on both sides.
  int get totalSizeWithQuietZone => size + quietZoneModules * 2;

  /// Returns `true` if the module at ([row], [col]) is dark.
  bool moduleAt(int row, int col) {
    RangeError.checkValidIndex(row, _modules, 'row', size);
    RangeError.checkValidIndex(col, _modules, 'col', size);
    return _modules[row * size + col];
  }
}

/// Encodes strings and byte payloads as ECC Level M QR matrices (Versions 1–10).
abstract final class QrEncoder {
  /// Maximum byte payload supported at ECC Level M across Versions 1–10.
  static const int maxByteCapacity = 213;

  /// Encodes [text] as UTF-8 bytes in QR Byte mode at ECC Level M.
  static QrMatrix encode(String text) => encodeBytes(utf8.encode(text));

  /// Encodes raw [bytes] in QR Byte mode at ECC Level M.
  ///
  /// Throws [ArgumentError] if [bytes] is empty or exceeds [maxByteCapacity].
  static QrMatrix encodeBytes(List<int> bytes) {
    if (bytes.isEmpty) {
      throw ArgumentError.value(
        bytes.length,
        'bytes',
        'QR payload must not be empty',
      );
    }
    if (bytes.length > maxByteCapacity) {
      throw ArgumentError.value(
        bytes.length,
        'bytes',
        'QR payload exceeds Version 10 ECC Level M limit ($maxByteCapacity bytes)',
      );
    }
    for (final byte in bytes) {
      if (byte < 0 || byte > 255) {
        throw ArgumentError.value(byte, 'bytes', 'Each byte must be 0..255');
      }
    }

    final spec = _selectVersion(bytes.length);
    final dataCodewords = _buildDataCodewords(bytes, spec);
    final finalCodewords = _interleaveWithEcc(dataCodewords, spec);

    final size = 21 + 4 * (spec.version - 1);
    final isFunction = List<bool>.filled(size * size, false);
    final baseModules = List<bool>.filled(size * size, false);

    _drawFunctionPatterns(spec.version, size, baseModules, isFunction);
    _placeDataBits(size, baseModules, isFunction, finalCodewords);

    var bestMask = 0;
    var bestPenalty = 1 << 30;
    late List<bool> bestModules;

    for (var mask = 0; mask < 8; mask++) {
      final candidate = List<bool>.from(baseModules);
      _applyMask(size, candidate, isFunction, mask);
      _drawFormatInfo(size, candidate, mask);
      final penalty = _evaluatePenalty(size, candidate);
      if (penalty < bestPenalty) {
        bestPenalty = penalty;
        bestMask = mask;
        bestModules = candidate;
      }
    }

    // Re-ensure mask 0..7 deterministic selection is stored in bestModules.
    assert(bestMask >= 0 && bestMask < 8);
    return QrMatrix(version: spec.version, size: size, modules: bestModules);
  }
}

/// Convenience top-level helper to encode [text] into a [QrMatrix].
QrMatrix encodeQr(String text) => QrEncoder.encode(text);

final class _VersionSpec {
  const _VersionSpec({
    required this.version,
    required this.byteCapacity,
    required this.totalDataCodewords,
    required this.ecPerBlock,
    required this.group1Blocks,
    required this.group1DataCodewords,
    this.group2Blocks = 0,
    this.group2DataCodewords = 0,
    required this.alignmentCenters,
  });

  final int version;
  final int byteCapacity;
  final int totalDataCodewords;
  final int ecPerBlock;
  final int group1Blocks;
  final int group1DataCodewords;
  final int group2Blocks;
  final int group2DataCodewords;
  final List<int> alignmentCenters;

  int get countIndicatorBits => version <= 9 ? 8 : 16;
}

// ISO/IEC 18004 Table 9 & Annex E for ECC Level M, Versions 1..10.
const _versionSpecs = <_VersionSpec>[
  _VersionSpec(
    version: 1,
    byteCapacity: 14,
    totalDataCodewords: 16,
    ecPerBlock: 10,
    group1Blocks: 1,
    group1DataCodewords: 16,
    alignmentCenters: [],
  ),
  _VersionSpec(
    version: 2,
    byteCapacity: 26,
    totalDataCodewords: 28,
    ecPerBlock: 16,
    group1Blocks: 1,
    group1DataCodewords: 28,
    alignmentCenters: [6, 18],
  ),
  _VersionSpec(
    version: 3,
    byteCapacity: 42,
    totalDataCodewords: 44,
    ecPerBlock: 26,
    group1Blocks: 1,
    group1DataCodewords: 44,
    alignmentCenters: [6, 22],
  ),
  _VersionSpec(
    version: 4,
    byteCapacity: 62,
    totalDataCodewords: 64,
    ecPerBlock: 18,
    group1Blocks: 2,
    group1DataCodewords: 32,
    alignmentCenters: [6, 26],
  ),
  _VersionSpec(
    version: 5,
    byteCapacity: 84,
    totalDataCodewords: 86,
    ecPerBlock: 24,
    group1Blocks: 2,
    group1DataCodewords: 43,
    alignmentCenters: [6, 30],
  ),
  _VersionSpec(
    version: 6,
    byteCapacity: 106,
    totalDataCodewords: 108,
    ecPerBlock: 16,
    group1Blocks: 4,
    group1DataCodewords: 27,
    alignmentCenters: [6, 34],
  ),
  _VersionSpec(
    version: 7,
    byteCapacity: 122,
    totalDataCodewords: 124,
    ecPerBlock: 18,
    group1Blocks: 4,
    group1DataCodewords: 31,
    alignmentCenters: [6, 22, 38],
  ),
  _VersionSpec(
    version: 8,
    byteCapacity: 152,
    totalDataCodewords: 154,
    ecPerBlock: 22,
    group1Blocks: 2,
    group1DataCodewords: 38,
    group2Blocks: 2,
    group2DataCodewords: 39,
    alignmentCenters: [6, 24, 42],
  ),
  _VersionSpec(
    version: 9,
    byteCapacity: 180,
    totalDataCodewords: 182,
    ecPerBlock: 22,
    group1Blocks: 3,
    group1DataCodewords: 36,
    group2Blocks: 2,
    group2DataCodewords: 37,
    alignmentCenters: [6, 26, 46],
  ),
  _VersionSpec(
    version: 10,
    byteCapacity: 213,
    totalDataCodewords: 216,
    ecPerBlock: 26,
    group1Blocks: 4,
    group1DataCodewords: 43,
    group2Blocks: 1,
    group2DataCodewords: 44,
    alignmentCenters: [6, 28, 50],
  ),
];

_VersionSpec _selectVersion(int byteLength) {
  for (final spec in _versionSpecs) {
    if (byteLength <= spec.byteCapacity) return spec;
  }
  throw ArgumentError('Unsupported byte length: $byteLength');
}

Uint8List _buildDataCodewords(List<int> bytes, _VersionSpec spec) {
  final totalBits = spec.totalDataCodewords * 8;
  final bits = <int>[];

  void appendBits(int value, int length) {
    for (var i = length - 1; i >= 0; i--) {
      bits.add((value >> i) & 1);
    }
  }

  // Byte mode indicator = 0100.
  appendBits(0x4, 4);
  appendBits(bytes.length, spec.countIndicatorBits);
  for (final byte in bytes) {
    appendBits(byte, 8);
  }

  // Up to 4 terminator zero bits.
  final terminatorLength = math.min(4, totalBits - bits.length);
  for (var i = 0; i < terminatorLength; i++) {
    bits.add(0);
  }

  // Align to byte boundary.
  while (bits.length % 8 != 0) {
    bits.add(0);
  }

  final out = Uint8List(spec.totalDataCodewords);
  final byteCount = bits.length ~/ 8;
  for (var i = 0; i < byteCount; i++) {
    var value = 0;
    for (var b = 0; b < 8; b++) {
      value = (value << 1) | bits[i * 8 + b];
    }
    out[i] = value;
  }

  // Pad remaining codewords alternating 0xEC and 0x11.
  var padIndex = 0;
  for (var i = byteCount; i < spec.totalDataCodewords; i++) {
    out[i] = padIndex.isEven ? 0xEC : 0x11;
    padIndex++;
  }
  return out;
}

// GF(256) with primitive polynomial 0x11D (x^8 + x^4 + x^3 + x^2 + 1).
final ({Uint8List exp, Uint8List log}) _gf = _buildGfTables();

({Uint8List exp, Uint8List log}) _buildGfTables() {
  final exp = Uint8List(512);
  final log = Uint8List(256);
  var x = 1;
  for (var i = 0; i < 255; i++) {
    exp[i] = x;
    log[x] = i;
    x <<= 1;
    if (x >= 256) {
      x ^= 0x11D;
    }
  }
  for (var i = 255; i < 512; i++) {
    exp[i] = exp[i - 255];
  }
  return (exp: exp, log: log);
}

int _gfMul(int a, int b) {
  if (a == 0 || b == 0) return 0;
  final gf = _gf;
  return gf.exp[gf.log[a] + gf.log[b]];
}

Uint8List _rsGeneratorPoly(int degree) {
  final exp = _gf.exp;
  var poly = Uint8List.fromList([1]);
  for (var i = 0; i < degree; i++) {
    final next = Uint8List(poly.length + 1);
    final root = exp[i];
    for (var j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= _gfMul(poly[j], root);
    }
    poly = next;
  }
  return poly;
}

Uint8List _rsComputeEcc(Uint8List data, int ecCount) {
  final gen = _rsGeneratorPoly(ecCount);
  final remainder = Uint8List(ecCount);
  for (final byte in data) {
    final factor = byte ^ remainder[0];
    for (var i = 0; i < ecCount - 1; i++) {
      remainder[i] = remainder[i + 1];
    }
    remainder[ecCount - 1] = 0;
    if (factor != 0) {
      for (var i = 0; i < ecCount; i++) {
        remainder[i] ^= _gfMul(gen[i + 1], factor);
      }
    }
  }
  return remainder;
}

Uint8List _interleaveWithEcc(Uint8List dataCodewords, _VersionSpec spec) {
  final blocks = <Uint8List>[];
  final ecBlocks = <Uint8List>[];
  var offset = 0;

  for (var i = 0; i < spec.group1Blocks; i++) {
    final block = dataCodewords.sublist(
      offset,
      offset + spec.group1DataCodewords,
    );
    offset += spec.group1DataCodewords;
    blocks.add(block);
    ecBlocks.add(_rsComputeEcc(block, spec.ecPerBlock));
  }
  for (var i = 0; i < spec.group2Blocks; i++) {
    final block = dataCodewords.sublist(
      offset,
      offset + spec.group2DataCodewords,
    );
    offset += spec.group2DataCodewords;
    blocks.add(block);
    ecBlocks.add(_rsComputeEcc(block, spec.ecPerBlock));
  }
  assert(offset == dataCodewords.length);

  final maxDataLen = math.max(
    spec.group1DataCodewords,
    spec.group2DataCodewords,
  );
  final totalCodewords = dataCodewords.length + blocks.length * spec.ecPerBlock;
  final result = Uint8List(totalCodewords);
  var outIndex = 0;

  for (var col = 0; col < maxDataLen; col++) {
    for (final block in blocks) {
      if (col < block.length) {
        result[outIndex++] = block[col];
      }
    }
  }
  for (var col = 0; col < spec.ecPerBlock; col++) {
    for (final ec in ecBlocks) {
      result[outIndex++] = ec[col];
    }
  }
  assert(outIndex == totalCodewords);
  return result;
}

void _setFunctionModule(
  int size,
  List<bool> modules,
  List<bool> isFunction,
  int row,
  int col,
  bool dark,
) {
  final idx = row * size + col;
  modules[idx] = dark;
  isFunction[idx] = true;
}

void _drawFunctionPatterns(
  int version,
  int size,
  List<bool> modules,
  List<bool> isFunction,
) {
  // Timing patterns (row 6 and col 6).
  for (var i = 0; i < size; i++) {
    final dark = i.isEven;
    _setFunctionModule(size, modules, isFunction, 6, i, dark);
    _setFunctionModule(size, modules, isFunction, i, 6, dark);
  }

  // Three finder patterns (7x7) with 1-module white separators.
  void drawFinder(int top, int left) {
    for (var dr = -1; dr <= 7; dr++) {
      for (var dc = -1; dc <= 7; dc++) {
        final r = top + dr;
        final c = left + dc;
        if (r < 0 || r >= size || c < 0 || c >= size) continue;
        final inPattern = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        final dark =
            inPattern &&
            (dr == 0 ||
                dr == 6 ||
                dc == 0 ||
                dc == 6 ||
                (dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4));
        _setFunctionModule(size, modules, isFunction, r, c, dark);
      }
    }
  }

  drawFinder(0, 0);
  drawFinder(0, size - 7);
  drawFinder(size - 7, 0);

  // Alignment patterns (versions >= 2).
  final centers = _versionSpecs[version - 1].alignmentCenters;
  for (final cy in centers) {
    for (final cx in centers) {
      final overlapsTopLeft = cy <= 8 && cx <= 8;
      final overlapsTopRight = cy <= 8 && cx >= size - 9;
      final overlapsBottomLeft = cy >= size - 9 && cx <= 8;
      if (overlapsTopLeft || overlapsTopRight || overlapsBottomLeft) {
        continue;
      }
      for (var dr = -2; dr <= 2; dr++) {
        for (var dc = -2; dc <= 2; dc++) {
          final dark = dr.abs() == 2 || dc.abs() == 2 || (dr == 0 && dc == 0);
          _setFunctionModule(size, modules, isFunction, cy + dr, cx + dc, dark);
        }
      }
    }
  }

  // Reserve format info modules + mandatory dark module at (size - 8, 8).
  for (var i = 0; i <= 8; i++) {
    if (i != 6) {
      _setFunctionModule(size, modules, isFunction, 8, i, false);
      _setFunctionModule(size, modules, isFunction, i, 8, false);
    }
  }
  for (var i = 0; i < 8; i++) {
    _setFunctionModule(size, modules, isFunction, 8, size - 1 - i, false);
    if (i < 7) {
      _setFunctionModule(size, modules, isFunction, size - 1 - i, 8, false);
    }
  }
  _setFunctionModule(size, modules, isFunction, size - 8, 8, true);

  // Version info blocks (versions >= 7).
  if (version >= 7) {
    final versionBits = _encodeVersionInfo(version);
    for (var i = 0; i < 18; i++) {
      final dark = ((versionBits >> i) & 1) == 1;
      final a = i ~/ 3;
      final b = i % 3;
      _setFunctionModule(size, modules, isFunction, a, size - 11 + b, dark);
      _setFunctionModule(size, modules, isFunction, size - 11 + b, a, dark);
    }
  }
}

int _encodeVersionInfo(int version) {
  var remainder = version << 12;
  const generator = 0x1F25;
  for (var bit = 17; bit >= 12; bit--) {
    if ((remainder & (1 << bit)) != 0) {
      remainder ^= generator << (bit - 12);
    }
  }
  return (version << 12) | remainder;
}

int _encodeFormatInfo(int maskPattern) {
  // ECC Level M = 00.
  const eccLevelM = 0;
  final data = (eccLevelM << 3) | maskPattern;
  var remainder = data << 10;
  const generator = 0x537;
  for (var bit = 14; bit >= 10; bit--) {
    if ((remainder & (1 << bit)) != 0) {
      remainder ^= generator << (bit - 10);
    }
  }
  return ((data << 10) | remainder) ^ 0x5412;
}

void _drawFormatInfo(int size, List<bool> modules, int maskPattern) {
  final bits = _encodeFormatInfo(maskPattern);

  // Copy 1 around top-left finder (bit 14 -> (8,0), bit 0 -> (0,8)).
  for (var i = 0; i <= 5; i++) {
    modules[8 * size + i] = ((bits >> (14 - i)) & 1) == 1;
  }
  modules[8 * size + 7] = ((bits >> 8) & 1) == 1;
  modules[8 * size + 8] = ((bits >> 7) & 1) == 1;
  modules[7 * size + 8] = ((bits >> 6) & 1) == 1;
  for (var i = 0; i <= 5; i++) {
    modules[(5 - i) * size + 8] = ((bits >> (5 - i)) & 1) == 1;
  }

  // Copy 2 along bottom-left (bits 14..8) and top-right (bits 7..0).
  for (var i = 0; i < 7; i++) {
    modules[(size - 1 - i) * size + 8] = ((bits >> (14 - i)) & 1) == 1;
  }
  modules[(size - 8) * size + 8] = true;
  for (var i = 0; i < 8; i++) {
    modules[8 * size + (size - 8 + i)] = ((bits >> (7 - i)) & 1) == 1;
  }
}

void _placeDataBits(
  int size,
  List<bool> modules,
  List<bool> isFunction,
  Uint8List codewords,
) {
  final totalBits = codewords.length * 8;
  var bitIndex = 0;
  var upward = true;

  for (var rightCol = size - 1; rightCol >= 1; rightCol -= 2) {
    if (rightCol == 6) {
      rightCol = 5;
    }
    for (var step = 0; step < size; step++) {
      final row = upward ? size - 1 - step : step;
      for (var dx = 0; dx < 2; dx++) {
        final col = rightCol - dx;
        final idx = row * size + col;
        if (isFunction[idx]) continue;
        if (bitIndex < totalBits) {
          final byte = codewords[bitIndex >> 3];
          final bit = (byte >> (7 - (bitIndex & 7))) & 1;
          modules[idx] = bit == 1;
          bitIndex++;
        }
      }
    }
    upward = !upward;
  }
  assert(bitIndex == totalBits);
}

bool _maskCondition(int mask, int r, int c) => switch (mask) {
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

void _applyMask(int size, List<bool> modules, List<bool> isFunction, int mask) {
  for (var r = 0; r < size; r++) {
    for (var c = 0; c < size; c++) {
      final idx = r * size + c;
      if (!isFunction[idx] && _maskCondition(mask, r, c)) {
        modules[idx] = !modules[idx];
      }
    }
  }
}

int _evaluatePenalty(int size, List<bool> modules) {
  var penalty = 0;

  // Rule 1: 5+ consecutive same-color modules in rows and columns.
  for (var r = 0; r < size; r++) {
    var rowRunColor = modules[r * size];
    var rowRunLen = 1;
    var colRunColor = modules[r];
    var colRunLen = 1;
    for (var i = 1; i < size; i++) {
      final rowColor = modules[r * size + i];
      if (rowColor == rowRunColor) {
        rowRunLen++;
      } else {
        if (rowRunLen >= 5) penalty += 3 + (rowRunLen - 5);
        rowRunColor = rowColor;
        rowRunLen = 1;
      }

      final colColor = modules[i * size + r];
      if (colColor == colRunColor) {
        colRunLen++;
      } else {
        if (colRunLen >= 5) penalty += 3 + (colRunLen - 5);
        colRunColor = colColor;
        colRunLen = 1;
      }
    }
    if (rowRunLen >= 5) penalty += 3 + (rowRunLen - 5);
    if (colRunLen >= 5) penalty += 3 + (colRunLen - 5);
  }

  // Rule 2: 2x2 blocks of same color.
  for (var r = 0; r < size - 1; r++) {
    for (var c = 0; c < size - 1; c++) {
      final color = modules[r * size + c];
      if (modules[r * size + c + 1] == color &&
          modules[(r + 1) * size + c] == color &&
          modules[(r + 1) * size + c + 1] == color) {
        penalty += 3;
      }
    }
  }

  // Rule 3: 1:1:3:1:1 pattern preceded or followed by 4 light modules.
  bool matchesRule3(bool Function(int offset) getAt) {
    // Pattern A: D L D D D L D L L L L
    final patternA =
        getAt(0) &&
        !getAt(1) &&
        getAt(2) &&
        getAt(3) &&
        getAt(4) &&
        !getAt(5) &&
        getAt(6) &&
        !getAt(7) &&
        !getAt(8) &&
        !getAt(9) &&
        !getAt(10);
    if (patternA) return true;
    // Pattern B: L L L L D L D D D L D
    return !getAt(0) &&
        !getAt(1) &&
        !getAt(2) &&
        !getAt(3) &&
        getAt(4) &&
        !getAt(5) &&
        getAt(6) &&
        getAt(7) &&
        getAt(8) &&
        !getAt(9) &&
        getAt(10);
  }

  for (var r = 0; r < size; r++) {
    for (var c = 0; c <= size - 11; c++) {
      if (matchesRule3((k) => modules[r * size + c + k])) {
        penalty += 40;
      }
      if (matchesRule3((k) => modules[(c + k) * size + r])) {
        penalty += 40;
      }
    }
  }

  // Rule 4: proportion of dark modules relative to 50%.
  var darkCount = 0;
  for (final m in modules) {
    if (m) darkCount++;
  }
  final total = modules.length;
  final pct = (darkCount * 100) ~/ total;
  final prev5 = (pct ~/ 5) * 5;
  final next5 = prev5 + 5;
  final diff = math.min((prev5 - 50).abs(), (next5 - 50).abs());
  penalty += (diff ~/ 5) * 10;

  return penalty;
}
