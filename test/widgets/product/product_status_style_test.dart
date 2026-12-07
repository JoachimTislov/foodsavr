import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:foodsavr/models/product_model.dart';
import 'package:foodsavr/widgets/product/product_status_style.dart';

import '../../support/localized_app.dart';

void main() {
  setUpAll(setUpLocalizedApp);

  final now = DateTime(2026, 3, 10, 12);

  Product expiringOn(DateTime date, {bool estimated = false}) => Product(
    id: '1',
    name: 'Milk',
    description: '',
    userId: 'user-1',
    expiries: [
      ExpiryEntry(quantity: 1, expirationDate: date, estimated: estimated),
    ],
  );

  test('maps each status to a scheme color and an icon', () {
    final scheme = ColorScheme.fromSeed(seedColor: Colors.green);
    expect(ProductStatus.fresh.getColor(scheme), scheme.primary);
    expect(ProductStatus.expiringSoon.getColor(scheme), scheme.tertiary);
    expect(ProductStatus.expired.getColor(scheme), scheme.error);
    expect(ProductStatus.fresh.getIcon(), Icons.check_circle_outline);
    expect(ProductStatus.expiringSoon.getIcon(), Icons.warning_amber_rounded);
    expect(ProductStatus.expired.getIcon(), Icons.error_outline);
  });

  testWidgets('describes status, friendly text and labels in English', (
    tester,
  ) async {
    late Map<String, String> texts;
    await pumpLocalized(
      tester,
      Builder(
        builder: (context) {
          texts = {
            'fresh': ProductStatus.fresh.getMessage(),
            'expired': expiringOn(
              DateTime(2026, 3, 9),
            ).getFriendlyStatus(now: now),
            'compact': expiringOn(
              DateTime(2026, 3, 9),
            ).getFriendlyStatus(compact: true, now: now),
            'today': expiringOn(
              DateTime(2026, 3, 10),
            ).getFriendlyStatus(now: now),
            'days': expiringOn(
              DateTime(2026, 3, 13),
            ).getFriendlyStatus(now: now),
            'confirmed': ExpiryEntry(
              quantity: 1,
              expirationDate: DateTime(2026, 3, 13),
            ).label('Mar 13'),
            'estimated': ExpiryEntry(
              quantity: 1,
              expirationDate: DateTime(2026, 3, 13),
              estimated: true,
            ).label('Mar 13'),
          };
          return const SizedBox();
        },
      ),
    );

    expect(texts['fresh'], 'product.status_fresh'.tr());
    expect(texts['expired'], 'product.status_expired'.tr());
    expect(texts['compact'], 'product.status_compact_exp'.tr());
    expect(texts['today'], 'product.status_today'.tr());
    expect(
      texts['days'],
      'product.status_days_remaining'.tr(namedArgs: {'days': '3'}),
    );
    expect(texts['confirmed'], 'Mar 13');
    expect(texts['estimated'], contains('Mar 13'));
    expect(texts['estimated'], isNot('Mar 13'));
  });
}
