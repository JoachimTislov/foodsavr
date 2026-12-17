/// Jobs module: owned job configurations + local SQL enrichment (#863).
///
/// Domains reference a [JobId] (for example [JobIds.products]) and ask
/// [JobsRunner] / [JobTrigger] to run it. Products target Norway groceries
/// (extensible categories) via OFF / SerpAPI / fixtures. Discounts run
/// system-on-behalf-of-user on a period, seeded from product SQL rows.
library;

export 'src/job_config.dart';
export 'src/job_id.dart';
export 'src/models.dart';
export 'src/repository.dart';
export 'src/run_options.dart';
export 'src/runner.dart';
export 'src/schema.dart';
export 'src/sources/source.dart';
export 'src/trigger.dart';
