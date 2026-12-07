import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../utils/collection_create_flow.dart';
import '../../utils/collection_types.dart';

/// Creates a [type] collection under a default name and opens it for renaming.
class CreateCollectionButton extends StatelessWidget {
  final CollectionType type;
  final Future<void> Function() onCreated;

  /// Renders the less prominent tonal style, for a second choice.
  final bool tonal;

  final CollectionCreateFlow createFlow;

  const CreateCollectionButton({
    super.key,
    required this.type,
    required this.onCreated,
    required this.createFlow,
    this.tonal = false,
  });

  @override
  Widget build(BuildContext context) {
    Future<void> create() async {
      final created = await createFlow.run(context, type);
      if (created != null) await onCreated();
    }

    final isShoppingList = type == CollectionType.shoppingList;
    final icon = Icon(
      isShoppingList ? Icons.add_shopping_cart : Icons.add_home_outlined,
    );
    final label = Text(
      isShoppingList
          ? 'collection.create_shopping_list'.tr()
          : 'collection.create_inventory'.tr(),
    );
    return ValueListenableBuilder<bool>(
      valueListenable: createFlow.guard.busy,
      builder: (context, busy, _) {
        final onPressed = busy ? null : create;
        final shownIcon = busy
            ? const SizedBox.square(
                dimension: 18, // Material button icon size.
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : icon;
        return tonal
            ? FilledButton.tonalIcon(
                onPressed: onPressed,
                icon: shownIcon,
                label: label,
              )
            : FilledButton.icon(
                onPressed: onPressed,
                icon: shownIcon,
                label: label,
              );
      },
    );
  }
}
