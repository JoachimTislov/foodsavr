import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:widgetbook/widgetbook.dart';

/// Synchronizes Widgetbook's [LocalizationAddon] selection with [EasyLocalization]
/// so `.tr()` calls and `context.locale` update immediately inside stories.
class AppLocalizationAddon extends LocalizationAddon {
  AppLocalizationAddon({
    required super.locales,
    required super.localizationsDelegates,
    super.initialLocale,
  });

  @override
  Widget buildUseCase(BuildContext context, Widget child, Locale setting) {
    return super.buildUseCase(
      context,
      _EasyLocalizationSync(targetLocale: setting, child: child),
      setting,
    );
  }
}

class _EasyLocalizationSync extends StatefulWidget {
  const _EasyLocalizationSync({
    required this.targetLocale,
    required this.child,
  });

  final Locale targetLocale;
  final Widget child;

  @override
  State<_EasyLocalizationSync> createState() => _EasyLocalizationSyncState();
}

class _EasyLocalizationSyncState extends State<_EasyLocalizationSync> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncIfNeeded();
  }

  @override
  void didUpdateWidget(covariant _EasyLocalizationSync oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetLocale != widget.targetLocale) {
      _syncIfNeeded();
    }
  }

  void _syncIfNeeded() {
    final easy = EasyLocalization.of(context);
    if (easy == null || easy.locale == widget.targetLocale) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final current = EasyLocalization.of(context);
      if (current != null && current.locale != widget.targetLocale) {
        current.setLocale(widget.targetLocale);
      }
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
