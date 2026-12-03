import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../controllers/list_query.dart';
import '../../controllers/list_query_state.dart';

/// The active sort mode as header text; tapping it picks another one.
class ListSortMenu extends StatelessWidget {
  const ListSortMenu({
    super.key,
    required this.state,
    this.showExpiry = true,
    this.color,
  });

  final ListQueryState state;
  final bool showExpiry;

  /// Defaults to the primary color; a colored header passes its own.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = this.color ?? theme.colorScheme.primary;
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) => PopupMenuButton<ListSort>(
        tooltip: 'listQuery.sort'.tr(),
        onSelected: (value) => state.update(() => state.sort = value),
        itemBuilder: (context) => [
          for (final sort in ListSort.values)
            if (showExpiry || sort != ListSort.expiry)
              CheckedPopupMenuItem(
                value: sort,
                checked: state.sort == sort,
                child: Text(_label(sort)),
              ),
        ],
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: kMinInteractiveDimension,
            minHeight: kMinInteractiveDimension,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  _label(state.sort),
                  style: theme.textTheme.labelLarge?.copyWith(color: color),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                ),
              ),
              const SizedBox(width: Material3Config.spacing2),
              Icon(Icons.arrow_drop_down, color: color),
            ],
          ),
        ),
      ),
    );
  }

  String _label(ListSort sort) => switch (sort) {
    ListSort.original => 'listQuery.original'.tr(),
    ListSort.expiry => 'listQuery.expiry'.tr(),
    ListSort.name => 'listQuery.name'.tr(),
  };
}
