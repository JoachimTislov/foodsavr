import 'dart:io';

import 'package:flutter/material.dart';

import 'render_asset_manifest.dart';

/// Synchronously resolves the highest-priority target render from local disk
/// files first, then from the cached [AssetManifest].
TargetRenderSource? resolveTargetRenderSync({
  required List<String> candidateRelativePaths,
  Set<String> excludedRelativePaths = const {},
}) {
  for (final relative in candidateRelativePaths) {
    if (excludedRelativePaths.contains(relative)) continue;
    final file = File('$renderAssetPrefix$relative');
    if (file.existsSync()) {
      return TargetRenderSource(relativePath: relative, isLocalFile: true);
    }
  }
  final filtered = [
    for (final path in candidateRelativePaths)
      if (!excludedRelativePaths.contains(path)) path,
  ];
  final bundled = firstBundledRenderCandidate(filtered);
  if (bundled != null) {
    return TargetRenderSource(relativePath: bundled, isLocalFile: false);
  }
  return null;
}

/// Resolves the highest-priority target render asynchronously on `dart:io`
/// platforms (checking disk first, then loading [AssetManifest]).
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

/// Builds a target render preview image from disk when available on `dart:io`
/// platforms, falling back cleanly through bundled assets and finally to
/// [fallbackBuilder].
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
    imageBuilder: (source, imageFit, imageAlignment, errorBuilder) {
      if (source.isLocalFile) {
        return Image.file(
          File(source.fullPath),
          fit: imageFit,
          alignment: imageAlignment,
          errorBuilder: errorBuilder,
        );
      }
      return Image.asset(
        source.fullPath,
        fit: imageFit,
        alignment: imageAlignment,
        errorBuilder: errorBuilder,
      );
    },
    fallbackBuilder: fallbackBuilder,
    fit: fit,
    alignment: alignment,
    bundle: bundle,
    onResolvedPath: onResolvedPath,
  );
}
