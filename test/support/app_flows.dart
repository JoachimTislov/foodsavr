import 'package:foodsavr/app/route_intents.dart';
import 'package:foodsavr/app/shell_intent_routes.dart';
import 'package:foodsavr/controllers/collection_preferences_controller.dart';
import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/services/bought_items_service.dart';
import 'package:foodsavr/services/camera_capability.dart';
import 'package:foodsavr/services/camera_permission_service.dart';
import 'package:foodsavr/services/camera_preference_service.dart';
import 'package:foodsavr/services/data_export_service.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/utils/expiry_capture.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/utils/shelf_life.dart';
import 'package:foodsavr/utils/sign_out_flow.dart';
import 'package:foodsavr/utils/user_error.dart';
import 'package:foodsavr/widgets/collection/quick_import_shopping_dialog.dart';
import 'package:logger/logger.dart';

/// Registers the app's flows lazily over the services a test registered, so a
/// view under test resolves them as `main.dart` would. A flow resolves its own
/// dependencies only when the test exercises it. Shared services the test did
/// not register get their production defaults, with a silent logger, so call
/// it after the test's own registrations.
void registerAppFlows() {
  void ensure<T extends Object>(T Function() create) {
    if (!getIt.isRegistered<T>()) getIt.registerLazySingleton<T>(create);
  }

  ensure<Logger>(() => Logger(level: Level.off));
  ensure(() => CollectionPreferencesController(getIt(), getIt(), getIt()));
  ensure(() => ExpiryCapture(getIt(), getIt()));
  ensure(CameraPreferenceService.new);
  ensure(() => CameraPermissionService(getIt()));
  ensure(() => CameraCapability(getIt(), getIt()));
  ensure(() => UserErrors(getIt()));
  ensure(ShelfLifeService.new);
  ensure(() => BoughtItemsService(getIt(), getIt(), getIt()));
  ensure(() => DataExportService(getIt(), getIt()));
  ensure<IntentRoutes>(ShellIntentRoutes.new);
  ensure(() => CollectionCreateFlow(getIt(), getIt(), getIt(), getIt()));
  ensure(
    () => ProductAddHelper(
      getIt(),
      getIt(),
      getIt(),
      getIt(),
      getIt(),
      getIt(),
      getIt<IntentRoutes>(),
    ),
  );
  ensure(() => DashboardActions(getIt(), getIt()));
  ensure(() => SignOutFlow(getIt(), getIt()));
  ensure(() => QuickImportShopping(getIt(), getIt(), getIt()));
}
