import 'package:flutter/material.dart';

import 'render_asset_manifest.dart';

/// Synchronously resolves the highest-priority target render present in the
/// cached [AssetManifest], or `null` when none match or the manifest is not
/// loaded yet.
TargetRenderSource? resolveTargetRenderSync({
  required List<String> candidateRelativePaths,
  Set<String> excludedRelativePaths = const {},
}) {
  final filtered = [
    for (final path in candidateRelativePaths)
      if (!excludedRelativePaths.contains(path)) path,
  ];
  final match = firstBundledRenderCandidate(filtered);
  if (match == null) return null;
  return TargetRenderSource(relativePath: match, isLocalFile: false);
}

/// Resolves the highest-priority target render asynchronously on non-IO
/// platforms by loading [AssetManifest] first if needed.
Future<TargetRenderSource?> resolveTargetRender({
  required List<String> candidateRelativePaths,
  AssetBundle? bundle,
}) async {
  final immediate = resolveTargetRenderSync(
    candidateRelativePaths: candidateRelativePaths,
  );
  if (immediate != null || isRenderAssetManifestLoaded) return immediate;
  await preloadRenderAssetManifest(bundle: bundle);
  return resolveTargetRenderSync(
    candidateRelativePaths: candidateRelativePaths,
  );
}

/// Builds a target render preview image for non-IO targets (such as Chrome web),
/// chaining through [candidateRelativePaths] via [AssetManifest] to avoid 404s.
Widget buildTargetRenderImage({
  required List<String> candidateRelativePaths,
  required Widget Function(String activePath) fallbackBuilder,
  BoxFit fit = BoxFit.contain,
  AlignmentGeometry alignment = Alignment.center,
  ValueChanged<String>? onResolvedPath,
  AssetBundle? bundle,
}) {
  return TargetRenderImageView(
    candidateRelativePaths: candidateRelativePaths,
    syncResolver: (candidates, failed) => resolveTargetRenderSync(
      candidateRelativePaths: candidates,
      excludedRelativePaths: failed,
    ),
    imageBuilder: (source, imageFit, imageAlignment, errorBuilder) =>
        Image.asset(
          source.fullPath,
          fit: imageFit,
          alignment: imageAlignment,
          errorBuilder: errorBuilder,
        ),
    fallbackBuilder: fallbackBuilder,
    fit: fit,
    alignment: alignment,
    bundle: bundle,
    onResolvedPath: onResolvedPath,
  );
}
