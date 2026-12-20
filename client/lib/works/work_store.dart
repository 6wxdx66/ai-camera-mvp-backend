import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import '../native/camera_bridge.dart';

class SavedWork {
  const SavedWork(this.requestId, this.path, [this.metadata]);
  final String requestId;
  final String path;
  final Map<String, dynamic>? metadata;
}

/// One atomic record per request; originals live outside camera/temp caches.
class WorkStore {
  WorkStore(this.directory, {this.renderPhoto, this.exportPhoto});
  final Future<Map<String, dynamic>> Function(
      String, Map<String, dynamic>, String)? renderPhoto;
  final Future<Map<String, dynamic>> Function(String, String)? exportPhoto;
  final _renders = <String, Future<SavedWork>>{};
  final _exports = <String, Future<SavedWork>>{};
  Future<void> _renderQueue = Future<void>.value();
  final Future<Directory> Function() directory;
  static final instance = WorkStore(() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/works'));
  Future<void> _pending = Future<void>.value();

  Future<File> _record(String id) async => File(
      '${(await directory()).path}/${utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}.json');
  Future<SavedWork> _update(String id, Map<String, dynamic> changes) {
    final result = _pending.then((_) async {
      final record = await _record(id);
      final data =
          jsonDecode(await record.readAsString()) as Map<String, dynamic>;
      final stamp = await record.lastModified();
      data['metadata'] = {...(data['metadata'] as Map? ?? {}), ...changes};
      final temp = File('${record.path}.tmp');
      await temp.writeAsString(jsonEncode(data), flush: true);
      await temp.rename(record.path);
      await record.setLastModified(stamp);
      return _read(record);
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<SavedWork> render(SavedWork work) {
    return _renders.putIfAbsent(work.requestId, () {
      final job = _renderQueue.then((_) async {
        final current = await _read(await _record(work.requestId));
        final data = current.metadata ?? {};
        final existing = data['renderedPath'];
        if (data['renderStatus'] == 'ready' &&
            existing is String &&
            await File(existing).exists()) return current;
        final raw = data['filterRecipe'];
        if (raw is! Map) throw StateError('这张旧照片缺少拍摄配方，仍可查看原片');
        final recipe =
            (jsonDecode(jsonEncode(raw)) as Map).cast<String, dynamic>();
        await _update(work.requestId,
            {'renderStatus': 'processing', 'renderError': null});
        try {
          final rendered =
              await (renderPhoto?.call(current.path, recipe, work.requestId) ??
                  CameraBridge.renderPhoto(current.path, recipe,
                      requestId: work.requestId));
          final path = rendered['path'];
          if ((recipe['lutSha256'] != null &&
                  rendered['lutSha256'] != recipe['lutSha256']) ||
              (recipe['id'] != 'original' &&
                  (recipe['strength'] as num) > 0 &&
                  rendered['renderApplied'] != true) ||
              rendered['requestId'] != work.requestId ||
              rendered['recipeId'] != recipe['id'] ||
              rendered['version'] != recipe['version'] ||
              rendered['strength'] is! num ||
              ((rendered['strength'] as num) - (recipe['strength'] as num))
                      .abs() >
                  0.00001 ||
              path is! String ||
              path == current.path ||
              !await File(path).exists() ||
              await File(path).length() == 0) {
            throw StateError('成片回执与照片配方不一致或文件无效');
          }
          return await _update(work.requestId, {
            'renderStatus': 'ready',
            'renderedPath': path,
            'renderApplied': rendered['renderApplied'] == true,
            'renderRecipe': recipe,
            'renderDurationMs': rendered['renderDurationMs'],
            'renderWidth': rendered['width'],
            'renderHeight': rendered['height'],
            'renderExifOrientation': rendered['exifOrientation'],
            'renderColorSpace': rendered['colorSpace'],
            'renderLutSha256': rendered['lutSha256'],
            'filterAppliedToCapture': data['filterAppliedToCapture'] ?? false
          });
        } catch (error) {
          await _update(work.requestId, {
            'renderStatus': 'failed',
            'renderError': error.toString(),
            'renderApplied': false
          });
          rethrow;
        }
      });
      _renderQueue =
          job.then<void>((_) {}, onError: (Object _, StackTrace __) {});
      return job.whenComplete(() {
        _renders.remove(work.requestId);
      });
    });
  }

  Future<SavedWork> export(SavedWork work) =>
      _exports.putIfAbsent(work.requestId, () async {
        try {
          final current = await render(work);
          final path = current.metadata?['renderedPath'] as String;
          final result = await (exportPhoto?.call(work.requestId, path) ??
              CameraBridge.exportPhoto(work.requestId, path));
          if (result['uri'] is! String ||
              !(result['uri'] as String).startsWith('content://'))
            throw StateError('系统相册未确认保存成功');
          return await _update(work.requestId,
              {'exportStatus': 'saved', 'exportUri': result['uri']});
        } catch (error) {
          await _update(work.requestId,
              {'exportStatus': 'failed', 'exportError': error.toString()});
          rethrow;
        } finally {
          _exports.remove(work.requestId);
        }
      });

  Future<SavedWork> capture(
      String requestId, Future<Map<String, dynamic>> Function() capture) async {
    final result =
        await capture(); // Failed captures must never create records.
    if (result['cancelled'] == true || result['canceled'] == true) {
      throw StateError('拍摄已取消');
    }
    final returnedId = result['requestId'] as String? ?? requestId;
    if (returnedId != requestId) throw StateError('拍照请求不匹配');
    final context = result['captureContext'] as Map?;
    if (context != null) {
      for (final key in ['sessionId', 'lens', 'aspectRatio']) {
        if (context[key] != null &&
            result[key] != null &&
            context[key] != result[key]) {
          throw StateError('拍照配置已变化：$key，请重新拍摄');
        }
      }
      final expected = context['filterRecipe'];
      final actual = result['filterRecipe'];
      if (expected is Map && actual is Map) {
        if (expected['id'] != actual['id'] ||
            expected['version'] != actual['version'] ||
            ((expected['strength'] as num).toDouble() -
                        (actual['strength'] as num).toDouble())
                    .abs() >
                0.00001) {
          throw StateError('拍摄滤镜与快门确认不一致，请重新拍摄');
        }
      }
    }
    final path = result['path'] as String?;
    if (path == null || path.isEmpty) throw StateError('没有拿到照片路径');
    final stable =
        (jsonDecode(jsonEncode(result)) as Map).cast<String, dynamic>();
    final operation =
        _pending.then((_) => _save(returnedId, File(path), stable));
    _pending =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  Future<SavedWork> _save(
      String requestId, File source, Map<String, dynamic> metadata) async {
    if (requestId.isEmpty) throw ArgumentError('requestId is required');
    final root = await directory();
    await root.create(recursive: true);
    final id = utf8
        .encode(requestId)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final record = File('${root.path}/$id.json');
    if (await record.exists()) {
      final saved = await _read(record);
      if (!await File(saved.path).exists()) throw StateError('保存的原图已丢失');
      return saved;
    }
    final original = File('${root.path}/$id.jpg');
    final temp = await source.copy('${original.path}.tmp');
    if (await temp.length() == 0) throw StateError('照片为空');
    await temp.rename(original.path);
    final pending = File('${record.path}.tmp');
    await pending.writeAsString(
        jsonEncode({
          'requestId': requestId,
          'metadata': {...metadata, 'requestId': requestId},
          'file': '$id.jpg',
          'createdAt': DateTime.now().toUtc().toIso8601String(),
        }),
        flush: true);
    await pending.rename(record.path);
    return SavedWork(
        requestId, original.path, {...metadata, 'requestId': requestId});
  }

  Future<SavedWork> _read(File record) async {
    final json =
        jsonDecode(await record.readAsString()) as Map<String, dynamic>;
    return SavedWork(
        json['requestId'] as String,
        '${record.parent.path}/${json['file']}',
        (json['metadata'] as Map?)?.cast<String, dynamic>());
  }

  Future<List<SavedWork>> load() async {
    await _pending;
    final root = await directory();
    if (!await root.exists()) return [];
    final records = await root
        .list()
        .where((f) => f is File && f.path.endsWith('.json'))
        .cast<File>()
        .toList();
    records
        .sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return Future.wait(records.map(_read));
  }
}
