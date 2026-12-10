import 'package:flutter/material.dart';

import 'settings_section_id.dart';
import 'settings_tile.dart';

/// The list of settings sub-sections. Tapping one opens it.
class SettingsHub extends StatelessWidget {
  final List<SettingsSectionId> sections;
  final SettingsSectionId? selected;
  final ValueChanged<SettingsSectionId> onSelect;

  const SettingsHub({
    super.key,
    required this.sections,
    required this.selected,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        for (final section in sections)
          SettingsTile(
            icon: section.icon,
            title: section.label,
            selected: section == selected,
            onTap: () => onSelect(section),
          ),
      ],
    );
  }
}
