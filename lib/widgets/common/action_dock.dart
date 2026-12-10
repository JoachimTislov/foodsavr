import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../models/action_edge.dart';

/// Groups [actions] on one edge and gives [content] the rest of the row.
///
/// The actions stay one cluster, so a control never sits between content
/// (#804). [ActionDock.wrap] is the same edge for a group that may break
/// onto another line.
class ActionDock extends StatelessWidget {
  const ActionDock({
    super.key,
    required this.edge,
    required this.content,
    required this.actions,
    this.spacing = Material3Config.spacing8,
  }) : wrap = false;

  const ActionDock.wrap({
    super.key,
    required this.edge,
    required this.actions,
    this.spacing = Material3Config.spacing8,
  }) : content = null,
       wrap = true;

  final ActionEdge edge;
  final Widget? content;
  final List<Widget> actions;
  final double spacing;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    if (wrap) {
      return Align(
        alignment: _alignment,
        child: Wrap(
          alignment: _wrapAlignment,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: spacing,
          runSpacing: spacing,
          children: actions,
        ),
      );
    }
    final body = content ?? const SizedBox.shrink();
    if (actions.isEmpty) {
      return Row(children: [Expanded(child: body)]);
    }
    // The cluster keeps its own width and sits on the outer end of its slot,
    // so a short group is flush with the edge and a long label can still
    // ellipsize instead of pushing its sibling off screen.
    final cluster = Flexible(
      child: Align(
        alignment: _alignment,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) SizedBox(width: spacing),
              Flexible(child: actions[i]),
            ],
          ],
        ),
      ),
    );
    final gap = SizedBox(width: spacing);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (edge == ActionEdge.leading) ...[cluster, gap],
        Expanded(child: body),
        if (edge == ActionEdge.trailing) ...[gap, cluster],
      ],
    );
  }

  AlignmentGeometry get _alignment => switch (edge) {
    ActionEdge.trailing => AlignmentDirectional.centerEnd,
    ActionEdge.leading => AlignmentDirectional.centerStart,
  };

  WrapAlignment get _wrapAlignment => switch (edge) {
    ActionEdge.trailing => WrapAlignment.end,
    ActionEdge.leading => WrapAlignment.start,
  };
}
