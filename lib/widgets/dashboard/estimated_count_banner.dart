import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// How many items have an estimated expiry date.
///
/// It belongs inside the section that summarizes those items. A dashboard
/// column must not carry it as a card between titled sections.
class EstimatedCountBanner extends StatelessWidget {
  final int count;
  final VoidCallback onReview;

  const EstimatedCountBanner({
    super.key,
    required this.count,
    required this.onReview,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: ListTile(
        title: Text(
          'batchExpiry.estimatedCount'.tr(
            namedArgs: {'count': count.toString()},
          ),
        ),
        onTap: onReview,
      ),
    );
  }
}
