import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../native/camera_bridge.dart';

Future<void> cleanRendersBeforeLaunch() async {
  try {
    if (!await CameraBridge.claimStartupRenderCleanup()) return;
    try {
      final root = (await getApplicationSupportDirectory()).path;
      final report =
          await Isolate.run(() => sweepColdStartRenders(Directory(root)));
      if (kDebugMode) debugPrint('Render cleanup: $report');
    } finally {
      await CameraBridge.finishStartupRenderCleanup();
    }
  } catch (_) {
    if (kDebugMode) debugPrint('Render cleanup: startup scan unavailable');
  }
}

final _jpeg = RegExp(
    r'^(?:r_[0-9a-f]+_[0-9a-f]{24}(?:_[0-9]+)?|(?:original|film|ccd|instant)_[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\.jpg$');
final _temporary = RegExp(r'^\.render_-?[0-9]+\.tmp$');
final _recordName = RegExp(r'^([0-9a-f]+)\.json(?:\.(?:bak|tmp))?$');
const _pathFields = {
  'file',
  'path',
  'originalPath',
  'savedOriginalPath',
  'inputPath',
  'renderedPath',
  'renderedRelativePath',
  'originalRelativePath',
  'originalReference',
  'renderedExportVersion',
  'outputPath',
};

/// Runs exclusively before the Android app creates any routes or issues any
/// render/read/export work. There is deliberately no runtime cleanup entry.
@visibleForTesting
Future<Map<String, Object>> sweepColdStartRenders(Directory support,
    {DateTime? now,
    Duration budget = const Duration(milliseconds: 350),
    Future<void> Function(File)? deleteFile}) async {
  final elapsed = Stopwatch()..start();
  final cutoff = (now ?? DateTime.now()).subtract(const Duration(days: 7));
  final references = <String>{};
  var scanned = 0, deleted = 0, bytes = 0, failed = 0, records = 0;
  Map<String, Object> report(String status) => {
        'status': status,
        'scanned': scanned,
        'references': references.length,
        'skipped': scanned - deleted - failed,
        'deleted': deleted,
        'bytes': bytes,
        'failed': failed,
      };

  if (!await support.exists()) return report('absent');
  try {
    final root = await support.resolveSymbolicLinks();
    final renders = p.join(root, 'renders');
    final works = p.join(root, 'works');
    final drafts = p.join(works, 'edit_drafts');
    Future<bool> safeDirectory(String path) async =>
        await FileSystemEntity.type(path, followLinks: false) ==
            FileSystemEntityType.directory &&
        p.equals(await Directory(path).resolveSymbolicLinks(), path);
    if (!await safeDirectory(renders) || !await safeDirectory(works)) {
      return report('missing_or_unsafe_directory');
    }

    Future<void> readReferences(String directory,
        {required bool isDraft}) async {
      await for (final entry in Directory(directory).list(followLinks: false)) {
        if (elapsed.elapsed >= budget)
          throw const FormatException('scan budget');
        final name = p.basename(entry.path);
        if (!RegExp(r'\.json(?:\.(?:bak|tmp))?$').hasMatch(name)) continue;
        if (name.endsWith('.tmp') ||
            (name.endsWith('.bak') &&
                await FileSystemEntity.type(
                        entry.path.substring(0, entry.path.length - 4),
                        followLinks: false) !=
                    FileSystemEntityType.file)) {
          throw const FormatException('index recovery pending');
        }
        final expected = _recordName.firstMatch(name);
        if (++records > 800 ||
            expected == null ||
            entry is! File ||
            !p.equals(await entry.resolveSymbolicLinks(), entry.path) ||
            await entry.length() > 1024 * 1024) {
          throw const FormatException('unreadable index');
        }
        final data = jsonDecode(await entry.readAsString()) as Map;
        final id = data['requestId'];
        if (id is! String ||
            utf8
                    .encode(id)
                    .map((b) => b.toRadixString(16).padLeft(2, '0'))
                    .join() !=
                expected.group(1)) {
          throw const FormatException('invalid record identity');
        }
        if (isDraft) {
          final draft = data['draft'];
          if (data['schemaVersion'] != 1 ||
              !data.containsKey('draft') ||
              (draft != null &&
                  (draft is! Map ||
                      draft['workId'] != id ||
                      draft['requestId'] != id ||
                      draft['recipe'] is! Map ||
                      draft['originalReference'] is! String))) {
            throw const FormatException('invalid draft');
          }
        } else if (data['file'] is! String ||
            (data['schemaVersion'] != null &&
                !const [1, 2].contains(data['schemaVersion'])) ||
            ['metadata', 'index', 'editing']
                .any((key) => data[key] != null && data[key] is! Map)) {
          throw const FormatException('invalid work');
        }

        Future<void> collect(Object? value, [String? key]) async {
          if (elapsed.elapsed >= budget)
            throw const FormatException('scan budget');
          if (value is Map) {
            for (final pair in value.entries) {
              await collect(pair.value, pair.key.toString());
            }
          } else if (value is List) {
            for (final item in value) {
              await collect(item, key);
            }
          } else if (value is String) {
            final normalized = value.replaceAll('\\', '/');
            final name = p.posix.basename(normalized);
            if (_jpeg.hasMatch(name) || _temporary.hasMatch(name)) {
              // Also protect legacy absolute references rebased by WorkIndex.
              references.add(name);
            }
            if (_pathFields.contains(key) && value.isNotEmpty) {
              final file = File(p.normalize(p.join(works, value)));
              if (await FileSystemEntity.type(file.path, followLinks: false) !=
                  FileSystemEntityType.notFound) {
                final target = await file.resolveSymbolicLinks();
                if (p.isWithin(renders, target))
                  references.add(p.basename(target));
              }
            }
          } else if (value != null && _pathFields.contains(key)) {
            throw const FormatException('invalid file reference');
          }
        }

        await collect(data);
      }
    }

    await readReferences(works, isDraft: false);
    if (await FileSystemEntity.type(drafts, followLinks: false) !=
        FileSystemEntityType.notFound) {
      if (!await safeDirectory(drafts)) return report('unsafe_draft_directory');
      await readReferences(drafts, isDraft: true);
    }

    await for (final entry in Directory(renders).list(followLinks: false)) {
      if (elapsed.elapsed >= budget || scanned >= 1000 || deleted >= 32) {
        return report('scan_limit');
      }
      scanned++;
      final name = p.basename(entry.path);
      if (entry is! File ||
          references.contains(name) ||
          (!_jpeg.hasMatch(name) && !_temporary.hasMatch(name))) continue;
      try {
        final stat = await entry.stat();
        if (!stat.modified.isBefore(cutoff)) continue;
        if (_jpeg.hasMatch(name)) {
          final handle = await entry.open();
          try {
            final header = await handle.read(3);
            if (header.length != 3 ||
                header[0] != 255 ||
                header[1] != 216 ||
                header[2] != 255) continue;
          } finally {
            await handle.close();
          }
        }
        if (elapsed.elapsed >= budget) return report('scan_limit');
        if (!await safeDirectory(renders) ||
            await FileSystemEntity.type(entry.path, followLinks: false) !=
                FileSystemEntityType.file ||
            !p.equals(
                await entry.resolveSymbolicLinks(), p.join(renders, name))) {
          continue;
        }
        final latest = await entry.stat();
        if (latest.modified != stat.modified || latest.size != stat.size)
          continue;
        if (deleteFile == null) {
          await entry.delete();
        } else {
          await deleteFile(entry);
        }
        deleted++;
        bytes += stat.size;
      } on FileSystemException {
        failed++;
      }
    }
    return report('complete');
  } catch (_) {
    return report('incomplete_scan');
  }
}
