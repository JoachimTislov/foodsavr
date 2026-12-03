import 'package:flutter/material.dart';

/// An item card in selection mode: a tap anywhere toggles it, and the card's
/// own controls are off.
class SelectableItem extends StatelessWidget {
  final bool selected;
  final VoidCallback onToggle;
  final Widget child;

  const SelectableItem({
    super.key,
    required this.selected,
    required this.onToggle,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: InkWell(
      onTap: onToggle,
      child: Row(
        children: [
          Checkbox(value: selected, onChanged: (_) => onToggle()),
          Expanded(child: IgnorePointer(child: child)),
        ],
      ),
    ),
  );
}
