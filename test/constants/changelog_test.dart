import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/constants/changelog.dart';

void main() {
  List<String> read(String languageCode) =>
      File(Changelog.assetPathFor(languageCode))
          .readAsLinesSync()
          .where((line) => line.isNotEmpty)
          .toList();

  for (final languageCode in ['en', 'nb']) {
    test('the $languageCode changelog has dated sections, newest first', () {
      final lines = read(languageCode);
      expect(lines.first, matches(Changelog.dateHeading));

      final dates = <String>[];
      for (final line in lines) {
        final date = Changelog.dateHeading.firstMatch(line)?.group(1);
        if (date == null) {
          expect(line, startsWith('- '));
          continue;
        }
        // DateTime.parse rolls invalid days over, so compare the round trip.
        expect(DateTime.parse(date).toIso8601String(), startsWith(date));
        dates.add(date);
      }
      expect(dates, dates.toSet().toList()..sort((a, b) => b.compareTo(a)));
    });
  }

  test('both languages list the same dates and number of changes', () {
    List<String> shape(List<String> lines) => [
      for (final line in lines) line.startsWith('- ') ? '-' : line,
    ];
    expect(shape(read('nb')), shape(read('en')));
  });

  test('formatDates replaces only the section heading dates', () {
    expect(
      Changelog.formatDates(
        '## 2026-11-28\n- Since 2026-11-01',
        (date) => '${date.day}.${date.month}',
      ),
      '## 28.11\n- Since 2026-11-01',
    );
  });
}
