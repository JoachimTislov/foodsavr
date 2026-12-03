import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

/// One entry in an object's quick-action menu.
class QuickAction {
  final String label;
  final IconData icon;
  final VoidCallback onSelected;

  const QuickAction({
    required this.label,
    required this.icon,
    required this.onSelected,
  });
}

/// The app's quick-action standard: [child] keeps its own tap, and long-press
/// (right-click on desktop) opens a menu of [actions] where the pointer is.
/// Screen readers get the same actions as custom actions. An empty list turns
/// the gestures off.
class QuickActions extends StatelessWidget {
  final List<QuickAction> actions;
  final Widget child;

  const QuickActions({super.key, required this.actions, required this.child});

  Future<void> _showMenu(BuildContext context, Offset position) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final selected = await showMenu<QuickAction>(
      context: context,
      position: RelativeRect.fromRect(
        overlay.globalToLocal(position) & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [
        for (final action in actions)
          PopupMenuItem(
            value: action,
            child: Row(
              children: [
                Icon(action.icon),
                const SizedBox(width: 12),
                Flexible(child: Text(action.label)),
              ],
            ),
          ),
      ],
    );
    if (selected != null && context.mounted) selected.onSelected();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = actions.isNotEmpty;
    return Semantics(
      customSemanticsActions: enabled
          ? {
              for (final action in actions)
                CustomSemanticsAction(label: action.label): action.onSelected,
            }
          : null,
      child: GestureDetector(
        // The custom actions above are the accessible route; they join the
        // child's own labelled node.
        excludeFromSemantics: true,
        onLongPressStart: enabled
            ? (details) => unawaited(_showMenu(context, details.globalPosition))
            : null,
        onSecondaryTapUp: enabled
            ? (details) => unawaited(_showMenu(context, details.globalPosition))
            : null,
        // A long-press tooltip inside would win over the menu; hovering still
        // shows it.
        child: TooltipTheme(
          data: TooltipTheme.of(
            context,
          ).copyWith(triggerMode: TooltipTriggerMode.manual),
          child: child,
        ),
      ),
    );
  }
}
