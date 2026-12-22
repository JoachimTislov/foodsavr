import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/contracts/contracts.dart';

void main() {
  group('ProductEnrichmentHint', () {
    test('round-trips full payload through JSON', () {
      const hint = ProductEnrichmentHint(
        gtin: '7038010001234',
        shelfLifeDays: 14,
        storageTemperature: StorageTemperatureHint.chilled,
        minTempCelsius: 0.0,
        maxTempCelsius: 4.0,
        category: 'dairy',
        source: 'partner-catalog',
      );

      final restored = ProductEnrichmentHint.fromJson(hint.toJson());
      expect(restored, hint);
      expect(restored.hashCode, hint.hashCode);
      expect(restored.toJson(), {
        'gtin': '7038010001234',
        'shelfLifeDays': 14,
        'storageTemperature': 'chilled',
        'minTempCelsius': 0.0,
        'maxTempCelsius': 4.0,
        'category': 'dairy',
        'source': 'partner-catalog',
      });
    });

    test('applies default source and parses snake_case keys', () {
      final hint = ProductEnrichmentHint.fromJson({
        'gtin': '7038010009999',
        'shelf_life_days': 365,
        'storage_temperature': 'ambient',
        'min_temp_celsius': 10,
        'max_temp_celsius': 22.5,
      });

      expect(hint.gtin, '7038010009999');
      expect(hint.shelfLifeDays, 365);
      expect(hint.storageTemperature, StorageTemperatureHint.ambient);
      expect(hint.minTempCelsius, 10.0);
      expect(hint.maxTempCelsius, 22.5);
      expect(hint.source, 'bff');
    });

    test('throws FormatException on invalid shapes', () {
      expect(
        () => ProductEnrichmentHint.fromJson({'gtin': ''}),
        throwsFormatException,
      );
      expect(
        () => ProductEnrichmentHint.fromJson({'gtin': 12345}),
        throwsFormatException,
      );
      expect(
        () => ProductEnrichmentHint.fromJson({
          'gtin': '7038010001234',
          'shelfLifeDays': 0,
        }),
        throwsFormatException,
      );
      expect(
        () => ProductEnrichmentHint.fromJson({
          'gtin': '7038010001234',
          'shelfLifeDays': -3,
        }),
        throwsFormatException,
      );
      expect(
        () => ProductEnrichmentHint.fromJson({
          'gtin': '7038010001234',
          'storageTemperature': 'room_temp',
        }),
        throwsFormatException,
      );
      expect(
        () => ProductEnrichmentHint.fromJson({
          'gtin': '7038010001234',
          'minTempCelsius': 'cold',
        }),
        throwsFormatException,
      );
      expect(
        () => ProductEnrichmentHint.fromJson({
          'gtin': '7038010001234',
          'source': '',
        }),
        throwsFormatException,
      );
    });

    test('equality and hashCode distinguish different hints', () {
      const a = ProductEnrichmentHint(
        gtin: '7038010001234',
        shelfLifeDays: 7,
        storageTemperature: StorageTemperatureHint.frozen,
      );
      const b = ProductEnrichmentHint(
        gtin: '7038010001234',
        shelfLifeDays: 10,
        storageTemperature: StorageTemperatureHint.frozen,
      );

      expect(a, isNot(b));
      expect(a.hashCode, isNot(b.hashCode));
    });
  });
}
