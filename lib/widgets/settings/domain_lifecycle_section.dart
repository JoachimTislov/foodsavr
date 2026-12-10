import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../contracts/domain_lifecycle.dart';
import 'settings_icon.dart';
import 'settings_row_subtitle.dart';
import 'settings_row_title.dart';
import 'settings_section.dart';

/// Lets the user pause and resume the domains they control (ADR 0013).
///
/// A paused domain keeps its reads working and queues what callers wanted to
/// change, so pausing never loses data. The modes persist through the
/// [DomainLifecycle] and take effect on the next write.
class DomainLifecycleSection extends StatefulWidget {
  const DomainLifecycleSection({super.key, required this.lifecycle});

  final DomainLifecycle lifecycle;

  @override
  State<DomainLifecycleSection> createState() => _DomainLifecycleSectionState();
}

class _DomainLifecycleSectionState extends State<DomainLifecycleSection> {
  /// The user-configurable domains, in display order, with their icons.
  static const List<(String, IconData)> domains = [
    ('inventory', Icons.inventory_2_outlined),
    ('history', Icons.history),
    ('suggestions', Icons.lightbulb_outlined),
    ('insights', Icons.insights_outlined),
  ];

  /// Blocks a second toggle while a mode change is still persisting.
  bool _busy = false;

  Future<void> _setMode(String domainId, DomainMode mode) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await widget.lifecycle.setMode(domainId, mode);
    } catch (_) {
      messenger.showSnackBar(
        SnackBar(content: Text('settings.behavior.syncError'.tr())),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Rebuilds the translated labels when the language changes.
    context.locale;
    return SettingsSection(
      title: 'settings.domains.title'.tr(),
      children: [
        for (final (domainId, icon) in domains) _domainTile(domainId, icon),
      ],
    );
  }

  /// The domain's translated name.
  static String _labelOf(String domainId) => switch (domainId) {
    'inventory' => 'settings.domains.inventory'.tr(),
    'history' => 'settings.domains.history'.tr(),
    'suggestions' => 'settings.domains.suggestions'.tr(),
    'insights' => 'settings.domains.insights'.tr(),
    _ => domainId,
  };

  /// The mode's translated name.
  static String _modeLabel(DomainMode mode) => switch (mode) {
    DomainMode.active => 'settings.domains.modeActive'.tr(),
    DomainMode.paused => 'settings.domains.modePaused'.tr(),
    DomainMode.disabled => 'settings.domains.modeDisabled'.tr(),
  };

  Widget _domainTile(String domainId, IconData icon) {
    final lifecycle = widget.lifecycle;
    final mode = lifecycle.modeOf(domainId);
    final isActive = mode == DomainMode.active;
    final isDisabled = mode == DomainMode.disabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: ValueKey('domain-$domainId'),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          secondary: SettingsIcon(icon),
          title: SettingsRowTitle(_labelOf(domainId)),
          subtitle: SettingsRowSubtitle(_modeLabel(mode)),
          value: isActive,
          onChanged: _busy || isDisabled
              ? null
              : (active) => _setMode(
                  domainId,
                  active ? DomainMode.active : DomainMode.paused,
                ),
        ),
        if (domainId == 'inventory' && !isDisabled)
          Padding(
            padding: const EdgeInsets.only(left: 72, right: 16, bottom: 8),
            child: SettingsRowSubtitle('settings.domains.inventoryNote'.tr()),
          ),
      ],
    );
  }
}
