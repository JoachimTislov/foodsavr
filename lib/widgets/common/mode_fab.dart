import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../constants/material3_config.dart';
import '../../utils/app_theme.dart';

/// Count badge tone on a ModeFab menu row.
enum ModeFabCountTone { caution, error }

/// One destination in the [ModeFab] menu.
class ModeFabItem {
  final String id;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int? count;
  final ModeFabCountTone? tone;
  final bool secondary;

  const ModeFabItem({
    required this.id,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.count,
    this.tone,
    this.secondary = false,
  });
}

/// Floating mode switcher for compact and medium windows.
///
/// Hidden by the parent when one or fewer modes remain, or when Functionality
/// turns the mode button off. [peek] tucks the pill to a 48px icon.
class ModeFab extends StatelessWidget {
  static const double height = AppSizes.controlLarge;
  static const double peekSize = AppSizes.iconBox;
  static const Key fabKey = Key('mode-fab');
  static const Key hideKey = Key('mode-fab-hide');

  final List<ModeFabItem> items;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final bool peek;
  final bool open;
  final VoidCallback? onPeekTap;
  final ValueChanged<bool>? onOpenChanged;
  final VoidCallback? onHide;
  final bool dockLeft;

  const ModeFab({
    super.key,
    required this.items,
    required this.selectedId,
    required this.onSelected,
    this.peek = false,
    this.open = false,
    this.onPeekTap,
    this.onOpenChanged,
    this.onHide,
    this.dockLeft = false,
  });

  ModeFabItem get _active =>
      items.where((item) => item.id == selectedId).firstOrNull ?? items.first;

  void _toggle() {
    if (peek && !open) {
      onPeekTap?.call();
      return;
    }
    onOpenChanged?.call(!open);
  }

  /// Always opens the mode menu: a scroll peek restores the full pill first,
  /// then the switcher opens. Bound to long-press so both one-click (tap) and
  /// hold (long-press) open the menu.
  void _openMenu() {
    if (peek && !open) onPeekTap?.call();
    onOpenChanged?.call(true);
  }

  void _select(String id) {
    onOpenChanged?.call(false);
    onSelected(id);
  }

  @override
  Widget build(BuildContext context) {
    if (items.length <= 1) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    final active = _active;
    final tucked = peek && !open;
    final primary = [
      for (final item in items)
        if (!item.secondary) item,
    ];
    final secondary = [
      for (final item in items)
        if (item.secondary) item,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: dockLeft
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        if (open) ...[
          _ModeFabMenu(
            primary: primary,
            secondary: secondary,
            selectedId: active.id,
            onSelected: _select,
            onHide: onHide == null
                ? null
                : () {
                    onOpenChanged?.call(false);
                    onHide?.call();
                  },
          ),
          const SizedBox(height: Material3Config.spacing12),
        ],
        _ModeFabButton(
          open: open,
          peek: tucked,
          icon: open ? Icons.close : active.selectedIcon,
          label: open ? 'modeFab.close'.tr() : active.label,
          tooltip: open
              ? 'modeFab.close'.tr()
              : 'modeFab.switchModeCurrent'.tr(
                  namedArgs: {'mode': active.label},
                ),
          colors: colors,
          onPressed: _toggle,
          onLongPress: _openMenu,
        ),
      ],
    );
  }
}

