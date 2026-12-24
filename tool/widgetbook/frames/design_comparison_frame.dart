import 'package:flutter/material.dart';
import 'package:foodsavr/ui/adaptive_layout.dart';
import 'package:foodsavr/ui/material3_config.dart';
import 'package:widgetbook/widgetbook.dart';

import 'render_image.dart';

/// Viewing mode for [DesignComparisonFrame].
enum ComparisonViewMode {
  sideBySide('Side-by-side'),
  liveOnly('Live widget only'),
  targetOnly('Target design only'),
  diffOverlay('Diff overlay (50%)');

  const ComparisonViewMode(this.label);

  final String label;
}

/// Optional inherited override for [DesignComparisonFrame] (used by smoke tests
/// or stories that need a fixed comparison mode).
class DesignComparisonModeScope extends InheritedWidget {
  const DesignComparisonModeScope({
    super.key,
    required this.mode,
    required super.child,
  });

  final ComparisonViewMode mode;

  static ComparisonViewMode? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DesignComparisonModeScope>()
      ?.mode;

  @override
  bool updateShouldNotify(DesignComparisonModeScope oldWidget) =>
      mode != oldWidget.mode;
}

/// Renders a live `WIDGET` (`lib/...`) alongside its target `PAGE` render in
/// `design/renders/pages/...` so spacing, typography, hierarchy, and copy
/// drift remain visible during every PR.
class DesignComparisonFrame extends StatefulWidget {
  const DesignComparisonFrame({
    super.key,
    required this.widgetPath,
    required this.targetSubdir,
    required this.child,
    this.modeOverride,
  });

  /// Source path badge shown for the live Flutter widget (e.g. `lib/views/dashboard_view.dart`).
  final String widgetPath;

  /// Directory under `design/renders/pages/` holding `screen*.png`.
  final String targetSubdir;

  /// Live Flutter widget under review.
  final Widget child;

  /// Optional mode override bypassing the Widgetbook knob.
  final ComparisonViewMode? modeOverride;

  /// Candidate relative paths ordered by best match for [windowSize] and
  /// [brightness].
  static List<String> candidateRenderPaths({
    required String targetSubdir,
    required WindowSize windowSize,
    required Brightness brightness,
  }) {
    final isDark = brightness == Brightness.dark;
    final filenames = switch (windowSize) {
      WindowSize.expanded => [
        if (isDark) 'screen_expanded_dark.png',
        'screen_expanded.png',
        if (isDark) 'screen_medium_dark.png',
        'screen_medium.png',
        'screen.png',
      ],
      WindowSize.medium => [
        if (isDark) 'screen_medium_dark.png',
        'screen_medium.png',
        'screen.png',
      ],
      WindowSize.compact => [if (isDark) 'screen_dark.png', 'screen.png'],
    };
    return [for (final name in filenames) '$targetSubdir/$name'];
  }

  @override
  State<DesignComparisonFrame> createState() => _DesignComparisonFrameState();
}

class _DesignComparisonFrameState extends State<DesignComparisonFrame> {
  String? _resolvedRelativePath;

