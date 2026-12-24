import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/features/loyalty_cards/utils/qr_encoder.dart';

import 'qr_iso18004_oracle.dart';

/// Fresh-state first-call coverage for the QR encoder.
///
/// Dart initializes top-level `final` state lazily on first access (the GF(256)
/// tables in `qr_encoder.dart`). This file contains exactly this one test so it
/// runs against untouched library state in its own isolate; it must remain the
/// only test in this file.
void main() {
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

      final decoded = decodeAndVerifyIso18004(first);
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
}
