import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Hands [bytes] to the platform share sheet as a file named [fileName].
/// Returns false only when the platform has no share sheet at all; a sheet the
/// user dismisses still counts as delivered.
Future<bool> deliverExportFile(
  String fileName,
  String mimeType,
  Uint8List bytes,
) async {
  try {
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    final result = await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: mimeType)]),
    );
    return result.status != ShareResultStatus.unavailable;
  } catch (_) {
    return false;
  }
}