  void _onResolvedPath(String path) {
    if (_resolvedRelativePath == path || !mounted) return;
    setState(() {
      _resolvedRelativePath = path;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hasWidgetbook =
        context.dependOnInheritedWidgetOfExactType<WidgetbookScope>() != null;
    final scopedOverride = DesignComparisonModeScope.maybeOf(context);
    final mode =
        widget.modeOverride ??
        scopedOverride ??
        (hasWidgetbook
            ? context.knobs.object.dropdown<ComparisonViewMode>(
                label: 'Comparison view',
                options: ComparisonViewMode.values,
                initialOption: ComparisonViewMode.sideBySide,
                labelBuilder: (value) => value.label,
              )
            : ComparisonViewMode.liveOnly);

    final theme = Theme.of(context);
    final windowSize = WindowSize.of(context);
    final viewportSize = MediaQuery.sizeOf(context);
    final candidates = DesignComparisonFrame.candidateRenderPaths(
      targetSubdir: widget.targetSubdir,
      windowSize: windowSize,
      brightness: theme.brightness,
    );
    final syncSource = resolveTargetRenderSync(
      candidateRelativePaths: candidates,
    );
    final activeRelative =
        syncSource?.relativePath ??
        (candidates.contains(_resolvedRelativePath)
            ? _resolvedRelativePath!
            : candidates.first);
    final activeFullPath = '$renderAssetPrefix$activeRelative';

    Widget buildTargetPane({required BoxFit fit}) {
      return buildTargetRenderImage(
        candidateRelativePaths: candidates,
        fit: fit,
        alignment: Alignment.topCenter,
        onResolvedPath: _onResolvedPath,
        fallbackBuilder: (activePath) =>
            _MissingRenderPlaceholder(path: '$renderAssetPrefix$activePath'),
      );
    }

    Widget buildScrollableTargetPane() {
      return ColoredBox(
        color: theme.scaffoldBackgroundColor,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: constraints.maxWidth,
                minHeight: constraints.maxHeight,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: SizedBox(
                  width: constraints.maxWidth,
                  child: buildTargetPane(fit: BoxFit.fitWidth),
                ),
              ),
            ),
          ),
        ),
      );
    }

    switch (mode) {
      case ComparisonViewMode.liveOnly:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PaneHeader(
              badge: 'WIDGET',
              label: widget.widgetPath,
              tooltip: widget.widgetPath,
              badgeBackground: theme.colorScheme.primary.withValues(
                alpha: 0.12,
              ),
              badgeForeground: theme.colorScheme.primary,
            ),
            Expanded(child: widget.child),
          ],
        );

      case ComparisonViewMode.targetOnly:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PaneHeader(
              badge: 'PAGE',
              label: activeRelative,
              tooltip: activeFullPath,
              badgeBackground: theme.colorScheme.secondary.withValues(
                alpha: 0.12,
              ),
              badgeForeground: theme.colorScheme.secondary,
            ),
            Expanded(child: buildScrollableTargetPane()),
          ],
        );

      case ComparisonViewMode.diffOverlay:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PaneHeader(
              badge: 'DIFF 50%',
              label: '${widget.widgetPath}  vs  $activeRelative',
              tooltip: '${widget.widgetPath} vs $activeFullPath',
              badgeBackground: theme.colorScheme.tertiary.withValues(
                alpha: 0.14,
              ),
              badgeForeground: theme.colorScheme.tertiary,
            ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  widget.child,
                  IgnorePointer(
                    child: Opacity(
                      opacity: 0.5,
                      child: ClipRect(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: SizedBox(
                            width: double.infinity,
                            child: buildTargetPane(fit: BoxFit.fitWidth),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );

      case ComparisonViewMode.sideBySide:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PaneHeader(
                          badge: 'WIDGET',
                          label: widget.widgetPath,
                          tooltip: widget.widgetPath,
                          badgeBackground: theme.colorScheme.primary.withValues(
                            alpha: 0.12,
                          ),
                          badgeForeground: theme.colorScheme.primary,
                        ),
                        Expanded(
                          child: ClipRect(
                            child: FittedBox(
                              fit: BoxFit.contain,
                              alignment: Alignment.topCenter,
                              child: SizedBox(
                                width: viewportSize.width,
                                height: viewportSize.height,
                                child: widget.child,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.7,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PaneHeader(
                          badge: 'PAGE',
                          label: activeRelative,
                          tooltip: activeFullPath,
                          badgeBackground: theme.colorScheme.secondary
                              .withValues(alpha: 0.12),
                          badgeForeground: theme.colorScheme.secondary,
                        ),
                        Expanded(child: buildScrollableTargetPane()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
    }
  }
}

class _PaneHeader extends StatelessWidget {
  const _PaneHeader({
    required this.badge,
    required this.label,
    required this.tooltip,
    required this.badgeBackground,
    required this.badgeForeground,
  });

  final String badge;
  final String label;
  final String tooltip;
  final Color badgeBackground;
  final Color badgeForeground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final headerSurface = theme.brightness == Brightness.light
        ? Colors.white
        : theme.colorScheme.surface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: headerSurface,
        border: Border(
          bottom: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
          ),
        ),
      ),
      child: Row(
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: badgeBackground,
              borderRadius: BorderRadius.circular(4),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              child: Text(
                badge,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: badgeForeground,
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Tooltip(
              message: tooltip,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MissingRenderPlaceholder extends StatelessWidget {
  const _MissingRenderPlaceholder({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cardSurface = theme.brightness == Brightness.light
        ? Colors.white
        : theme.colorScheme.surfaceContainerLow;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cardSurface,
          borderRadius: BorderRadius.circular(
            Material3Config.radiusDesktopMedium,
          ),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.8),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.image_outlined,
              size: 28,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 8),
            Text(
              'Target render preview unavailable in this bundle',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(
              path,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
