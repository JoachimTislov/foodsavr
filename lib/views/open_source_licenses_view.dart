import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:logger/logger.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../service_locator.dart';
import '../services/license_catalog.dart';
import '../widgets/common/app_breadcrumbs.dart';
import '../widgets/common/content_constraint.dart';
import '../widgets/common/empty_state_widget.dart';
import '../widgets/common/master_detail_layout.dart';
import '../widgets/settings/license_list.dart';
import '../widgets/settings/license_text_viewer.dart';

/// Searchable reader for bundled Dart and Flutter license notices.
///
/// [LicenseRegistry.licenses] is subscribed only when this view opens.
class OpenSourceLicensesView extends StatefulWidget {
  final Stream<LicenseEntry> Function() loadLicenses;
  final String? packageName;

  const OpenSourceLicensesView({
    super.key,
    this.loadLicenses = _defaultLicenses,
    this.packageName,
  });

  static Stream<LicenseEntry> _defaultLicenses() => LicenseRegistry.licenses;

  @override
  State<OpenSourceLicensesView> createState() => _OpenSourceLicensesViewState();
}

class _OpenSourceLicensesViewState extends State<OpenSourceLicensesView> {
  final _search = TextEditingController();
  List<PackageLicense>? _packages;
  Object? _error;
  String _query = '';
  String? _spdx;
  String? _selected;
  bool _compactDetail = false;
  String? _version;

  @override
  void initState() {
    super.initState();
    _selected = widget.packageName;
    _compactDetail = widget.packageName != null;
    _load();
    _loadVersion();
  }

  @override
  void didUpdateWidget(covariant OpenSourceLicensesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.packageName != oldWidget.packageName) {
      _selected = widget.packageName ?? _selected;
      _compactDetail = widget.packageName != null;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final packages = await LicenseCatalog.load(widget.loadLicenses());
      if (!mounted) return;
      setState(() {
        _packages = packages;
        _error = null;
        _selected ??= packages.isEmpty ? null : packages.first.name;
      });
    } catch (error, stack) {
      if (getIt.isRegistered<Logger>()) {
        getIt<Logger>().e(
          'Failed to load bundled licenses',
          error: error,
          stackTrace: stack,
        );
      }
      if (!mounted) return;
      setState(() => _error = error);
    }
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) setState(() => _version = info.version);
    } catch (_) {
      // The subtitle still names the package count without a version.
    }
  }

  List<PackageLicense> get _visible {
    final packages = _packages ?? const <PackageLicense>[];
    return LicenseCatalog.filter(packages, query: _query, spdx: _spdx);
  }

  PackageLicense? get _selectedLicense {
    final packages = _packages;
    if (packages == null || _selected == null) return null;
    for (final package in packages) {
      if (package.name == _selected) return package;
    }
    return null;
  }

  void _openPackage(String name) {
    final split = MasterDetailLayout.isSplit(context);
    final router = GoRouter.maybeOf(context);
    if (!split && router != null) {
      router.go('/settings/licenses/${Uri.encodeComponent(name)}');
      return;
    }
    setState(() {
      _selected = name;
      if (!split) _compactDetail = true;
    });
  }

  void _closeDetail() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go('/settings/licenses');
      return;
    }
    setState(() => _compactDetail = false);
  }

  @override
  Widget build(BuildContext context) {
    context.locale;
    final split = MasterDetailLayout.isSplit(context);
    final drilledIn = !split && _compactDetail && _selectedLicense != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          drilledIn ? _selectedLicense!.name : 'settings.licenses.title'.tr(),
          textAlign: TextAlign.center,
        ),
        centerTitle: true,
        leading: drilledIn && !AppBreadcrumbs.handlesBack(context)
            ? BackButton(onPressed: _closeDetail)
            : null,
        automaticallyImplyLeading: false,
      ),
      body: _body(split: split, drilledIn: drilledIn),
    );
  }

  Widget _body({required bool split, required bool drilledIn}) {
    if (_error != null) {
      return EmptyStateWidget(
        icon: Icons.error_outline,
        title: 'settings.licenses.loadError'.tr(),
      );
    }
    final packages = _packages;
    if (packages == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (drilledIn) {
      return LicenseTextViewer(license: _selectedLicense!);
    }

    final visible = _visible;
    final list = LicenseList(
      packages: packages,
      visible: visible,
      selected: split ? _selected : null,
      showChevron: !split,
      version: _version,
      search: _search,
      spdx: _spdx,
      onQueryChanged: (value) => setState(() => _query = value),
      onSpdxSelected: (value) => setState(() => _spdx = value),
      onOpen: _openPackage,
    );

    if (!split) {
      return ContentConstraint(child: list);
    }

    final detail = _selectedLicense;
    return MasterDetailLayout(
      master: list,
      detail: detail == null
          ? EmptyStateWidget(
              icon: Icons.policy_outlined,
              title: 'settings.licenses.select'.tr(),
            )
          : LicenseTextViewer(license: detail),
    );
  }
}
