import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Explains grocery-history use before the user imports or connects a store.
class GroceryImportNotice extends StatelessWidget {
  const GroceryImportNotice({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(
      'receipt.importNotice'.tr(),
      style: Theme.of(context).textTheme.bodySmall,
    ),
  );
}
