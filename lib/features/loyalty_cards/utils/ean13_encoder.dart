/// Pure-Dart EAN-13 validator, check-digit calculator, and ISO/IEC 15420
/// barcode module encoder.
library;

/// Encoded EAN-13 barcode module sequence with standard quiet zones.
final class Ean13Encoding {
  const Ean13Encoding({
    required this.digits,
    required this.modules,
    required this.guardIndices,
    this.leftQuietModules = 11,
    this.rightQuietModules = 7,
  });

  /// The 13 validated ASCII digits.
  final String digits;

  /// The 95 bar modules (`true` = dark bar, `false` = light space).
  final List<bool> modules;

  /// Module indices belonging to the dark guard bars (start, center, end).
  final Set<int> guardIndices;

  /// Standard left quiet zone width in modules (ISO/IEC 15420).
  final int leftQuietModules;

  /// Standard right quiet zone width in modules (ISO/IEC 15420).
  final int rightQuietModules;

  /// Total horizontal modules including quiet zones (11 + 95 + 7 = 113).
  int get totalModules => leftQuietModules + modules.length + rightQuietModules;
}

const _firstDigitParity = <String>[
  'LLLLLL', // 0
  'LLGLGG', // 1
  'LLGGLG', // 2
  'LLGGGL', // 3
  'LGLLGG', // 4
  'LGGLLG', // 5
  'LGGGLL', // 6
  'LGLGLG', // 7
  'LGLGGL', // 8
  'LGGLGL', // 9
];

const _lCodes = <String>[
  '0001101', // 0
  '0011001', // 1
  '0010011', // 2
  '0111101', // 3
  '0100011', // 4
  '0110001', // 5
  '0101111', // 6
  '0111011', // 7
  '0110111', // 8
  '0001011', // 9
];

const _gCodes = <String>[
  '0100111', // 0
  '0110011', // 1
  '0011011', // 2
  '0100001', // 3
  '0011101', // 4
  '0111001', // 5
  '0000101', // 6
  '0010001', // 7
  '0001001', // 8
  '0010111', // 9
];

const _rCodes = <String>[
  '1110010', // 0
  '1100110', // 1
  '1101100', // 2
  '1000010', // 3
  '1011100', // 4
  '1001110', // 5
  '1010000', // 6
  '1000100', // 7
  '1001000', // 8
  '1110100', // 9
];

const _startEndGuard = '101';
const _centerGuard = '01010';
const _ean13GuardIndices = <int>{0, 2, 46, 48, 92, 94};

bool _isAsciiDigits(String value, int expectedLength) {
  if (value.length != expectedLength) return false;
  for (var i = 0; i < value.length; i++) {
    final code = value.codeUnitAt(i);
    if (code < 0x30 || code > 0x39) return false;
  }
  return true;
}

/// Computes the 13th Modulo-10 check digit for [first12Digits].
///
/// Throws [ArgumentError] if [first12Digits] is not exactly 12 ASCII digits.
int computeEan13CheckDigit(String first12Digits) {
  if (!_isAsciiDigits(first12Digits, 12)) {
    throw ArgumentError.value(
      first12Digits,
      'first12Digits',
      'Must be exactly 12 ASCII digits',
    );
  }
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final digit = first12Digits.codeUnitAt(i) - 0x30;
    // 1-indexed odd positions (0-indexed even) weigh 1; even positions weigh 3.
    sum += i.isEven ? digit : digit * 3;
  }
  return (10 - (sum % 10)) % 10;
}

/// Returns `true` iff [input] is exactly 13 ASCII digits with a valid Modulo-10
/// EAN-13 check digit.
bool isValidEan13(String input) {
  if (!_isAsciiDigits(input, 13)) return false;
  final expected = computeEan13CheckDigit(input.substring(0, 12));
  return (input.codeUnitAt(12) - 0x30) == expected;
}

/// Encodes a valid 13-digit EAN-13 string into 95 bar modules plus quiet zones
/// per ISO/IEC 15420.
///
/// Throws [ArgumentError] if [digits] is not a valid EAN-13 string.
Ean13Encoding encodeEan13(String digits) {
  if (!isValidEan13(digits)) {
    throw ArgumentError.value(
      digits,
      'digits',
      'Must be a valid 13-digit EAN-13 barcode',
    );
  }

  final firstDigit = digits.codeUnitAt(0) - 0x30;
  final parity = _firstDigitParity[firstDigit];
  final modules = <bool>[];

  void appendPattern(String pattern) {
    for (var i = 0; i < pattern.length; i++) {
      modules.add(pattern.codeUnitAt(i) == 0x31);
    }
  }

  appendPattern(_startEndGuard);

  for (var i = 0; i < 6; i++) {
    final digit = digits.codeUnitAt(1 + i) - 0x30;
    appendPattern(parity[i] == 'L' ? _lCodes[digit] : _gCodes[digit]);
  }

  appendPattern(_centerGuard);

  for (var i = 0; i < 6; i++) {
    final digit = digits.codeUnitAt(7 + i) - 0x30;
    appendPattern(_rCodes[digit]);
  }

  appendPattern(_startEndGuard);

  return Ean13Encoding(
    digits: digits,
    modules: List<bool>.unmodifiable(modules),
    guardIndices: _ean13GuardIndices,
  );
}
