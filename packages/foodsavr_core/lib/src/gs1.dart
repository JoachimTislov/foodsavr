/// What a GS1 2D code (DataMatrix, QR) or GS1 Digital Link URI says about
/// one package: its GTIN and, when printed, its batch and dates.
///
/// Newer packages carry the expiry date inside the code, so one scan both
/// identifies the product and dates it.
class Gs1Code {
  /// The GTIN as 14 digits (AI 01).
  final String gtin;

  /// Batch or lot number (AI 10).
  final String? lot;

  /// Expiration date (AI 17).
  final DateTime? expiry;

  /// Expiration date and time (AI 7003).
  final DateTime? expiryTime;

  /// Best before date (AI 15).
  final DateTime? bestBefore;

  /// Sell by date (AI 16).
  final DateTime? sellBy;

  const Gs1Code({
    required this.gtin,
    this.lot,
    this.expiry,
    this.expiryTime,
    this.bestBefore,
    this.sellBy,
  });

  /// The date to store as the expiry: expiration date, then expiration time,
  /// then best before, then sell by.
  DateTime? get bestExpiry => expiry ?? expiryTime ?? bestBefore ?? sellBy;

  /// The GTIN as products store barcodes: a GTIN-14 with indicator digit 0
  /// becomes the 13-digit EAN it encodes.
  String get barcode => gtin.startsWith('0') ? gtin.substring(1) : gtin;

  static const _groupSeparator = '\u001d';

  /// Parses [raw] as a GS1 element string (optionally with a symbology
  /// identifier such as `]d2`, or in the human-readable `(01)…` form) or a
  /// GS1 Digital Link URI. Returns null for anything else, including plain
  /// EAN/UPC barcodes, codes without a valid GTIN, and invalid dates.
  ///
  /// [now] anchors the century of two-digit years (GS1 sliding window).
  static Gs1Code? parse(String raw, {DateTime? now}) {
    final input = raw.trim();
    if (input.isEmpty) return null;
    final reference = now ?? DateTime.now();
    final elements = _isUri(input)
        ? _parseDigitalLink(input)
        : input.startsWith('(')
        ? _parseBracketed(input)
        : _parseElementString(input);
    if (elements == null) return null;
    return _fromElements(elements, reference);
  }

  static bool _isUri(String input) =>
      input.startsWith('http://') || input.startsWith('https://');

  static Gs1Code? _fromElements(Map<String, String> ai, DateTime now) {
    final gtin = ai['01'];
    if (gtin == null || !_validGtin(gtin)) return null;
    DateTime? date(String key) {
      final value = ai[key];
      return value == null ? null : _parseDate(value, now);
    }

    final dates = {
      for (final key in ['17', '15', '16']) key: date(key),
    };
    final time = ai['7003'];
    final expiryTime = time == null ? null : _parseDateTime(time, now);
    // A date element that is present but unreadable makes the code unusable.
    if (dates.entries.any((e) => ai.containsKey(e.key) && e.value == null) ||
        (time != null && expiryTime == null)) {
      return null;
    }
    return Gs1Code(
      gtin: gtin,
      lot: ai['10'],
      expiry: dates['17'],
      expiryTime: expiryTime,
      bestBefore: dates['15'],
      sellBy: dates['16'],
    );
  }

  // ---------------------------------------------------------------------------
  // Element strings

  static const _symbologyIds = [']d2', ']Q3', ']C1', ']e0', ']J1'];

  /// Data lengths of the predefined fixed-length AIs, by their first two
  /// digits (GS1 General Specifications, figure 7.8.5-2).
  static const _fixedDataLength = {
    '00': 18,
    '01': 14,
    '02': 14,
    '03': 14,
    '04': 16,
    '11': 6,
    '12': 6,
    '13': 6,
    '14': 6,
    '15': 6,
    '16': 6,
    '17': 6,
    '18': 6,
    '19': 6,
    '20': 2,
    '31': 6,
    '32': 6,
    '33': 6,
    '34': 6,
    '35': 6,
    '36': 6,
    '41': 13,
  };

  static const _twoDigitAis = {
    '00',
    '01',
    '02',
    '03',
    '04',
    '10',
    '11',
    '12',
    '13',
    '15',
    '16',
    '17',
    '20',
    '21',
    '22',
    '30',
    '37',
    '90',
    '91',
    '92',
    '93',
    '94',
    '95',
    '96',
    '97',
    '98',
    '99',
  };
  static const _threeDigitPrefixes = {'23', '24', '25', '40', '41', '42', '71'};

  static int? _aiLength(String prefix) {
    if (_twoDigitAis.contains(prefix)) return 2;
    if (_threeDigitPrefixes.contains(prefix)) return 3;
    // Remaining defined AIs start with these and have four digits.
    const fourDigitPrefixes = {
      '31',
      '32',
      '33',
      '34',
      '35',
      '36',
      '39',
      '43',
      '70',
      '72',
      '80',
      '81',
      '82',
    };
    return fourDigitPrefixes.contains(prefix) ? 4 : null;
  }

