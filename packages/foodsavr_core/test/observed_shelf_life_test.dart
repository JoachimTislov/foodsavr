import 'package:foodsavr_core/foodsavr_core.dart';
import 'package:test/test.dart';

void main() {
  group('ObservedShelfLife', () {
    test('adds a calendar day across the fall clock change', () {
      final registered = DateTime(2026, 10, 25, 0, 30);
      expect(
        ObservedShelfLife.expiryDate(registered, 1),
        DateTime(2026, 10, 26),
      );
      expect(
        ObservedShelfLife.expiryDate(DateTime.utc(2026, 12, 31, 22), 1),
        DateTime.utc(2027, 1, 1),
      );
    });

    test('a sample counts calendar days and ignores the time of day', () {
      expect(
        ObservedShelfLife.sample(
          registeredAt: DateTime(2026, 3, 28, 23, 30),
          expiresAt: DateTime(2026, 4, 4, 1),
        ),
        7,
      );
    });

    test('a unit registered after its date gives no sample', () {
      expect(
        ObservedShelfLife.sample(
          registeredAt: DateTime(2026, 5, 2),
          expiresAt: DateTime(2026, 5, 1),
        ),
        isNull,
      );
    });

    test('a unit registered on its expiry day counts as zero days', () {
      expect(
        ObservedShelfLife.sample(
          registeredAt: DateTime(2026, 6, 1, 8),
          expiresAt: DateTime(2026, 6, 1, 23),
        ),
        0,
      );
    });

    test('the median averages the middle values for an even count', () {
      expect(ObservedShelfLife.median([9, 3, 7]), 7);
      expect(ObservedShelfLife.median([10, 4, 6, 12]), 8);
      expect(ObservedShelfLife.median([9, 4]), 6);
      expect(ObservedShelfLife.median([0, 5, 9]), 5);
      expect(ObservedShelfLife.median(const []), isNull);
      expect(ObservedShelfLife.median(const [-3, -1]), isNull);
    });

    test('recording keeps the latest samples only', () {
      var samples = <int>[];
      for (var day = 1; day <= ObservedShelfLife.maxSamples + 2; day++) {
        samples = ObservedShelfLife.record(samples, day);
      }

      expect(samples, hasLength(ObservedShelfLife.maxSamples));
      expect(samples.first, 3);
      expect(samples.last, ObservedShelfLife.maxSamples + 2);
    });
  });
}
