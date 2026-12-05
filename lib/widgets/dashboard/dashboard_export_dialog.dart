import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../common/adaptive_sheet.dart';
import '../settings/data_export_section.dart';

import 'package:logger/logger.dart';

import '../../interfaces/i_auth_service.dart';
import '../../services/data_export_service.dart';

/// Exports data from a modal, so the user stays on the dashboard.
class DashboardExportDialog extends StatelessWidget {
  final DataExportService service;
  final IAuthService authService;
  final Logger logger;

  const DashboardExportDialog({
    super.key,
    required this.service,
    required this.authService,
    required this.logger,
  });

  static Future<void> show(
    BuildContext context, {
    required DataExportService service,
    required IAuthService authService,
    required Logger logger,
  }) => AdaptiveSheet.show<void>(
    context,
    builder: (_) => DashboardExportDialog(
      service: service,
      authService: authService,
      logger: logger,
    ),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'common.close'.tr(),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            child: DataExportSection(
              service: service,
              authService: authService,
              logger: logger,
            ),
          ),
        ),
      ],
    );
  }
}
