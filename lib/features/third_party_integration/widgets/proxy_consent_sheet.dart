import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:foodsavr/constants/adaptive_layout.dart';
import 'package:foodsavr/constants/material3_config.dart';

/// Plain-language proxy transparency disclosure shown before enabling
/// server-backed credential storage or handing store tokens off to the BFF.
class ProxyConsentSheet extends StatelessWidget {
  const ProxyConsentSheet({
    super.key,
    required this.bffHost,
    required this.sheet,
  });

  final String bffHost;
  final bool sheet;

  /// Resolves to `true` only when the user explicitly confirms server sync.
  static Future<bool> show(
    BuildContext context, {
    required String bffHost,
  }) async {
    final confirmed = WindowSize.of(context).isCompact
        ? await showModalBottomSheet<bool>(
            context: context,
            isScrollControlled: true,
            showDragHandle: true,
            builder: (_) => ProxyConsentSheet(bffHost: bffHost, sheet: true),
          )
        : await showDialog<bool>(
            context: context,
            builder: (_) => ProxyConsentSheet(bffHost: bffHost, sheet: false),
          );
    return confirmed == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final hostArgs = {'host': bffHost};

    final title = Text('settings.integrations.proxyConsent.title'.tr());
    final intro = Text('settings.integrations.proxyConsent.intro'.tr());

    final points = <(IconData, String)>[
      (
        Icons.verified_user_outlined,
        'settings.integrations.proxyConsent.pointAccess'.tr(),
      ),
      (
        Icons.dns_outlined,
        'settings.integrations.proxyConsent.pointHost'.tr(namedArgs: hostArgs),
      ),
      (
        Icons.delete_sweep_outlined,
        'settings.integrations.proxyConsent.pointControl'.tr(),
      ),
      (
        Icons.qr_code_2_outlined,
        'settings.integrations.proxyConsent.pointOptional'.tr(),
      ),
    ];

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DefaultTextStyle.merge(
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
          child: intro,
        ),
        const SizedBox(height: Material3Config.spacing16),
        for (final (index, (icon, text)) in points.indexed) ...[
          if (index > 0) const SizedBox(height: Material3Config.spacing12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 20, color: colorScheme.primary),
              const SizedBox(width: Material3Config.spacing12),
              Expanded(child: Text(text, style: textTheme.bodyMedium)),
            ],
          ),
        ],
      ],
    );

    final confirm = FilledButton(
      onPressed: () => Navigator.of(context).pop(true),
      child: Text('settings.integrations.proxyConsent.confirm'.tr()),
    );
    final cancel = TextButton(
      onPressed: () => Navigator.of(context).pop(false),
      child: Text('common.cancel'.tr()),
    );

    if (!sheet) {
      return AlertDialog(
        title: title,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: SingleChildScrollView(child: body),
        ),
        actions: [cancel, confirm],
      );
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Material3Config.spacing24,
          0,
          Material3Config.spacing24,
          Material3Config.spacing24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DefaultTextStyle.merge(style: textTheme.titleLarge, child: title),
            const SizedBox(height: Material3Config.spacing8),
            Flexible(child: SingleChildScrollView(child: body)),
            const SizedBox(height: Material3Config.spacing20),
            confirm,
            const SizedBox(height: Material3Config.spacing8),
            cancel,
          ],
        ),
      ),
    );
  }
}
