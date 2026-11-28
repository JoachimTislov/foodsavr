import 'package:flutter/material.dart';

/// Renders the small Markdown subset used by bundled documents: `##` and `###`
/// headings, `-` or `*` bullets and `**bold**`.
class DocumentBody extends StatelessWidget {
  const DocumentBody({super.key, required this.content});

  final String content;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    final baseStyle = textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurfaceVariant,
      height: 1.5,
    );
    final boldStyle = baseStyle?.copyWith(
      fontWeight: FontWeight.w700,
      color: colorScheme.onSurface,
    );
    final headingStyle = textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      color: colorScheme.onSurface,
      height: 1.4,
    );
    final titleStyle = textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      color: colorScheme.onSurface,
      height: 1.35,
    );

    final blocks = content
        .replaceAll('\r\n', '\n')
        .split('\n')
        .map((line) => line.trim())
        .toList();

    final spans = <InlineSpan>[];
    for (var i = 0; i < blocks.length; i++) {
      final line = blocks[i];
      if (line.isEmpty) continue;
      if (spans.isNotEmpty) {
        final isHeading = line.startsWith('##');
        spans.add(TextSpan(text: isHeading ? '\n\n' : '\n'));
        final prevLine = i > 0 ? blocks[i - 1] : '';
        if (!isHeading && prevLine.isEmpty) {
          spans.add(const TextSpan(text: '\n')); // l10n-ignore
        }
      }

      if (line.startsWith('### ')) {
        spans.add(TextSpan(text: line.substring(4), style: headingStyle));
      } else if (line.startsWith('## ')) {
        spans.add(TextSpan(text: line.substring(3), style: titleStyle));
      } else if (line.startsWith('* ') || line.startsWith('- ')) {
        spans.add(TextSpan(text: '• ', style: boldStyle));
        spans.addAll(
          _parseInlineSpans(
            line.substring(2).trimLeft(),
            baseStyle: baseStyle,
            boldStyle: boldStyle,
          ),
        );
      } else {
        spans.addAll(
          _parseInlineSpans(line, baseStyle: baseStyle, boldStyle: boldStyle),
        );
      }
    }

    return SelectionArea(
      child: Text.rich(TextSpan(style: baseStyle, children: spans)),
    );
  }

  static List<InlineSpan> _parseInlineSpans(
    String text, {
    required TextStyle? baseStyle,
    required TextStyle? boldStyle,
  }) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\*\*([^*]+)\*\*');
    var cursor = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(text: text.substring(cursor, match.start), style: baseStyle),
        );
      }
      spans.add(TextSpan(text: match.group(1), style: boldStyle));
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: baseStyle));
    }
    return spans;
  }
}
