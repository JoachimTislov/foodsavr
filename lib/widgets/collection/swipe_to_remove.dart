import 'package:flutter/material.dart';

/// Removes the list row [child] when it is swiped away. [onRemove] must take
/// the row out of the list at once. The widget needs a key unique to the row.
class SwipeToRemove extends StatelessWidget {
  final bool enabled;
  final VoidCallback onRemove;
  final Widget child;

  const SwipeToRemove({
    required Key super.key,
    required this.enabled,
    required this.onRemove,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final icon = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Icon(Icons.delete_outline, color: colorScheme.onErrorContainer),
    );
    return Dismissible(
      key: ValueKey(('swipe', key)),
      direction: enabled ? DismissDirection.horizontal : DismissDirection.none,
      onDismissed: (_) => onRemove(),
      background: ColoredBox(
        color: colorScheme.errorContainer,
        child: Align(alignment: Alignment.centerLeft, child: icon),
      ),
      secondaryBackground: ColoredBox(
        color: colorScheme.errorContainer,
        child: Align(alignment: Alignment.centerRight, child: icon),
      ),
      child: child,
    );
  }
}
