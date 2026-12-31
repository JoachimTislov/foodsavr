import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../constants/material3_config.dart';
import '../injection.dart';
import '../interfaces/i_auth_service.dart';
import '../services/stock_lookup_service.dart';
import '../widgets/inventory/stock_lookup_panel.dart';

/// Read-only single-item lookup of registered stock (#795): search by name
/// or scan one barcode in a store and see whether it is already registered,
/// with quantity and soonest expiry. Registering it stays a separate,
/// explicit action through the existing add flow.
class StockLookupView extends StatelessWidget {
  static const path = '/stock-lookup';

  const StockLookupView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('inventory.lookup.title'.tr())),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Material3Config.spacing16),
          child: StockLookupPanel(
            lookup: getIt<StockLookupService>(),
            authService: getIt<IAuthService>(),
            onAdd: () => context.go('/barcode-scan?single=1'),
          ),
        ),
      ),
    );
  }
}
