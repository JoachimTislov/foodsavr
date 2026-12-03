import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';

/// A labelled figure above a bar filling [value] / [largest] of the width.
class UsageBar extends StatelessWidget {
  final String label;
  final int value;
  final int largest;
  final Color color;

  const UsageBar({
    super.key,
    required this.label,
    required this.value,
    required this.largest,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: Material3Config.spacing4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label: $value', style: Theme.of(context).textTheme.bodySmall),
          ExcludeSemantics(
            child: FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: value / largest,
              child: Container(
                height: Material3Config.spacing8,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(Material3Config.spacing4),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
