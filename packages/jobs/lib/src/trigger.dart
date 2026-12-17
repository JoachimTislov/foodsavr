/// Trigger seam for system (and future admin/Settings) job starts.
library;

import 'job_id.dart';
import 'run_options.dart';
import 'runner.dart';

enum JobTriggerKind {
  system,
  admin,
  user,
}

final class JobTriggerContext {
  const JobTriggerContext({
    required this.kind,
    this.actorId,
    this.requestedAt,
  });

  final JobTriggerKind kind;
  final String? actorId;
  final DateTime? requestedAt;

  String get kindName => kind.name;
}

/// Starts a declared job by [JobId]. Domains call this; they do not own configs.
abstract interface class JobTrigger {
  Future<JobRunResult> run(
    JobId jobId, {
    JobTriggerContext context = const JobTriggerContext(
      kind: JobTriggerKind.system,
    ),
    JobRunOptions options = const JobRunOptions(),
  });
}

final class SystemJobTrigger implements JobTrigger {
  SystemJobTrigger(this._runner);

  final JobsRunner _runner;

  @override
  Future<JobRunResult> run(
    JobId jobId, {
    JobTriggerContext context = const JobTriggerContext(
      kind: JobTriggerKind.system,
    ),
    JobRunOptions options = const JobRunOptions(),
  }) {
    return _runner.run(jobId, trigger: context, options: options);
  }
}
