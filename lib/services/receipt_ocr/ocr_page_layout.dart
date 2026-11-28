import 'dart:math';
import 'dart:ui';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

/// A price at the end of a printed row, with an optional tax group after it.
final _price = RegExp(r'^-?\d{1,5}[.,]\d{2}$');
final _taxGroup = RegExp(r'^[ABab12*]$');

/// A gap this many line heights wide starts a new column.
const _columnGap = 1.2;

typedef _Word = ({String text, Rect box});

/// Turns the browser reader's rows of words into the layout the receipt parser
/// expects from ML Kit, where names and prices are separate lines.
///
/// [page] holds `lines`, each with `words` of `text` and a `box` of left, top,
/// right and bottom, as `web/receipt_ocr.js` returns them.
RecognizedText recognizedTextFromOcrPage(Map<String, dynamic> page) {
  final lines = <TextLine>[];
  for (final row in page['lines'] as List<dynamic>) {
    final words = [
      for (final word in (row as Map<String, dynamic>)['words'] as List)
        _word(word as Map<String, dynamic>),
    ].where((word) => word.text.isNotEmpty).toList();
    if (words.isEmpty) continue;
    lines.addAll(_columns(words).map(_line));
  }
  return RecognizedText(
    text: lines.map((line) => line.text).join('\n'),
    blocks: [
      for (final line in lines)
        TextBlock(
          text: line.text,
          lines: [line],
          boundingBox: line.boundingBox,
          recognizedLanguages: const [],
          cornerPoints: line.cornerPoints,
        ),
    ],
  );
}

_Word _word(Map<String, dynamic> word) {
  final text = word['text'] as String;
  return (text: text.trim(), box: _rect(word['box'] as List));
}

Rect _rect(List<dynamic> box) {
  final [left, top, right, bottom] = [
    for (final value in box) (value as num).toDouble(),
  ];
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Splits a row at wide gaps, and always before its trailing price.
List<List<_Word>> _columns(List<_Word> words) {
  final height = words.map((w) => w.box.height).reduce(max);
  var priceStart = words.length - 1;
  if (priceStart > 0 && _taxGroup.hasMatch(words[priceStart].text)) {
    priceStart--;
  }
  if (!_price.hasMatch(words[priceStart].text)) priceStart = -1;

  final columns = [
    [words.first],
  ];
  for (var i = 1; i < words.length; i++) {
    final gap = words[i].box.left - words[i - 1].box.right;
    if (i == priceStart || gap > height * _columnGap) columns.add([]);
    columns.last.add(words[i]);
  }
  return columns;
}

TextLine _line(List<_Word> words) {
  final box = words
      .map((word) => word.box)
      .reduce((a, b) => a.expandToInclude(b));
  Point<int> point(Offset offset) =>
      Point(offset.dx.round(), offset.dy.round());
  return TextLine(
    text: words.map((word) => word.text).join(' '),
    elements: const [],
    boundingBox: box,
    recognizedLanguages: const [],
    cornerPoints: [
      point(box.topLeft),
      point(box.topRight),
      point(box.bottomRight),
      point(box.bottomLeft),
    ],
    confidence: null,
    angle: 0,
  );
}
