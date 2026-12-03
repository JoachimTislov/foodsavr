import 'package:flutter/material.dart';

/// An item card in selection mode: a tap anywhere toggles it, and the card's
/// own controls are off. Screen readers get [label] and the selection only.
class SelectableItem extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onToggle;
  final Widget child;

  const SelectableItem({
    super.key,
    required this.label,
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
          Expanded(
            child: Semantics(
              label: label,
              child: ExcludeSemantics(
                child: ExcludeFocus(child: IgnorePointer(child: child)),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
