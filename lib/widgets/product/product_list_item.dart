import 'package:flutter/material.dart';

import '../../models/product_model.dart';
import 'product_icon.dart';
import '../../utils/app_theme.dart';

class ProductListItem extends StatelessWidget {
  final Product product;

  const ProductListItem({super.key, required this.product});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppSizes.listRow),
        child: ListTile(
          minTileHeight: AppSizes.listRow,
          visualDensity: VisualDensity.standard,
          leading: ProductIcon.fromProduct(product, size: AppSizes.control),
          title: Text(product.name),
          subtitle: product.description.isNotEmpty
              ? Text(product.description)
              : null,
        ),
      ),
    );
  }
}
