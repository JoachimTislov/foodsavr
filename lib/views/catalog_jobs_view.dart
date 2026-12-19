import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../services/catalog_jobs_service.dart';

/// Debug surface for the catalog enrichment jobs (#863), gated by feature
/// module `sharedCatalog` (Remote Config kill switch `module_shared_catalog`).
/// Shows the mandatory provenance — source and confidence — of every stored
/// fact; no admin dashboard lives here (#862).
class CatalogJobsView extends StatefulWidget {
  const CatalogJobsView({super.key});

  @override
  State<CatalogJobsView> createState() => _CatalogJobsViewState();
}

class _CatalogJobsViewState extends State<CatalogJobsView> {
  CatalogJobsRunResult? _result;
  bool _running = false;
  Object? _error;

  Future<void> _run({bool live = false}) async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final result = await CatalogJobsService().runProducts(live: live);
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('catalog.jobs.title'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              FilledButton.icon(
                onPressed: _running ? null : () => _run(),
                icon: const Icon(Icons.play_arrow),
                label: Text('catalog.jobs.run'.tr()),
              ),
              const SizedBox(width: 12),
              OutlinedButton.icon(
                onPressed: _running ? null : () => _run(live: true),
                icon: const Icon(Icons.cloud_download),
                label: Text('catalog.jobs.runLive'.tr()),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_running) const LinearProgressIndicator(),
          if (_error != null)
            Text(
              'catalog.jobs.runFailed'.tr(namedArgs: {'error': '$_error'}),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          if (_result != null) ...[
            Text(
              'catalog.jobs.result'.tr(
                namedArgs: {
                  'job': _result!.jobId,
                  'status': _result!.status,
                  'written': '${_result!.rowsWritten}',
                  'rejected': '${_result!.rowsRejected}',
                },
              ),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            Text(_result!.backend, style: theme.textTheme.bodySmall),
            if (_result!.message != null)
              Text(_result!.message!, style: theme.textTheme.bodySmall),
            const SizedBox(height: 12),
            Text(
              'catalog.jobs.factsTitle'.tr(),
              style: theme.textTheme.titleSmall,
            ),
            for (final fact in _result!.facts.take(20))
              ListTile(
                dense: true,
                title: Text(fact.name ?? fact.gtin),
                subtitle: Text(
                  'catalog.jobs.factLine'.tr(
                    namedArgs: {
                      'gtin': fact.gtin,
                      'source': fact.sourceId,
                      'confidence': fact.confidence.toStringAsFixed(2),
                      'license': fact.license == null
                          ? ''
                          : ' · ${fact.license}',
                    },
                  ),
                ),
              ),
            if (_result!.facts.length > 20)
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  'catalog.jobs.moreFacts'.plural(_result!.facts.length - 20),
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ],
      ),
    );
  }
}
