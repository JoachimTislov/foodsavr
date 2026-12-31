import 'package:flutter/material.dart';

import '../../utils/app_theme.dart';

/// The small uppercase label above a settings group, also used standalone
/// for groups that render several cards (like Functionality).
class SettingsSectionLabel extends StatelessWidget {
  final String title;

  const SettingsSectionLabel({super.key, required this.title});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 8),
      child: Text(
        title.toUpperCase(),
        style: textTheme.labelSmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

/// The one-line scope statement under a section label, stating what a choice
/// in that section does and nothing else (#1161).
class SettingsSectionScope extends StatelessWidget {
  final String text;

  const SettingsSectionScope({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(left: 8, bottom: 8),
      child: Text(
        text,
        style: textTheme.bodySmall?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// A titled card of settings rows separated by dividers.
class SettingsSection extends StatelessWidget {
  /// Width limit of the settings column on wide windows.
  static const double maxContentWidth = AppSizes.settingsWidth;

  final String title;

  /// Optional one-line scope statement shown at the top of the card (#1161).
  final String? help;
  final List<Widget> children;

  const SettingsSection({
    super.key,
    required this.title,
    this.help,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final border = colorScheme.outlineVariant.withValues(alpha: 0.1);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsSectionLabel(title: title),
        Material(
          color: colorScheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (help != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Text(
                    help!,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              for (final (i, child) in children.indexed) ...[
                if (i > 0 || help != null)
                  Divider(height: 1, indent: 56, endIndent: 16, color: border),
                child,
              ],
            ],
          ),
        ),
      ],
    );
  }
}
