import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Mechanical checks for the UI guidelines in specs/user-stories.md.
void main() {
  final widgets = Directory('lib/widgets')
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .toList();

  List<String> matches(RegExp pattern) => [
    for (final file in widgets)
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
}
