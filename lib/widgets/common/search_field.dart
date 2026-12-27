import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';

import '../../utils/app_theme.dart';

class SearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const SearchField({
    super.key,
    required this.controller,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: 'product.search_hint'.tr(),
          prefixIcon: const Icon(Icons.search),
          constraints: const BoxConstraints(minHeight: AppSizes.input),
        ),
      ),
    );
  }
}
