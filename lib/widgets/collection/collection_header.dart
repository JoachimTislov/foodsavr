import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import '../../models/action_edge.dart';
import '../../models/collection_model.dart';
import '../../utils/collection_types.dart';
import '../common/action_dock.dart';

/// Header widget for collection detail view. The title is edited in place:
/// tapping it opens a text field that saves on Enter or blur and cancels on
/// Escape.
class CollectionHeader extends StatefulWidget {
  final Collection collection;
  final int productCount;

  /// Saves a new name. A blank or unchanged name needs no call.
  final Future<void> Function(String name)? onRename;

  /// Opens the title in edit mode, with its text selected.
  final bool startEditing;
  final VoidCallback? onDelete;

  /// Shows a back button, for a pushed page without breadcrumbs.
  final VoidCallback? onBack;

  /// Docked on [actionEdge]. On a compact window it sits on the line under
  /// the title, opposite the count, so the controls stay tappable. On a
  /// wider window it shares the title line.
  final Widget? trailing;

  /// Which edge [trailing] docks to. Trailing unless the user prefers leading.
  final ActionEdge actionEdge;

  const CollectionHeader({
    super.key,
    required this.collection,
    required this.productCount,
    this.onRename,
    this.startEditing = false,
    this.onDelete,
    this.onBack,
    this.trailing,
    this.actionEdge = ActionEdge.trailing,
  });

  @override
  State<CollectionHeader> createState() => _CollectionHeaderState();
}

class _CollectionHeaderState extends State<CollectionHeader> {
  late final TextEditingController _controller;
  final FocusNode _focus = FocusNode();
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.collection.name);
    _focus.addListener(_onFocusChanged);
    if (widget.startEditing && widget.onRename != null) _startEditing();
  }

  @override
  void dispose() {
    _focus
      ..removeListener(_onFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _startEditing() {
    final name = widget.collection.name;
    _editing = true;
    _controller.value = TextEditingValue(
      text: name,
      selection: TextSelection(baseOffset: 0, extentOffset: name.length),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _editing) _focus.requestFocus();
    });
  }

  void _onFocusChanged() {
    if (!_focus.hasFocus && _editing) _commit();
  }

  void _commit() {
    final name = _controller.text.trim();
    setState(() => _editing = false);
    if (name == widget.collection.name) return;
    if (name.isEmpty && widget.collection.type != CollectionType.shoppingList) {
      return;
    }
    widget.onRename?.call(name);
  }

  String get _displayTitle {
    if (widget.collection.type == CollectionType.shoppingList &&
        widget.collection.name.trim().isEmpty) {
      return 'collection.defaultShoppingListName'.tr();
    }
    return widget.collection.name;
  }

  /// Placeholder for the empty title field while creating or renaming.
  /// Shopping lists fall back to their default name, so it stays visible
  /// before committing.
  String get _titleHint {
    if (widget.collection.type == CollectionType.shoppingList) {
      return 'collection.defaultShoppingListName'.tr();
    }
    return 'collection.titleHint'.tr();
  }

  void _cancel() => setState(() => _editing = false);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final titleStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w600,
      color: colorScheme.onSurface,
    );
    final description = widget.collection.description;

    final Widget title = _editing
        ? Focus(
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape) {
                _cancel();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: _controller,
              focusNode: _focus,
              style: titleStyle,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _commit(),
              decoration: InputDecoration(
                isDense: true,
                border: const UnderlineInputBorder(),
                hintText: _titleHint,
              ),
            ),
          )
        : Tooltip(
            message: 'a11y.editCollection'.tr(),
            child: InkWell(
              onTap: widget.onRename == null
                  ? null
                  : () => setState(_startEditing),
              child: Text(
                _displayTitle,
                style: titleStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          );

    final count = Text(
      'collection.items_count'.tr(
        namedArgs: {'count': widget.productCount.toString()},
      ),
      style: theme.textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w600,
        color: colorScheme.primary,
      ),
    );

    // Without breadcrumbs, the header names the section the user is in.
    final compact = WindowSize.of(context).isCompact;
    final sectionLabel = compact
        ? switch (widget.collection.type) {
            CollectionType.inventory => 'dashboard.myInventory'.tr(),
            CollectionType.shoppingList => 'dashboard.shoppingList'.tr(),
          }
        : null;

    final back = widget.onBack == null
        ? null
        : IconButton(
            icon: Icon(Icons.arrow_back, color: colorScheme.onSurface),
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onPressed: widget.onBack,
          );
    final delete = widget.onDelete == null
        ? null
        : IconButton(
            icon: Icon(Icons.delete_outline, color: colorScheme.onSurface),
            tooltip: 'a11y.deleteCollection'.tr(),
            onPressed: widget.onDelete,
          );

    final trailing = widget.trailing;
    // A phone cannot fit the title, the count and a trailing control on one
    // line without pushing a control off screen. Wider windows can.
    final Widget controls = compact && trailing != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  ?back,
                  Expanded(child: title),
                  ?delete,
                ],
              ),
              Padding(
                padding: EdgeInsets.only(
                  left: back == null ? 0 : kMinInteractiveDimension,
                ),
                child: ActionDock(
                  edge: widget.actionEdge,
                  spacing: Material3Config.spacing12,
                  content: Align(
                    alignment: widget.actionEdge == ActionEdge.leading
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    child: count,
                  ),
                  actions: [trailing],
                ),
              ),
            ],
          )
        : Row(
            children: [
              ?back,
              Expanded(
                child: ActionDock(
                  edge: widget.actionEdge,
                  spacing: Material3Config.spacing8,
                  content: Row(
                    children: [
                      Flexible(child: title),
                      const SizedBox(width: Material3Config.spacing8),
                      count,
                    ],
                  ),
                  actions: [?trailing],
                ),
              ),
              ?delete,
            ],
          );

    return Padding(
      padding: EdgeInsets.only(
        left: back == null
            ? Material3Config.spacing16
            : Material3Config.spacing4,
        top: MediaQuery.paddingOf(context).top + Material3Config.spacing4,
        right: Material3Config.spacing8,
        bottom: Material3Config.spacing4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sectionLabel != null)
            Padding(
              padding: EdgeInsets.only(
                left: back == null ? 0 : kMinInteractiveDimension,
              ),
              child: Text(
                sectionLabel,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          controls,
          if (description != null && description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: Material3Config.spacing4),
              child: Text(
                description,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
