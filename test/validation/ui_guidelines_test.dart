import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Mechanical checks for the UI guidelines in specs/user-stories.md.
void main() {
  final widgets = Directory('lib/widgets')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .toList();
  final sources = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .toList();

  List<String> matches(RegExp pattern) => [
    for (final file in widgets)
      for (final match in pattern.allMatches(file.readAsStringSync()))
        '${file.path}: ${match[0]}',
  ];

  List<String> matchesIn(RegExp pattern, List<File> files) => [
    for (final file in files)
      for (final match in pattern.allMatches(file.readAsStringSync()))
        '${file.path}: ${match[0]}',
  ];

  // Smaller literals are gaps, strokes and glyph boxes.
  const large = r'([4-9]\d|[1-9]\d{2,})(\.\d+)?\b';

  test('box dimensions of 40 dp or more come from AppSizes', () {
    const argument = r'\b((min|max)?([Ww]idth|[Hh]eight)|dimension)\s*:\s*';
    const constant =
        r'\bconst\s+(double\s+)?\w*([Ww]idth|[Hh]eight|Size|Target|Dimension)'
        r'\w*\s*=\s*';

    expect(matches(RegExp('$argument$large')), isEmpty);
    expect(matches(RegExp('$constant$large')), isEmpty);
    expect(
      matches(
        RegExp(
          r'\bSize(\.(fromHeight|fromWidth|square))?\(\s*([\d.]+\s*,\s*)?'
          '$large',
        ),
      ),
      isEmpty,
    );
  });

  test('product icon boxes of 40 dp or more come from AppSizes', () {
    expect(
      matches(
        RegExp('ProductIcon(\\.fromProduct)?\\([^;]{0,200}?\\bsize:\\s*$large'),
      ),
      isEmpty,
    );
    expect(matches(RegExp('this\\.size\\s*=\\s*$large')), isEmpty);
  });

  test('add buttons inside a text field come from InlineSubmitField', () {
    final offenders = matches(
      RegExp(r'suffixIcon\s*:[^;]{0,200}?Icons\.add\b'),
    ).where((match) => !match.contains('inline_submit_field.dart'));
    expect(offenders, isEmpty);
  });

  // Layout and interaction rules (#803).

  test('tooltips do not duplicate a visible chip label', () {
    // A tooltip on a control whose own label already shows the same text is
    // redundant (#803, rule 1).
    final offenders = [
      for (final file in sources)
        for (final match in RegExp(
          r"tooltip:\s*'([\w.]+)'\.tr\(",
        ).allMatches(file.readAsStringSync()))
          if (RegExp(
            'label:\\s*Text\\([^;]{0,300}?' // A visible chip label nearby.
            "'${RegExp.escape(match[1]!)}'\\.tr\\(",
          ).hasMatch(file.readAsStringSync()))
            '${file.path}: ${match[0]}',
    ];
    expect(offenders, isEmpty);
  });

  test('hover and focus state never feeds a layout property', () {
    // Interaction may recolor, not move: no hover state in a size, padding or
    // margin expression (#803, rule 4).
    expect(
      matchesIn(
        RegExp(r'\b(padding|margin|width|height|dimension)\s*:[^;\n]*[Hh]over'),
        sources,
      ),
      isEmpty,
    );
  });

  test('expiry labels carry no redundant estimate prefix', () {
    // The date alone is the label; the "Anslått:"/"Estimated:" prefix is
    // redundant (#803, rule 12).
    for (final locale in ['en', 'nb']) {
      final translations = File(
        'assets/translations/$locale.json',
      ).readAsStringSync();
      expect(translations.contains('Anslått: {'), isFalse);
      expect(translations.contains('Estimated: {'), isFalse);
    }
  });
}
