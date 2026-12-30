/// Catalog domain CLI commands (`catalog list|add|lookup|search|delete|suggest|queue|review`).
library;

import 'package:args/command_runner.dart';
import 'package:contracts/ids.dart';
import 'package:domain/catalog.dart';

import '../cli_context.dart';
import '../exit_codes.dart';
import '../serializers.dart';
import 'base_command.dart';

/// Top-level `catalog` command group (alias: `cat`).
class CatalogCommand extends Command<int> {
  CatalogCommand(FoodSavrCliContext ctx) {
    addSubcommand(_CatalogListCommand(ctx));
    addSubcommand(_CatalogAddCommand(ctx));
    addSubcommand(_CatalogLookupCommand(ctx));
    addSubcommand(_CatalogSearchCommand(ctx));
    addSubcommand(_CatalogDeleteCommand(ctx));
    addSubcommand(_CatalogSuggestCommand(ctx));
    addSubcommand(_CatalogQueueCommand(ctx));
    addSubcommand(_CatalogReviewCommand(ctx));
  }

  @override
  String get name => 'catalog';

  @override
  List<String> get aliases => const ['cat'];

  @override
  String get description =>
      'Inspect, search, and manage personal and global product catalogs.';
}

class _CatalogListCommand extends FoodSavrCommand {
  _CatalogListCommand(super.ctx) {
    argParser.addOption(
      'scope',
      allowed: const ['personal', 'global', 'all'],
      defaultsTo: 'personal',
      help: 'Which catalog scope to list.',
    );
  }

  @override
  String get name => 'list';

  @override
  List<String> get aliases => const ['ls'];