class _ModeFabButton extends StatelessWidget {
  final bool open;
  final bool peek;
  final IconData icon;
  final String label;
  final String tooltip;
  final ColorScheme colors;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  const _ModeFabButton({
    required this.open,
    required this.peek,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.colors,
    required this.onPressed,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final background = open ? colors.primary : colors.primaryContainer;
    final foreground = open ? colors.onPrimary : colors.onPrimaryContainer;
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: Material(
          key: ModeFab.fabKey,
          color: background,
          elevation: Material3Config.elevationLevel3,
          borderRadius: BorderRadius.circular(Material3Config.radiusLarge),
          child: InkWell(
            onTap: onPressed,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(Material3Config.radiusLarge),
            child: AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              child: Container(
                height: ModeFab.height,
                width: peek ? ModeFab.peekSize : null,
                padding: EdgeInsets.symmetric(
                  horizontal: peek ? 0 : Material3Config.spacing16,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, color: foreground, size: 22),
                    if (!peek) ...[
                      const SizedBox(width: Material3Config.spacing8),
                      Text(
                        label,
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: foreground,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (!open) ...[
                        const SizedBox(width: Material3Config.spacing4),
                        Icon(Icons.unfold_more, color: foreground, size: 18),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ModeFabMenu extends StatelessWidget {
  final List<ModeFabItem> primary;
  final List<ModeFabItem> secondary;
  final String selectedId;
  final ValueChanged<String> onSelected;
  final VoidCallback? onHide;

  const _ModeFabMenu({
    required this.primary,
    required this.secondary,
    required this.selectedId,
    required this.onSelected,
    this.onHide,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      elevation: Material3Config.elevationLevel3,
      borderRadius: BorderRadius.circular(Material3Config.radiusLarge),
      child: SizedBox(
        width: AppSizes.railExtendedWidth,
        child: Padding(
          padding: const EdgeInsets.all(Material3Config.spacing8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _ModeFabHead(label: 'modeFab.switchMode'.tr()),
              for (final item in primary)
                _ModeFabOption(
                  item: item,
                  selected: item.id == selectedId,
                  onTap: () => onSelected(item.id),
                ),
              if (secondary.isNotEmpty) ...[
                const Divider(height: Material3Config.spacing12),
                _ModeFabHead(label: 'modeFab.moreViews'.tr()),
                for (final item in secondary)
                  _ModeFabOption(
                    item: item,
                    selected: item.id == selectedId,
                    onTap: () => onSelected(item.id),
                  ),
              ],
              if (onHide != null) ...[
                const Divider(height: Material3Config.spacing12),
                _ModeFabHideTile(onTap: onHide!),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeFabHead extends StatelessWidget {
  final String label;

  const _ModeFabHead({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Material3Config.spacing12,
        Material3Config.spacing4,
        Material3Config.spacing12,
        Material3Config.spacing6,
      ),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          letterSpacing: 0.8,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _ModeFabOption extends StatelessWidget {
  final ModeFabItem item;
  final bool selected;
  final VoidCallback onTap;

  const _ModeFabOption({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final foreground = selected
        ? colors.onSecondaryContainer
        : colors.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Material3Config.radiusMedium),
        child: Container(
          constraints: const BoxConstraints(minHeight: AppSizes.iconBox),
          padding: const EdgeInsets.symmetric(
            horizontal: Material3Config.spacing12,
          ),
          decoration: BoxDecoration(
            color: selected ? colors.secondaryContainer : null,
            borderRadius: BorderRadius.circular(Material3Config.radiusMedium),
          ),
          child: Row(
            children: [
              Icon(
                selected ? item.selectedIcon : item.icon,
                size: 20,
                color: foreground,
              ),
              const SizedBox(width: Material3Config.spacing12),
              Expanded(
                child: Text(
                  item.label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: foreground,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
              ),
              if (item.count != null)
                _ModeFabCount(item: item, selected: selected),
              SizedBox(
                width: 18,
                child: selected
                    ? Icon(Icons.check, size: 18, color: foreground)
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom entry of the open [ModeFab] menu that hides the floating button.
class _ModeFabHideTile extends StatelessWidget {
  final VoidCallback onTap;

  const _ModeFabHideTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = 'modeFab.hideModeButton'.tr();
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        key: ModeFab.hideKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(Material3Config.radiusMedium),
        child: Container(
          constraints: const BoxConstraints(minHeight: AppSizes.iconBox),
          padding: const EdgeInsets.symmetric(
            horizontal: Material3Config.spacing12,
          ),
          child: Row(
            children: [
              Icon(
                Icons.visibility_off_outlined,
                size: 20,
                color: colors.onSurface,
              ),
              const SizedBox(width: Material3Config.spacing12),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: colors.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ModeFabCount extends StatelessWidget {
  final ModeFabItem item;
  final bool selected;

  const _ModeFabCount({required this.item, required this.selected});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tone = selected ? null : item.tone;
    final background = switch (tone) {
      ModeFabCountTone.caution => colors.tertiaryContainer,
      ModeFabCountTone.error => colors.errorContainer,
      null => colors.surfaceContainerHighest,
    };
    final foreground = switch (tone) {
      ModeFabCountTone.caution => colors.onTertiaryContainer,
      ModeFabCountTone.error => colors.onErrorContainer,
      null => selected ? colors.onSecondaryContainer : colors.onSurfaceVariant,
    };
    return Container(
      margin: const EdgeInsets.only(right: Material3Config.spacing8),
      padding: const EdgeInsets.symmetric(horizontal: 7),
      constraints: const BoxConstraints(minWidth: 22, minHeight: 20),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(Material3Config.radiusExtraLarge),
      ),
      alignment: Alignment.center,
      child: Text(
        '${item.count}',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
