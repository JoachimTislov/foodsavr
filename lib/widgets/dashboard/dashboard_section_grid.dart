import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';

/// Dashboard sections in rows. One section in a row spans it; two share it.
///
/// Used from the medium window size up. Compact keeps a single column.
class DashboardSectionGrid extends StatelessWidget {
  final List<List<Widget>> rows;

  const DashboardSectionGrid({super.key, required this.rows});

  static const double _gap = Material3Config.spacing24;

  @override
  Widget build(BuildContext context) {
    assert(
      rows.every((row) => row.length == 1 || row.length == 2),
      'Each dashboard row holds one spanning section or two side by side.',
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cell = width <= _gap ? width : (width - _gap) / 2;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: _gap),
              if (rows[i].length == 1)
                rows[i].single
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: cell, child: rows[i][0]),
                    const SizedBox(width: _gap),
                    SizedBox(width: cell, child: rows[i][1]),
                  ],
                ),
            ],
          ],
        );
      },
    );
  }
}