  @override
  String get description => 'List catalog entries.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final scope = argResults!['scope'] as String;
    final entries = <CatalogEntry>[
      if (scope == 'personal' || scope == 'all')
        ...await rt.catalog.listPersonal(ctx.ownerId),
      if (scope == 'global' || scope == 'all') ...await rt.catalog.listGlobal(),
    ];

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'scope': scope,
        'count': entries.length,
        'entries': [for (final e in entries) catalogEntryToJson(e)],
      });
      return CliExitCode.ok;
    }

    if (entries.isEmpty) {
      ctx.io.writeln('Catalog is empty.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['ID', 'NAME', 'CATEGORY', 'BARCODE', 'SHELF LIFE'],
      [
        for (final e in entries)
          [
            e.id,
            e.name,
            e.category ?? '-',
            e.barcode ?? '-',
            e.defaultShelfLifeDays == null ? '-' : '${e.defaultShelfLifeDays}d',
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _CatalogAddCommand extends FoodSavrCommand {
  _CatalogAddCommand(super.ctx) {
    argParser
      ..addOption('id', valueHelp: 'id', help: 'Optional stable product ID.')
      ..addOption('name', abbr: 'n', valueHelp: 'text', help: 'Product name.')
      ..addOption(
        'barcode',
        abbr: 'b',
        valueHelp: 'code',
        help: 'Product barcode.',
      )
      ..addOption('brand', valueHelp: 'text', help: 'Brand name.')
      ..addOption('category', abbr: 'c', valueHelp: 'name', help: 'Category.')
      ..addOption('unit', abbr: 'u', valueHelp: 'unit', help: 'Default unit.')
      ..addOption(
        'shelf-life',
        valueHelp: 'days',
        help: 'Default shelf life in days.',
      );
  }

  @override
  String get name => 'add';

  @override
  String get invocation => 'catalog add [<name>] [options]';

  @override
  String get description => 'Save or update a personal catalog product.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final rest = argResults!.rest;
    final name =
        _nonEmptyOrNull(argResults!['name'] as String?) ??
        (rest.isNotEmpty ? _nonEmptyOrNull(rest.join(' ')) : null);
    if (name == null) {
      throw const CliException(
        'Provide a product name (positional or --name).',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final shelfLifeRaw = _nonEmptyOrNull(argResults!['shelf-life'] as String?);
    final shelfLifeDays = shelfLifeRaw == null
        ? null
        : parsePositiveInt(shelfLifeRaw, 'shelf-life');
    final id = _nonEmptyOrNull(argResults!['id'] as String?) ?? _slug(name);

    final saved = await rt.catalog.savePersonal(
      CatalogEntry(
        id: id,
        ownerId: ctx.ownerId,
        name: name,
        barcode: _nonEmptyOrNull(argResults!['barcode'] as String?),
        brand: _nonEmptyOrNull(argResults!['brand'] as String?),
        category: _nonEmptyOrNull(argResults!['category'] as String?),
        defaultShelfLifeDays: shelfLifeDays,
        unit: _nonEmptyOrNull(argResults!['unit'] as String?),
      ),
    );

    if (ctx.jsonOutput) {
      ctx.writeJson(catalogEntryToJson(saved));
      return CliExitCode.ok;
    }

    ctx.io.writeln('Saved catalog entry ${saved.id}: ${saved.name}');
    return CliExitCode.ok;
  }
}

class _CatalogLookupCommand extends FoodSavrCommand {
  _CatalogLookupCommand(super.ctx);

  @override
  String get name => 'lookup';

  @override
  String get invocation => 'catalog lookup <barcode>';

  @override
  String get description => 'Look up a product by barcode in catalog/sources.';

  @override
  Future<int> execute() async {
    final barcode = requireArg(0, 'barcode');
    final rt = await ctx.runtime();
    final outcome = await rt.catalog.lookupBarcode(
      barcode,
      ownerId: ctx.ownerId,
    );

    switch (outcome) {
      case CatalogLookupFound(:final entry):
        if (ctx.jsonOutput) {
          ctx.writeJson({'found': true, 'entry': catalogEntryToJson(entry)});
        } else {
          ctx.io.writeln(
            'Found: ${entry.name} (${entry.id}) [barcode: $barcode]',
          );
        }
        return CliExitCode.ok;
      case CatalogLookupNotFound():
        throw CliException(
          'No product found for barcode "$barcode".',
          exitCode: CliExitCode.notFound,
          code: 'not_found',
        );
      case CatalogLookupUnavailable():
        throw CliException(
          'Lookup providers unavailable for barcode "$barcode".',
          exitCode: CliExitCode.error,
          code: 'lookup_unavailable',
        );
    }
  }
}

class _CatalogDeleteCommand extends FoodSavrCommand {
  _CatalogDeleteCommand(super.ctx);

  @override
  String get name => 'delete';

  @override
  List<String> get aliases => const ['rm'];

  @override
  String get invocation => 'catalog delete <product-id>';

  @override
  String get description => 'Delete a personal catalog product.';

  @override
  Future<int> execute() async {
    final id = requireArg(0, 'product-id');
    final rt = await ctx.runtime();
    final existing = await rt.catalog.getPersonal(ctx.ownerId, id);
    if (existing == null) {
      throw CliException(
        'Personal catalog entry "$id" not found.',
        exitCode: CliExitCode.notFound,
        code: 'not_found',
      );
    }

    await rt.catalog.deletePersonal(ctx.ownerId, id);

    if (ctx.jsonOutput) {
      ctx.writeJson({'deleted': true, 'id': id});
      return CliExitCode.ok;
    }

    ctx.io.writeln('Deleted catalog entry $id (${existing.name}).');
    return CliExitCode.ok;
  }
}

class _CatalogSearchCommand extends FoodSavrCommand {
  _CatalogSearchCommand(super.ctx) {
    argParser.addOption(
      'scope',
      allowed: const ['personal', 'global', 'shared', 'providers', 'all'],
      defaultsTo: 'all',
      help: 'Which catalog scope(s) to search.',
    );
  }

  @override
  String get name => 'search';

  @override
  List<String> get aliases => const ['find'];

  @override
  String get invocation => 'catalog search <query> [--scope ...]';

  @override
  String get description =>
      'Search personal, global, shared, or provider catalogs by text/barcode.';

  @override
  Future<int> execute() async {
    final rest = argResults!.rest;
    final query = rest.join(' ').trim();
    if (query.isEmpty) {
      throw const CliException(
        'Provide a search query.',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final rt = await ctx.runtime();
    final scope = argResults!['scope'] as String;
    final needle = query.toLowerCase();
    final hits = <Map<String, Object?>>[];
    var providerUnavailable = false;

    if (scope == 'personal' || scope == 'all') {
      final personal = await rt.catalog.listPersonal(ctx.ownerId);
      for (final e in personal.where((entry) => _matchesEntry(entry, needle))) {
        hits.add({
          'scope': 'personal',
          'id': e.id,
          'name': e.name,
          'brand': e.brand,
          'category': e.category,
          'barcode': e.barcode,
          'entry': catalogEntryToJson(e),
        });
      }
    }

    if (scope == 'global' || scope == 'all') {
      final global = await rt.catalog.listGlobal();
      for (final e in global.where((entry) => _matchesEntry(entry, needle))) {
        hits.add({
          'scope': 'global',
          'id': e.id,
          'name': e.name,
          'brand': e.brand,
          'category': e.category,
          'barcode': e.barcode,
          'entry': catalogEntryToJson(e),
        });
      }
    }

    if (scope == 'shared' || scope == 'all') {
      final shared = await rt.sharedCatalog.list();
      for (final r in shared.where((rec) => _matchesShared(rec, needle))) {
        hits.add({
          'scope': 'shared',
          'id': r.gtin.value,
          'name': r.name,
          'brand': r.brand,
          'category': r.category,
          'barcode': r.gtin.value,
          'record': r.toJson(),
        });
      }
    }

    if (scope == 'providers' || scope == 'all') {
      final outcome = await rt.catalog.searchProviders(query);
      switch (outcome) {
        case CatalogSearchFound(:final entries):
          for (final e in entries) {
            hits.add({
              'scope': 'provider',
              'id': e.id,
              'name': e.name,
              'brand': e.brand,
              'category': e.category,
              'barcode': e.barcode,
              'entry': catalogEntryToJson(e),
            });
          }
        case CatalogSearchEmpty():
          break;
        case CatalogSearchUnavailable():
          providerUnavailable = true;
      }
    }

    if (scope == 'providers' && providerUnavailable && hits.isEmpty) {
      throw CliException(
        'External search providers unavailable for query "$query".',
        exitCode: CliExitCode.error,
        code: 'search_unavailable',
      );
    }

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'query': query,
        'scope': scope,
        'count': hits.length,
        'providerUnavailable': providerUnavailable,
        'results': hits,
      });
      return CliExitCode.ok;
    }

    if (hits.isEmpty) {
      ctx.io.writeln('No catalog matches for "$query" (scope: $scope).');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['SCOPE', 'ID / GTIN', 'NAME', 'BRAND', 'CATEGORY', 'BARCODE'],
      [
        for (final hit in hits)
          [
            hit['scope'] as String,
            hit['id'] as String,
            hit['name'] as String,
            (hit['brand'] as String?) ?? '-',
            (hit['category'] as String?) ?? '-',
            (hit['barcode'] as String?) ?? '-',
          ],
      ],
    );
    return CliExitCode.ok;
  }

  static bool _matchesEntry(CatalogEntry entry, String needle) {
    final fields = [
      entry.id,
      entry.name,
      entry.brand ?? '',
      entry.category ?? '',
      entry.barcode ?? '',
      ...entry.tags,
    ];
    return fields.any((field) => field.toLowerCase().contains(needle));
  }

  static bool _matchesShared(SharedCatalogRecord record, String needle) {
    final fields = [
      record.gtin.value,
      record.name,
      record.brand ?? '',
      record.category ?? '',
      record.provenance.sourceId,
    ];
    return fields.any((field) => field.toLowerCase().contains(needle));
  }
}

class _CatalogSuggestCommand extends FoodSavrCommand {
  _CatalogSuggestCommand(super.ctx) {
    argParser
      ..addOption('id', valueHelp: 'id', help: 'Optional candidate ID.')
      ..addOption('name', abbr: 'n', valueHelp: 'text', help: 'Product name.')
      ..addOption(
        'barcode',
        abbr: 'b',
        valueHelp: 'code',
        help: 'Product barcode.',
      )
      ..addOption('brand', valueHelp: 'text', help: 'Brand name.')
      ..addOption('category', abbr: 'c', valueHelp: 'name', help: 'Category.')
      ..addOption('unit', abbr: 'u', valueHelp: 'unit', help: 'Default unit.')
      ..addOption(
        'shelf-life',
        valueHelp: 'days',
        help: 'Default shelf life in days.',
      );
  }

  @override
  String get name => 'suggest';

  @override
  String get invocation => 'catalog suggest [<name>] [options]';

  @override
  String get description =>
      'Submit a product candidate to the global catalog review queue.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final rest = argResults!.rest;
    final name =
        _nonEmptyOrNull(argResults!['name'] as String?) ??
        (rest.isNotEmpty ? _nonEmptyOrNull(rest.join(' ')) : null);
    if (name == null) {
      throw const CliException(
        'Provide a product name (positional or --name).',
        exitCode: CliExitCode.usage,
        code: 'missing_argument',
      );
    }

    final shelfLifeRaw = _nonEmptyOrNull(argResults!['shelf-life'] as String?);
    final shelfLifeDays = shelfLifeRaw == null
        ? null
        : parsePositiveInt(shelfLifeRaw, 'shelf-life');
    final id = _nonEmptyOrNull(argResults!['id'] as String?) ?? _slug(name);

    final outcome = await rt.catalog.submitGlobalCandidate(
      CatalogEntry(
        id: id,
        ownerId: ctx.ownerId,
        name: name,
        barcode: _nonEmptyOrNull(argResults!['barcode'] as String?),
        brand: _nonEmptyOrNull(argResults!['brand'] as String?),
        category: _nonEmptyOrNull(argResults!['category'] as String?),
        defaultShelfLifeDays: shelfLifeDays,
        unit: _nonEmptyOrNull(argResults!['unit'] as String?),
      ),
    );

    return _renderPublicationOutcome(ctx, outcome);
  }
}

class _CatalogQueueCommand extends FoodSavrCommand {
  _CatalogQueueCommand(super.ctx);

  @override
  String get name => 'queue';

  @override
  String get description =>
      'List global catalog candidates waiting for review.';

  @override
  Future<int> execute() async {
    final rt = await ctx.runtime();
    final queue = await rt.catalog.listReviewQueue();

    if (ctx.jsonOutput) {
      ctx.writeJson({
        'count': queue.length,
        'candidates': [for (final c in queue) catalogCandidateToJson(c)],
      });
      return CliExitCode.ok;
    }

    if (queue.isEmpty) {
      ctx.io.writeln('Catalog review queue is empty.');
      return CliExitCode.ok;
    }

    ctx.writeTable(
      ['ID', 'OWNER', 'NAME', 'BARCODE', 'STATUS'],
      [
        for (final c in queue)
          [
            c.id,
            c.entry.ownerId.value,
            c.entry.name,
            c.entry.barcode ?? '-',
            c.status.name,
          ],
      ],
    );
    return CliExitCode.ok;
  }
}

class _CatalogReviewCommand extends FoodSavrCommand {
  _CatalogReviewCommand(super.ctx) {
    argParser
      ..addFlag(
        'approve',
        negatable: false,
        help: 'Approve and publish the candidate to the global catalog.',
      )
      ..addFlag(
        'reject',
        negatable: false,
        help: 'Reject the candidate without publishing.',
      )
      ..addOption(
        'candidate-owner',
        valueHelp: 'owner-id',
        help: 'Owner ID of the candidate submitter (defaults to active owner).',
      );
  }

  @override
  String get name => 'review';

  @override
  String get invocation => 'catalog review <candidate-id> --approve|--reject';

  @override
  String get description =>
      'Approve or reject a queued global catalog candidate.';

  @override
  Future<int> execute() async {
    final candidateId = requireArg(0, 'candidate-id');
    final approve = argResults!['approve'] as bool;
    final reject = argResults!['reject'] as bool;
    if (approve == reject) {
      throw const CliException(
        'Specify exactly one of --approve or --reject.',
        exitCode: CliExitCode.usage,
        code: 'invalid_argument',
      );
    }

    final ownerRaw = _nonEmptyOrNull(argResults!['candidate-owner'] as String?);
    final candidateOwner = ownerRaw == null ? ctx.ownerId : OwnerId(ownerRaw);
    final rt = await ctx.runtime();
    final outcome = await rt.catalog.reviewCandidate(
      candidateOwner,
      candidateId,
      approve: approve,
      reviewer: ctx.ownerId,
    );

    return _renderPublicationOutcome(ctx, outcome);
  }
}

int _renderPublicationOutcome(
  FoodSavrCliContext ctx,
  GlobalPublicationOutcome outcome,
) {
  switch (outcome) {
    case GlobalPublicationPendingReview(:final candidate):
      if (ctx.jsonOutput) {
        ctx.writeJson({
          'outcome': 'pending_review',
          'candidate': catalogCandidateToJson(candidate),
        });
      } else {
        ctx.io.writeln(
          'Queued candidate ${candidate.id} (${candidate.entry.name}) for review.',
        );
      }
      return CliExitCode.ok;
    case GlobalPublicationApproved(:final published):
      if (ctx.jsonOutput) {
        ctx.writeJson({
          'outcome': 'approved',
          'published': catalogEntryToJson(published),
        });
      } else {
        ctx.io.writeln(
          'Approved and published ${published.id} (${published.name}) to global catalog.',
        );
      }
      return CliExitCode.ok;
    case GlobalPublicationDuplicateFound(:final providerId, :final existing):
      if (ctx.jsonOutput) {
        ctx.writeJson({
          'outcome': 'duplicate',
          'source': providerId,
          'existing': catalogEntryToJson(existing),
        });
      } else {
        ctx.io.writeln(
          'Duplicate found in $providerId: ${existing.name} (${existing.id}).',
        );
      }
      return CliExitCode.conflict;
    case GlobalPublicationVerificationUnavailable(:final providerId):
      if (ctx.jsonOutput) {
        ctx.writeJson({
          'outcome': 'verification_unavailable',
          'source': providerId,
        });
      } else {
        ctx.io.writeln(
          'Queued as unverified: duplicate check unavailable ($providerId).',
        );
      }
      return CliExitCode.ok;
    case GlobalPublicationRejected(:final reason):
      if (ctx.jsonOutput) {
        ctx.writeJson({'outcome': 'rejected', 'reason': reason});
      } else {
        ctx.io.writeln('Candidate rejected: $reason.');
      }
      return reason == 'missing candidate'
          ? CliExitCode.notFound
          : CliExitCode.ok;
  }
}

String? _nonEmptyOrNull(String? value) {
  final trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

String _slug(String value) {
  final slug = value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'product' : slug;
}
