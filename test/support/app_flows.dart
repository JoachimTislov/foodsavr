import 'package:foodsavr/service_locator.dart';
import 'package:foodsavr/utils/collection_create_flow.dart';
import 'package:foodsavr/utils/dashboard_actions.dart';
import 'package:foodsavr/utils/product_add_helper.dart';
import 'package:foodsavr/utils/sign_out_flow.dart';

/// Registers the app's flows lazily over the services a test registered, so a
/// view under test resolves them as `main.dart` would. A flow resolves its own
/// dependencies only when the test exercises it.
void registerAppFlows() {
  getIt
    ..registerLazySingleton(() => CollectionCreateFlow(getIt(), getIt()))
    ..registerLazySingleton(
      () => ProductAddHelper(getIt(), getIt(), getIt(), getIt()),
    )
    ..registerLazySingleton(() => DashboardActions(getIt(), getIt(), getIt()))
    ..registerLazySingleton(() => SignOutFlow(getIt(), getIt()));
}
