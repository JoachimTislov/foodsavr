import 'package:core/core.dart' show FoodCategory, ShelfLifeInferer;
import 'package:foodsavr/contracts/integration_capabilities.dart';
import 'package:foodsavr/contracts/product_enrichment.dart';
import 'package:foodsavr/features/third_party_integration/interfaces/i_integration_bff_client.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_availability_evaluator.dart';
import 'package:foodsavr/features/third_party_integration/services/integration_capabilities_cache.dart';
import 'package:foodsavr/services/feature_module_registry.dart';
import 'package:foodsavr/services/feature_module_resolver.dart';
import 'package:injectable/injectable.dart';
import 'package:logger/logger.dart';

/// Optional, fail-soft shelf-life and storage-temperature enrichment fallback
/// queried only when open/local sources yield no estimate.
@LazySingleton()
class ProductEnrichmentFallbackService {
  ProductEnrichmentFallbackService(
    this._bffClient,
    this._availabilityEvaluator,
    this._logger, {
    IntegrationCapabilitiesCache? capabilitiesCache,
    FeatureModuleResolver? modules,
    @ignoreParam ProductEnrichmentProvider? providerOverride,
  }) : _capabilitiesCache = capabilitiesCache,
       _modules = modules,
       _providerOverride = providerOverride;

  final IIntegrationBffClient _bffClient;
  final IntegrationAvailabilityEvaluator _availabilityEvaluator;
  final Logger _logger;
  final IntegrationCapabilitiesCache? _capabilitiesCache;
  final FeatureModuleResolver? _modules;
  final ProductEnrichmentProvider? _providerOverride;

  /// Queries the optional store-backed BFF enrichment endpoint for [barcode]
  /// ONLY when [hasOpenOrLocalHint] is `false`.
  ///
  /// Public/open and local sources always run first: when [hasOpenOrLocalHint]
  /// is `true`, [barcode] is blank, the `productEnrichment` capability is
  /// quarantined/disabled, or the default BFF is unconfigured, returns `null`
  /// immediately without making a network call. Any lookup failure degrades
  /// silently to `null`.
  Future<ProductEnrichmentHint?> lookupIfNeeded({
    required String? barcode,
    required bool hasOpenOrLocalHint,
    CapabilitiesSnapshot? capabilities,
    String sourceId = 'trumf',
    bool? isRemoteConfigModuleEnabled,
  }) async {
    if (hasOpenOrLocalHint) return null;

    final trimmed = barcode?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;

    final effectiveCapabilities = capabilities ?? _capabilitiesCache?.current;
    final remoteEnabled =
        isRemoteConfigModuleEnabled ??
        (_modules?.isEnabled(FeatureModuleIds.storePurchaseSync) ?? true);

    if (effectiveCapabilities != null || !remoteEnabled) {
      final decision = _availabilityEvaluator.evaluate(
        sourceId: sourceId,
        capability: IntegrationCapabilityKey.productEnrichment,
        snapshot: effectiveCapabilities,
        isRemoteConfigModuleEnabled: remoteEnabled,
      );
      if (decision.pauseAutoRetries) {
        return null;
      }
    }

    final override = _providerOverride;
    if (override == null && !_bffClient.isConfigured) {
      return null;
    }

    try {
      return override != null
          ? await override.lookupGtin(trimmed)
          : await _bffClient.lookupProductEnrichment(trimmed);
    } catch (error, stack) {
      _logger.w(
        'Product enrichment fallback failed for $trimmed',
        error: error,
        stackTrace: stack,
      );
      return null;
    }
  }

  /// Derives shelf-life days from an enrichment [hint], returning `null` when
  /// neither an explicit day count, storage temperature regime, nor category
  /// rule yields a positive estimate.
  static int? inferDaysFromHint(ProductEnrichmentHint hint) {
    final explicitDays = hint.shelfLifeDays;
    if (explicitDays != null && explicitDays > 0) {
      return explicitDays;
    }

    final fromTemperature = switch (hint.storageTemperature) {
      StorageTemperatureHint.frozen => 180,
      StorageTemperatureHint.chilled => 7,
      StorageTemperatureHint.ambient => 90,
      null => null,
    };
    if (fromTemperature != null) return fromTemperature;

    final category = hint.category?.trim();
    if (category != null && category.isNotEmpty) {
      final inferer = ShelfLifeInferer();
      final estimated = inferer.estimate(
        tags: [category],
        category: category,
        normalizedName: category.toLowerCase(),
      );
      if (estimated != null) return estimated.days;
      for (final foodCategory in FoodCategory.values) {
        if (foodCategory.name == category.toLowerCase()) {
          return inferer.defaultFor(foodCategory);
        }
      }
    }
    return null;
  }
}
