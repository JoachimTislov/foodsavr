import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Search field and SPDX chips for the licenses list.
class LicenseFilterBar extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onQueryChanged;
  final String? selectedSpdx;
  final Map<String, int> spdxCounts;
  final int totalCount;
  final ValueChanged<String?> onSpdxSelected;

  const LicenseFilterBar({
    super.key,
    required this.controller,
    required this.onQueryChanged,
    required this.selectedSpdx,
    required this.spdxCounts,
    required this.totalCount,
    required this.onSpdxSelected,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilterChip(
                label: Text('${'settings.licenses.all'.tr()} $totalCount'),
                selected: selectedSpdx == null,
                onSelected: (_) => onSpdxSelected(null),
              ),
              for (final entry in spdxCounts.entries)
                FilterChip(
                  label: Text('${entry.key} ${entry.value}'),
                  selected: selectedSpdx == entry.key,
                  onSelected: (_) => onSpdxSelected(
                    selectedSpdx == entry.key ? null : entry.key,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            onChanged: onQueryChanged,
            decoration: InputDecoration(
              hintText: 'settings.licenses.searchHint'.tr(),
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Theme.of(context).colorScheme.surfaceContainerHigh,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