  static Map<String, String>? _parseElementString(String input) {
    var data = input;
    var marked = false;
    for (final id in _symbologyIds) {
      if (data.startsWith(id)) {
        data = data.substring(id.length);
        marked = true;
        break;
      }
    }
    if (data.startsWith(_groupSeparator)) {
      data = data.substring(1);
      marked = true;
    }
    // Unmarked input must at least open with a GTIN element; a plain EAN-13
    // or UPC is too short to hold one, so it is never mistaken for GS1.
    if (!marked && !(data.startsWith('01') && data.length >= 16)) return null;

    final elements = <String, String>{};
    var i = 0;
    while (i < data.length) {
      if (data[i] == _groupSeparator) {
        i++;
        continue;
      }
      if (i + 2 > data.length) return null;
      final prefix = data.substring(i, i + 2);
      final aiLength = _aiLength(prefix);
      if (aiLength == null || i + aiLength > data.length) return null;
      final ai = data.substring(i, i + aiLength);
      if (!_digitsOnly(ai)) return null;
      i += aiLength;

      final fixed = _fixedDataLength[prefix] ?? (ai == '7003' ? 10 : null);
      final String value;
      if (fixed != null) {
        if (i + fixed > data.length) return null;
        value = data.substring(i, i + fixed);
        i += fixed;
      } else {
        final end = data.indexOf(_groupSeparator, i);
        value = data.substring(i, end < 0 ? data.length : end);
        i = end < 0 ? data.length : end + 1;
      }
      if (value.isEmpty) return null;
      elements[ai] = value;
    }
    return elements.isEmpty ? null : elements;
  }

  static final _bracketed = RegExp(r'\((\d{2,4})\)([^(]*)');

  static Map<String, String>? _parseBracketed(String input) {
    final elements = <String, String>{};
    var consumed = 0;
    for (final match in _bracketed.allMatches(input)) {
      if (match.start != consumed) return null;
      consumed = match.end;
      final value = match.group(2)!.trim();
      if (value.isEmpty) return null;
      elements[match.group(1)!] = value;
    }
    return consumed == input.length && elements.isNotEmpty ? elements : null;
  }

  // ---------------------------------------------------------------------------
  // Digital Link

  static Map<String, String>? _parseDigitalLink(String input) {
    final uri = Uri.tryParse(input);
    if (uri == null || uri.host.isEmpty) return null;
    try {
      return _digitalLinkElements(uri);
    } on FormatException {
      return null;
    }
  }

  static Map<String, String>? _digitalLinkElements(Uri uri) {
    final segments = uri.pathSegments;
    final start = segments.indexOf('01');
    if (start < 0 || (segments.length - start).isOdd) return null;
    final elements = <String, String>{};
    for (var i = start; i + 1 < segments.length; i += 2) {
      elements[segments[i]] = segments[i + 1];
    }
    final gtin = elements['01'];
    if (gtin == null || !_digitsOnly(gtin)) return null;
    if (![8, 12, 13, 14].contains(gtin.length)) return null;
    elements['01'] = gtin.padLeft(14, '0');
    for (final entry in uri.queryParameters.entries) {
      if (_digitsOnly(entry.key)) elements[entry.key] = entry.value;
    }
    return elements;
  }

  // ---------------------------------------------------------------------------
  // Values

  static bool _digitsOnly(String value) =>
      value.isNotEmpty && value.codeUnits.every((c) => c >= 48 && c <= 57);

  /// GS1 Mod-10 check digit over a 14-digit GTIN.
  static bool _validGtin(String gtin) {
    if (gtin.length != 14 || !_digitsOnly(gtin)) return false;
    var sum = 0;
    for (var i = 0; i < 13; i++) {
      final digit = gtin.codeUnitAt(12 - i) - 48;
      sum += i.isEven ? digit * 3 : digit;
    }
    return (10 - sum % 10) % 10 == gtin.codeUnitAt(13) - 48;
  }

  /// Four-digit year for [yy] per the GS1 sliding window: up to 50 years
  /// ahead, otherwise in the past.
  static int _year(int yy, DateTime now) {
    final century = now.year - now.year % 100;
    final diff = yy - now.year % 100;
    if (diff >= 51) return century - 100 + yy;
    if (diff <= -50) return century + 100 + yy;
    return century + yy;
  }

  /// YYMMDD; day 00 means the last day of the month.
  static DateTime? _parseDate(String value, DateTime now) {
    if (value.length != 6 || !_digitsOnly(value)) return null;
    final year = _year(int.parse(value.substring(0, 2)), now);
    final month = int.parse(value.substring(2, 4));
    final day = int.parse(value.substring(4, 6));
    if (month < 1 || month > 12) return null;
    final lastDay = DateTime(year, month + 1, 0).day;
    if (day > lastDay) return null;
    return DateTime(year, month, day == 0 ? lastDay : day);
  }

  /// YYMMDDHHMM.
  static DateTime? _parseDateTime(String value, DateTime now) {
    if (value.length != 10 || !_digitsOnly(value)) return null;
    final date = _parseDate(value.substring(0, 6), now);
    final hour = int.parse(value.substring(6, 8));
    final minute = int.parse(value.substring(8, 10));
    if (date == null || value.substring(4, 6) == '00') return null;
    if (hour > 23 || minute > 59) return null;
    return DateTime(date.year, date.month, date.day, hour, minute);
  }
}
