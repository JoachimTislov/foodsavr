import 'package:flutter/services.dart' show rootBundle;

/// The bundled user-facing changelog. Each section is headed `## YYYY-MM-DD`,
/// the date the changes were made, with the newest section first.
class Changelog {
  static final dateHeading = RegExp(
    r'^## (\d{4}-\d{2}-\d{2})$',
    multiLine: true,
  );

  static String assetPathFor(String languageCode) =>
      'assets/changelog/${languageCode == 'nb' ? 'nb' : 'en'}.md';

  static Future<String> load(String languageCode) =>
      rootBundle.loadString(assetPathFor(languageCode));

  /// Replaces the date in each section heading with [format]'s output.
  static String formatDates(String text, String Function(DateTime) format) =>
      text.replaceAllMapped(
        dateHeading,
        (match) => '## ${format(DateTime.parse(match.group(1)!))}',
      );
}
