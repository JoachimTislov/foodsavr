import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import '../../constants/adaptive_layout.dart';
import '../../constants/material3_config.dart';
import '../../utils/app_theme.dart';
import 'lettmat_logo.dart';

/// One entry of [AppNavigationRail].
class AppNavigationRailItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const AppNavigationRailItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
}

/// Material 3 navigation rail. With [extended] the labels sit beside the icons
/// and the brand mark heads the rail. [moreItems] sit under a More heading
/// after [items]. [footerItems] are slim icon buttons at the bottom, such as
/// settings; their indices follow [items] and [moreItems]. [bottom] sits
/// just above them, for the wide-window task bar.
///
/// Unlike [NavigationRail], each destination is exposed to assistive
/// technology as a tab.
class AppNavigationRail extends StatelessWidget {
  static const double collapsedWidth = AppSizes.railWidth;
  static const double extendedWidth = AppSizes.railExtendedWidth;

  final List<AppNavigationRailItem> items;
  final List<AppNavigationRailItem> moreItems;
  final List<AppNavigationRailItem> footerItems;
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final bool extended;

  /// Heading above [moreItems] when that list is not empty.
  final String? moreLabel;

  /// Controls at the bottom of the rail, above [footerItems].
  final Widget? bottom;

  const AppNavigationRail({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.moreItems = const [],
    this.moreLabel,
    this.footerItems = const [],
    this.extended = false,
    this.bottom,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      // The sidebar meets the window's top edge and the content divider
      // with a square top-right corner (#1243).
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.only(topRight: Radius.zero),
      ),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: extended ? extendedWidth : collapsedWidth,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (extended) const _RailBrand(),
              Padding(
                padding: const EdgeInsets.all(Material3Config.spacing12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      role: SemanticsRole.tabBar,
                      explicitChildNodes: true,
                      container: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < items.length; i++)
                            _railTab(i, items[i]),
                        ],
                      ),
                    ),
                    if (moreItems.isNotEmpty) ...[
                      const Divider(height: Material3Config.spacing16),
                      if (extended && moreLabel != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            Material3Config.spacing12,
                            Material3Config.spacing4,
                            Material3Config.spacing12,
                            Material3Config.spacing8,
                          ),
                          child: Text(
                            moreLabel!.toUpperCase(),
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  letterSpacing: 0.8,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                          ),
                        ),
                      Semantics(
                        role: SemanticsRole.tabBar,
                        explicitChildNodes: true,
                        container: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < moreItems.length; i++)
                              _railTab(items.length + i, moreItems[i]),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Spacer(),
              if (bottom != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Material3Config.spacing12,
                  ),
                  child: bottom,
                ),
              if (footerItems.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(Material3Config.spacing12),
                  child: Flex(
                    direction: extended ? Axis.horizontal : Axis.vertical,
                    mainAxisSize: MainAxisSize.min,
                    spacing: Material3Config.spacing8,
                    children: [
                      for (var i = 0; i < footerItems.length; i++)
                        _RailFooterButton(
                          item: footerItems[i],
                          selected:
                              items.length + moreItems.length + i ==
                              selectedIndex,
                          onTap: () => onDestinationSelected(
                            items.length + moreItems.length + i,
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _railTab(int index, AppNavigationRailItem item) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Material3Config.spacing12),
      child: MergeSemantics(
        child: Semantics(
          role: SemanticsRole.tab,
          selected: index == selectedIndex,
          child: _RailDestination(
            item: item,
            selected: index == selectedIndex,
            extended: extended,
            onTap: () => onDestinationSelected(index),
          ),
        ),
      ),
    );
  }
}

/// A slim, labeled icon button at the bottom of the rail.
class _RailFooterButton extends StatelessWidget {
  final AppNavigationRailItem item;
  final bool selected;
  final VoidCallback onTap;

  const _RailFooterButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final icon = Icon(selected ? item.selectedIcon : item.icon);
    // IconButton already exposes one button. An outer Semantics node becomes
    // a second button with the same name once a settings breadcrumb exists.
    if (!selected) {
      return IconButton(icon: icon, tooltip: item.label, onPressed: onTap);
    }
    return IconButton.filledTonal(
      isSelected: true,
      icon: icon,
      selectedIcon: Icon(item.selectedIcon),
      tooltip: item.label,
      onPressed: onTap,
    );
  }
}

