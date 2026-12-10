import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'purchase_history_lines.dart';

/// One purchase history row: name, when, source, and spend when known.
///
/// The row has no buy-again, suggestion, or add-to-list action.
class PurchaseHistoryTile extends StatelessWidget {
  const PurchaseHistoryTile({super.key, required this.line});

  final PurchaseHistoryLine line;

  @override
  Widget build(BuildContext context) {
    final when = DateFormat.yMMMd(
      context.locale.toString(),
    ).add_Hm().format(line.purchasedAt.toLocal());
    final source = switch (line.origin) {
      PurchaseHistoryOrigin.receipt => 'purchaseHistory.source.receipt'.tr(),
      PurchaseHistoryOrigin.store =>
        line.store ?? 'purchaseHistory.source.store'.tr(),
    };
    final spend = line.spendLabel;
    return ListTile(
      leading: Icon(
        line.origin == PurchaseHistoryOrigin.receipt
            ? Icons.receipt_long_outlined
            : Icons.storefront_outlined,
      ),
      title: Text(line.name),
      subtitle: Text(when),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [Text(source), if (spend != null) Text(spend)],
      ),
    );
  }
}
