import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Root asset directory holding rendered `design/renders/pages/...` PNGs.
const String renderAssetPrefix = 'design/renders/pages/';

/// Resolved source for a target design render PNG.
@immutable
class TargetRenderSource {
  const TargetRenderSource({
    required this.relativePath,
    required this.isLocalFile,
  });

  /// Path relative to [renderAssetPrefix] (e.g. `dashboard/full/screen.png`).
  final String relativePath;

  /// Whether the file should be loaded from disk (`dart:io`) rather than the
  /// Flutter [AssetBundle].
  final bool isLocalFile;

  /// Repo/asset path starting with [renderAssetPrefix].
  String get fullPath => '$renderAssetPrefix$relativePath';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TargetRenderSource &&
          runtimeType == other.runtimeType &&
          relativePath == other.relativePath &&
          isLocalFile == other.isLocalFile;

  @override
  int get hashCode => Object.hash(relativePath, isLocalFile);
}

Set<String>? _cachedBundledAssets;
Future<Set<String>>? _pendingManifestLoad;

/// Whether the Flutter [AssetManifest] has already been loaded and cached.
bool get isRenderAssetManifestLoaded => _cachedBundledAssets != null;

/// Returns the cached bundled asset keys, or `null` before
/// [preloadRenderAssetManifest] completes.
Set<String>? get cachedRenderAssets => _cachedBundledAssets;

/// Loads and caches the bundled asset manifest once so Web and non-IO frames
/// can skip missing fallback filenames without triggering 404 network errors.
Future<Set<String>> preloadRenderAssetManifest({AssetBundle? bundle}) {
  if (bundle == null && _cachedBundledAssets != null) {
    return SynchronousFuture<Set<String>>(_cachedBundledAssets!);
  }
  if (bundle == null && _pendingManifestLoad != null) {
    return _pendingManifestLoad!;
  }
  final future = _loadManifestKeys(bundle ?? rootBundle).then((keys) {
    _cachedBundledAssets = keys;
    _pendingManifestLoad = null;
    return keys;
  });
  if (bundle == null) {
    _pendingManifestLoad = future;
  }
  return future;
}

Future<Set<String>> _loadManifestKeys(AssetBundle bundle) async {
  try {
    final manifest = await AssetManifest.loadFromAssetBundle(bundle);
    return manifest.listAssets().toSet();
  } catch (_) {
    return const <String>{};
  }
}

/// Returns the first relative path in [candidateRelativePaths] whose asset key
/// exists in the cached [AssetManifest], or `null` if none match or the
/// manifest is not yet loaded.
String? firstBundledRenderCandidate(List<String> candidateRelativePaths) {
  final assets = _cachedBundledAssets;
  if (assets == null) return null;
  for (final relative in candidateRelativePaths) {
    if (assets.contains('$renderAssetPrefix$relative')) {
      return relative;
    }
  }
  return null;
}

/// Overrides the cached bundled asset keys for unit tests.
@visibleForTesting
void setBundledRenderAssetsForTest(Set<String>? assetKeys) {
  _cachedBundledAssets = assetKeys;
  _pendingManifestLoad = null;
}

/// Shared stateful image widget that tries [candidateRelativePaths] in priority
/// order (disk first when available, then bundled [AssetManifest]) and never
/// requests an unbundled asset over HTTP.
class TargetRenderImageView extends StatefulWidget {
  const TargetRenderImageView({
    super.key,
    required this.candidateRelativePaths,
    required this.syncResolver,
    required this.imageBuilder,
    required this.fallbackBuilder,
    this.fit = BoxFit.contain,
    this.alignment = Alignment.center,
    this.bundle,
    this.onResolvedPath,
  });

  final List<String> candidateRelativePaths;
  final TargetRenderSource? Function(
    List<String> candidates,
    Set<String> failedRelativePaths,
  )
  syncResolver;
  final Widget Function(
    TargetRenderSource source,
    BoxFit fit,
    AlignmentGeometry alignment,
    ImageErrorWidgetBuilder errorBuilder,
  )
  imageBuilder;
  final Widget Function(String activePath) fallbackBuilder;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final AssetBundle? bundle;
  final ValueChanged<String>? onResolvedPath;

  @override
  State<TargetRenderImageView> createState() => _TargetRenderImageViewState();
}

class _TargetRenderImageViewState extends State<TargetRenderImageView> {
  final Set<String> _failedCandidates = <String>{};
  bool _loadingManifest = false;
  String? _lastNotifiedPath;

  @override
  void initState() {
    super.initState();
    _ensureManifestIfNeeded();
  }

  @override
  void didUpdateWidget(covariant TargetRenderImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(
          oldWidget.candidateRelativePaths,
          widget.candidateRelativePaths,
        ) ||
        oldWidget.bundle != widget.bundle) {
      _failedCandidates.clear();
      _ensureManifestIfNeeded();
    }
  }

  void _ensureManifestIfNeeded() {
    final immediate = widget.syncResolver(
      widget.candidateRelativePaths,
      _failedCandidates,
    );
    if (immediate != null || isRenderAssetManifestLoaded) {
      _notifyResolved(
        immediate?.relativePath ?? widget.candidateRelativePaths.first,
      );
      return;
    }
    if (_loadingManifest) return;
    _loadingManifest = true;
    preloadRenderAssetManifest(bundle: widget.bundle).then((_) {
      if (!mounted) return;
      _loadingManifest = false;
      final resolved = widget.syncResolver(
        widget.candidateRelativePaths,
        _failedCandidates,
      );
      final fallback = widget.candidateRelativePaths.isEmpty
          ? ''
          : widget.candidateRelativePaths.first;
      _notifyResolved(resolved?.relativePath ?? fallback);
      setState(() {});
    });
  }

  void _notifyResolved(String relativePath) {
    if (_lastNotifiedPath == relativePath) return;
    _lastNotifiedPath = relativePath;
    final callback = widget.onResolvedPath;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(relativePath);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.candidateRelativePaths.isEmpty) {
      return widget.fallbackBuilder('');
    }
    final resolved = widget.syncResolver(
      widget.candidateRelativePaths,
      _failedCandidates,
    );
    if (resolved == null) {
      if (!isRenderAssetManifestLoaded) {
        return const SizedBox.shrink();
      }
      return widget.fallbackBuilder(widget.candidateRelativePaths.first);
    }

    return widget.imageBuilder(resolved, widget.fit, widget.alignment, (
      context,
      error,
      stackTrace,
    ) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_failedCandidates.add(resolved.relativePath)) {
          setState(() {});
        }
      });
      return widget.fallbackBuilder(resolved.relativePath);
    });
  }
}