class _RailBrand extends StatelessWidget {
  const _RailBrand();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Material3Config.spacing24,
        Material3Config.spacing16,
        Material3Config.spacing24,
        Material3Config.spacing8,
      ),
      child: Row(
        children: [
          // The name beside the mark already labels the brand.
          const ExcludeSemantics(child: LettMatLogo(size: 32)),
          const SizedBox(width: Material3Config.spacing12),
          Expanded(
            child: Text(
              'brand.name'.tr(),
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _RailDestination extends StatefulWidget {
  final AppNavigationRailItem item;
  final bool selected;
  final bool extended;
  final VoidCallback onTap;

  const _RailDestination({
    required this.item,
    required this.selected,
    required this.extended,
    required this.onTap,
  });

  @override
  State<_RailDestination> createState() => _RailDestinationState();
}

class _RailDestinationState extends State<_RailDestination> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final focusColor = AppTheme.focusRingColorFor(theme.brightness);
    final isDesktop = AdaptiveLayout.isDesktop(context);
    final extendedRadius = isDesktop
        ? Material3Config.radiusDesktopLarge
        : Material3Config.radiusExtraLarge;
    final collapsedRadius = isDesktop
        ? Material3Config.radiusDesktopLarge
        : Material3Config.radiusLarge;

    final iconColor = widget.selected
        ? colors.onSecondaryContainer
        : colors.onSurfaceVariant;
    final labelStyle = theme.textTheme.labelMedium?.copyWith(
      color: widget.selected ? colors.onSurface : colors.onSurfaceVariant,
      fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
    );
    final icon = Icon(
      widget.selected ? widget.item.selectedIcon : widget.item.icon,
      color: iconColor,
    );

    final content = widget.extended
        ? Container(
            height: AppSizes.controlLarge,
            padding: const EdgeInsets.symmetric(
              horizontal: Material3Config.spacing16,
            ),
            decoration: _indicator(colors, focusColor, extendedRadius),
            child: Row(
              children: [
                icon,
                const SizedBox(width: Material3Config.spacing12),
                Expanded(
                  child: Text(
                    widget.item.label,
                    style: labelStyle,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          )
        : Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: AppSizes.controlLarge,
                height: 32,
                alignment: Alignment.center,
                decoration: _indicator(colors, focusColor, collapsedRadius),
                child: icon,
              ),
              const SizedBox(height: Material3Config.spacing4),
              Text(
                widget.item.label,
                style: labelStyle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          );

    return InkWell(
      onTap: widget.onTap,
      mouseCursor: SystemMouseCursors.click,
      onHover: (hovered) {
        if (_isHovered != hovered) {
          setState(() => _isHovered = hovered);
        }
      },
      onFocusChange: (focused) {
        if (_isFocused != focused) {
          setState(() => _isFocused = focused);
        }
      },
      customBorder: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          widget.extended ? extendedRadius : collapsedRadius,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: widget.extended ? 0 : Material3Config.spacing4,
        ),
        child: content,
      ),
    );
  }

  BoxDecoration _indicator(
    ColorScheme colors,
    Color focusColor,
    double radius,
  ) {
    final backgroundColor = widget.selected
        ? colors.secondaryContainer
        : _isHovered
        ? colors.onSurface.withValues(alpha: 0.06)
        : null;
    final border = _isFocused
        ? Border.all(color: focusColor, width: Material3Config.focusRingWidth)
        : _isHovered && !widget.selected
        ? Border.all(color: colors.outlineVariant)
        : null;

    return BoxDecoration(
      color: backgroundColor,
      border: border,
      borderRadius: BorderRadius.circular(radius),
    );
  }
}
