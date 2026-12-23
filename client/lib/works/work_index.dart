import 'dart:io';
import 'package:path/path.dart' as p;

/// The existing per-request JSON remains the authoritative, versioned index.
class WorkIndex {
  static const version = 2;
  static String resolve(Directory root, String value) {
    if (!p.isAbsolute(value)) return p.normalize(p.join(root.path, value));
    if (File(value).existsSync()) return value;
    // Android private roots may change after backup/restore. Keep the legacy
    // record untouched and resolve only the known application-owned layout.
    final normalized = value.replaceAll('\\', '/');
    if (normalized.contains('/renders/')) {
      return p.join(root.parent.path, 'renders', p.basename(value));
    }
    if (normalized.contains('/works/'))
      return p.join(root.path, p.basename(value));
    return value;
  }

  static String relative(Directory root, String value) =>
      p.isWithin(root.parent.path, value)
          ? p.relative(value, from: root.path)
          : value;

  static Map<String, dynamic> build(Map<String, dynamic> data, Directory root) {
    final old = (data['index'] as Map?)?.cast<String, dynamic>() ?? {};
    final m = (data['metadata'] as Map?)?.cast<String, dynamic>() ?? {};
    final recipe = m['filterRecipe'] as Map? ?? {};
    final context = m['captureContext'] as Map? ?? {};
    final original =
        resolve(root, (old['originalRelativePath'] ?? data['file']) as String);
    final rawRendered = m['renderedPath'] ?? old['renderedRelativePath'];
    final rendered = rawRendered is String ? resolve(root, rawRendered) : null;
    final filter = m['recipeId'] ?? recipe['id'];
    return {
      ...old,
      'workId': data['requestId'],
      'requestId': data['requestId'],
      'capturedAt': data['createdAt'],
      'captureTimeSource': data['captureTimeSource'] ??
          (data['createdAt'] == null ? 'unknown' : 'recordCreatedAt'),
      'updatedAt': data['updatedAt'] ?? data['createdAt'],
      'originalRelativePath': relative(root, original),
      'renderedRelativePath':
          rendered == null ? null : relative(root, rendered),
      'thumbnailRelativePath': old['thumbnailRelativePath'],
      'thumbnailRoot': 'cache',
      'originalWidth': m['jpegOrientedWidth'] ?? m['jpegWidth'],
      'originalHeight': m['jpegOrientedHeight'] ?? m['jpegHeight'],
      'renderWidth': m['renderWidth'],
      'renderHeight': m['renderHeight'],
      'orientation': context['orientation'] ?? m['orientation'],
      'exifOrientation': m['exifOrientation'],
      'renderExifOrientation': m['renderExifOrientation'],
      'previewMirrored': m['previewMirrored'],
      'jpegMirrored': m['jpegMirrored'],
      'aspectRatio': m['aspectRatio'],
      'cropRect': m['cropRect'],
      'sourceCropRect': m['sourceCropRect'],
      'cropSpace': m['cropSpace'],
      'lens': m['lens'],
      'filterId': filter,
      'filterName': recipe['name'] ??
          const {
            'original': '原色',
            'film': '胶片',
            'ccd': 'CCD',
            'instant': '拍立得'
          }[filter],
      'strength': m['strength'] ?? recipe['strength'],
      'recipeVersion': m['recipeVersion'] ?? recipe['version'],
      'lutSha256': recipe['lutSha256'] ??
          ((data['editing'] as Map?)?['committedRecipe'] == null
              ? m['renderLutSha256']
              : null),
      'renderStatus': m['renderStatus'] ?? 'unknown',
      'exportStatus': m['exportStatus'] ?? 'unknown',
      'originalExportStatus': m['originalExportStatus'] ?? 'unknown',
      'originalExportUri': m['originalExportUri'],
      'renderedExportStatus': m['exportStatus'] ?? 'unknown',
      'renderedExportUri': m['exportUri'],
      'renderedExportVersion':
          rendered == null ? null : relative(root, rendered),
    };
  }
}
