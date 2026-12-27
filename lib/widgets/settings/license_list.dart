import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../services/license_catalog.dart';
import '../common/empty_state_widget.dart';
import 'license_filter_bar.dart';
import 'license_row.dart';

/// Package list with search, SPDX chips, and a result count subtitle.
class LicenseList extends StatelessWidget {
  final List<PackageLicense> packages;
  final List<PackageLicense> visible;
  final String? selected;
  final bool showChevron;
  final String? version;
  final TextEditingController search;
  final String? spdx;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<String?> onSpdxSelected;
  final ValueChanged<String> onOpen;

  const LicenseList({
    super.key,
    required this.packages,
    required this.visible,
    required this.selected,
    required this.showChevron,
    required this.version,
    required this.search,
    required this.spdx,
    required this.onQueryChanged,
    required this.onSpdxSelected,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Text(
            version == null
                ? 'settings.licenses.subtitle'.tr(
                    namedArgs: {'count': '${packages.length}'},
                  )
                : 'settings.licenses.subtitleVersion'.tr(
                    namedArgs: {
                      'count': '${packages.length}',
                      'version': version!,
                    },
                  ),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        LicenseFilterBar(
          controller: search,
          onQueryChanged: onQueryChanged,
          selectedSpdx: spdx,
          spdxCounts: LicenseCatalog.spdxCounts(packages),
          totalCount: packages.length,
          onSpdxSelected: onSpdxSelected,
        ),
        Expanded(
          child: visible.isEmpty
              ? EmptyStateWidget(
                  icon: Icons.search_off,
                  title: 'settings.licenses.empty'.tr(),
                )
              : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final license = visible[index];
                    return LicenseRow(
                      license: license,
                      selected: license.name == selected,
                      showChevron: showChevron,
                      onTap: () => onOpen(license.name),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
