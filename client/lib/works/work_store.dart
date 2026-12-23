import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'work_index.dart';
import 'work_export.dart';
import '../editor/edit_recipe.dart';
import '../editor/editor_render_adapter.dart';
import '../camera/capture_request.dart';

import 'package:path_provider/path_provider.dart';
import '../native/camera_bridge.dart';

class SavedWork {
  const SavedWork(this.requestId, this.path,
      [this.metadata, this.index = const {}]);
  final String requestId;
  final String path;
  final Map<String, dynamic>? metadata;
  final Map<String, dynamic> index;
  DateTime? get capturedAt =>
      DateTime.tryParse(index['capturedAt']?.toString() ?? '');
  String get filterLabel => index['filterName'] as String? ?? '滤镜未知';
}

/// One atomic record per request; originals live outside camera/temp caches.
class WorkStore extends ChangeNotifier {
  WorkStore(this.directory,
      {this.renderPhoto,
      this.exportPhoto,
      this.createThumbnail,
      this.thumbnailDirectory});
  final Future<String> Function(String, String)? createThumbnail;
  final Future<Directory> Function()? thumbnailDirectory;
  final _thumbnailJobs = <String, Future<String?>>{};
  final _catalog = <String, SavedWork>{};
  final List<String> loadWarnings = [];
  bool _loaded = false;
  Future<void>? _loading;
  final Future<Map<String, dynamic>> Function(
      String, Map<String, dynamic>, String)? renderPhoto;
  final Future<Map<String, dynamic>> Function(String, String)? exportPhoto;
  final _renders = <String, Future<SavedWork>>{};
  final _exports = <(String, WorkExportChoice), Future<WorkExportBatch>>{};
  Future<void> _exportQueue = Future<void>.value();
  final Future<Directory> Function() directory;
  static final instance = WorkStore(() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/works'));
  Future<void> _pending = Future<void>.value();
  final _editJobs = <String, Future<SavedWork>>{};
  static final _recordWrites = <String, Future<void>>{};
  static final _activeEdits = <String, (EditRecipe, Future<SavedWork>)>{};
  static final _activeCaptureRenders = <String, Future<SavedWork>>{};

  Future<String> _recordKey(File record) async => p.canonicalize(p.join(
      await record.parent.resolveSymbolicLinks(), p.basename(record.path)));

  // All mutations of a work record and its draft use the same queue, even
  // when another WorkStore instance points to the same directory.
  Future<T> _mutate<T>(File record, Future<T> Function() operation) async {
    final key = await _recordKey(record);
    final result =
        (_recordWrites[key] ?? Future<void>.value()).then((_) => operation());
    final tail =
        result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _recordWrites[key] = tail;
    try {
      return await result;
    } finally {
      if (identical(_recordWrites[key], tail)) _recordWrites.remove(key);
    }
  }

  Future<SavedWork> commitEdit(SavedWork work, EditRecipe recipe) async {
    final key = await _recordKey(await _record(work.requestId));
    final active = _activeEdits[key];
    if (active != null) {
      if (active.$1.same(recipe)) return active.$2;
      throw StateError('此照片已有编辑正在保存，请完成后重试');
    }
    final task = _commitEdit(work, recipe);
    _activeEdits[key] = (recipe, task);
    _editJobs[work.requestId] = task;
    try {
      return await task;
    } finally {
      _activeEdits.remove(key);
      _editJobs.remove(work.requestId);
    }
  }

  Future<SavedWork> _commitEdit(SavedWork work, EditRecipe recipe) async {
    final session = await loadEditSession(work);
    final renderId = CaptureRequest.newId();
    await _writeDraft(
        work.requestId,
        EditDraft(
                workId: work.requestId,
                requestId: work.requestId,
                originalReference: session.originalReference,
                recipe: recipe,
                updatedAt: DateTime.now(),
                captureRecipe: session.captureRecipe,
                committedAtEntry: session.committedRecipe)
            .toJson(),
        owner: renderId);
    final caps = await CameraBridge.getRenderCapabilities();
    final request =
        EditorRenderAdapter(capabilities: caps).formalRequest(recipe);
    final watch = Stopwatch()..start();
    final result = await CameraBridge.renderCombined({
      ...request,
      'inputPath': work.path,
      'requestId': work.requestId,
      'renderId': renderId
    });
    final output = result['renderedPath'];
    final root = await directory();
    if (result['success'] != true ||
        result['renderVersion'] != 2 ||
        result['renderId'] != renderId ||
        result['requestId'] != work.requestId ||
        result['originalPath'] is! String ||
        p.normalize(result['originalPath'] as String) !=
            p.normalize(work.path) ||
        output is! String ||
        !p.isWithin(p.join(root.parent.path, 'renders'), p.normalize(output)) ||
        p.normalize(output) == p.normalize(work.path) ||
        !await File(output).exists() ||
        await File(output).length() == 0 ||
        !EditorRenderAdapter.matchesRecipe(result, request, recipe) ||
        result['width'] is! num ||
        !(result['width'] as num).isFinite ||
        (result['width'] as num) <= 0 ||
        result['height'] is! num ||
        !(result['height'] as num).isFinite ||
        (result['height'] as num) <= 0)
      throw StateError('成片回执与作品不一致，旧成片和草稿已保留');
    final header = await File(output).openRead(0, 2).first;
    if (header.length != 2 || header[0] != 255 || header[1] != 216)
      throw StateError('成片不是可读取JPEG');
    final saved = await _update(
        work.requestId,
        {
          'renderedPath': output,
          'renderStatus': 'ready',
          'renderApplied': true,
          'renderRecipe': recipe.filter,
          'renderWidth': result['width'],
          'renderHeight': result['height'],
          'renderExifOrientation': result['outputExifOrientation'],
          'renderColorSpace': result['colorSpace'],
          'renderLutSha256': result['lutSha256'],
          'exportStatus': 'not_exported',
          'exportUri': null,
          'exportError': null,
          'renderError': null,
          'editRenderReceipt': result,
          'renderDurationMs': result['renderDurationMs'],
          'editRoundTripMs': watch.elapsedMilliseconds
        },
        indexChanges: _resetThumbnail,
        rootChanges: {
          'editing': {'committedRecipe': recipe.toJson(), 'renderId': renderId}
        });
    try {
      await _writeDraft(work.requestId, null, expectedOwner: renderId);
    } catch (_) {
      /* Committed image stays valid; draft remains recoverable. */
    }
    return saved;
  }

  static const _resetThumbnail = {
    'thumbnailRelativePath': null,
    'thumbnailKey': null,
  };

  Future<File> _editFile(String id) async => File(p.join(
      (await directory()).path,
      'edit_drafts',
      '${utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}.json'));

  Future<EditSession> loadEditSession(SavedWork work) async {
    await load();
    final record = await _record(work.requestId);
    final data = await _readData(record);
    final saved = _workFromData(record, data);
    if (p.normalize(saved.path) != p.normalize(work.path))
      throw StateError('编辑请求与作品不匹配');
    final reference = saved.index['originalRelativePath'] as String;
    final metadata = saved.metadata ?? const <String, dynamic>{};
    final capture = (metadata['filterRecipe'] as Map?)?.cast<String, dynamic>();
    final historicalFilter = metadata['recipeId'] is String
        ? <String, dynamic>{
            'id': metadata['recipeId'],
            'version': metadata['recipeVersion'],
            'strength': metadata['strength'],
            if (metadata['committedEditRecipe'] == null)
              'lutSha256': metadata['renderLutSha256'],
          }
        : null;
    final editing = data['editing'] as Map?;
    final committedRaw = editing?['committedRecipe'];
    final committed = committedRaw is Map
        ? EditRecipe.fromJson(Map<String, dynamic>.from(committedRaw))
        : null;
    EditDraft? draft;
    String? warning;
    final file = await _editFile(work.requestId);
    try {
      if (await file.exists()) {
        final envelope = jsonDecode(await file.readAsString()) as Map;
        if (envelope['schemaVersion'] != 1 ||
            envelope['requestId'] != work.requestId ||
            !envelope.containsKey('draft'))
          throw const FormatException('草稿版本或作品不匹配');
        if (envelope['draft'] != null) {
          draft = EditDraft.fromJson(
              Map<String, dynamic>.from(envelope['draft'] as Map));
          if (draft.requestId != work.requestId ||
              draft.workId != work.requestId ||
              p.normalize(draft.originalReference) != p.normalize(reference))
            throw const FormatException('草稿照片引用不匹配');
          // A stop between publishing the index and clearing this render's
          // draft must not bring the already committed draft back on restart.
          if (committed != null &&
              envelope['editRenderId'] != null &&
              envelope['editRenderId'] == editing?['renderId']) {
            draft = null;
          }
        }
      }
    } catch (_) {
      draft = null;
      warning = '这份草稿无法读取，原片和已有成片未改变';
    }
    // Never resurrect a discarded/corrupt draft from a stale .bak or .tmp.
    return EditSession(
        originalReference: reference,
        captureRecipe: capture != null
            ? CaptureRequest.snapshot(capture)
            : historicalFilter == null
                ? null
                : CaptureRequest.snapshot(historicalFilter),
        committedRecipe: committed,
        draft: draft,
        warning: warning);
  }

  Future<void> saveEditDraft(SavedWork work, EditDraft draft) async {
    final session = await loadEditSession(work);
    if (draft.workId != work.requestId ||
        draft.requestId != work.requestId ||
        p.normalize(draft.originalReference) !=
            p.normalize(session.originalReference))
      throw StateError('草稿不能用于其他作品');
    final canonical = EditDraft(
        workId: work.requestId,
        requestId: work.requestId,
        originalReference: session.originalReference,
        recipe: draft.recipe,
        updatedAt: DateTime.now().toUtc(),
        captureRecipe: session.captureRecipe,
        committedAtEntry: session.committedRecipe);
    await _writeDraft(work.requestId, canonical.toJson());
  }

  Future<void> discardEditDraft(SavedWork work) async {
    await loadEditSession(work);
    await _writeDraft(work.requestId, null);
  }

  Future<void> _writeDraft(String id, Map<String, dynamic>? draft,
      {String? owner, String? expectedOwner}) {
    final operation = _pending.then((_) async {
      await _mutate(await _record(id), () async {
        final file = await _editFile(id);
        if (expectedOwner != null) {
          if (!await file.exists()) return;
          final current = jsonDecode(await file.readAsString()) as Map;
          if (current['editRenderId'] != expectedOwner) return;
        }
        await file.parent.create(recursive: true);
        await _write(file, {
          'schemaVersion': 1,
          'requestId': id,
          'draft': draft,
          if (owner != null) 'editRenderId': owner,
          'updatedAt': DateTime.now().toUtc().toIso8601String()
        });
      });
    });
    _pending =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }

  /// Wait for owned file handles/jobs before maintenance or test teardown.
  Future<void> whenIdle() async {
    do {
      final jobs = <Future<dynamic>>[
        ..._renders.values,
        ..._editJobs.values,
        ..._exports.values,
        ..._thumbnailJobs.values
      ];
      await Future.wait(jobs.map((job) =>
          job.then<void>((_) {}, onError: (Object _, StackTrace __) {})));
      await _pending;
    } while (_renders.isNotEmpty ||
        _editJobs.isNotEmpty ||
        _exports.isNotEmpty ||
        _thumbnailJobs.isNotEmpty);
  }

  Future<void> _write(File record, Map<String, dynamic> data) async {
    final temp = File('${record.path}.tmp');
    await temp.writeAsString(jsonEncode(data), flush: true);
    if (await record.exists()) {
      // Retain the previous valid record until the replacement is durable.
      var valid = false;
      try {
        jsonDecode(await record.readAsString());
        valid = true;
      } catch (_) {/* Existing recovery copy stays intact. */}
      if (valid) await record.copy('${record.path}.bak');
    }
    await temp.rename(record.path);
  }

  void _changed(SavedWork work) {
    _catalog[work.requestId] = work;
    notifyListeners();
  }

  Future<String?> bestPhoto(SavedWork work) async {
    final rendered = work.metadata?['renderedPath'];
    if (work.metadata?['renderStatus'] != 'failed' &&
        rendered is String &&
        await File(rendered).exists()) return rendered;
    return await File(work.path).exists() ? work.path : null;
  }

  Future<String?> thumbnail(SavedWork work) {
    final jobKey =
        '${work.requestId}:${work.metadata?['renderedPath']}:${work.metadata?['renderStatus']}';
    return _thumbnailJobs.putIfAbsent(jobKey, () {
      final job = () async {
        final source = await bestPhoto(work);
        if (source == null) return null;
        final stat = await File(source).stat();
        final key =
            '$source:${stat.modified.microsecondsSinceEpoch}:${stat.size}:${work.metadata?['renderStatus']}';
        final current = _catalog[work.requestId] ?? work;
        final cache =
            await (thumbnailDirectory?.call() ?? getTemporaryDirectory());
        final old = current.index['thumbnailRelativePath'];
        if (current.index['thumbnailKey'] == key && old is String) {
          final path = p.join(cache.path, old);
          if (await File(path).exists()) return path;
        }
        final path = await (createThumbnail?.call(source, key) ??
            CameraBridge.createThumbnail(source, key));
        if (!await File(path).exists()) throw StateError('缩略图生成失败');
        final updated = await _update(work.requestId, {},
            indexChanges: {
              'thumbnailRelativePath': p.relative(path, from: cache.path),
              'thumbnailKey': key
            },
            onlyIf: (latest) async =>
                latest.metadata?['renderStatus'] ==
                    work.metadata?['renderStatus'] &&
                await bestPhoto(latest) == source);
        return updated.index['thumbnailKey'] == key ? path : null;
      }();
      return job.whenComplete(() {
        _thumbnailJobs.remove(jobKey);
      });
    });
  }

  Future<File> _record(String id) async => File(
      '${(await directory()).path}/${utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0')).join()}.json');
  Future<SavedWork> _update(String id, Map<String, dynamic> changes,
      {Map<String, dynamic> indexChanges = const {},
      Map<String, dynamic> rootChanges = const {},
      FutureOr<bool> Function(SavedWork)? onlyIf}) {
    final result = _pending.then((_) async {
      final record = await _record(id);
      return _mutate(record, () async {
        final data = await _readData(record, recover: true);
        if (onlyIf != null) {
          final current = _workFromData(record, data);
          if (!await onlyIf(current)) return current;
        }
        final stamp = await record.lastModified();
        data.addAll(rootChanges);
        data['metadata'] = {...(data['metadata'] as Map? ?? {}), ...changes};
        data['updatedAt'] = DateTime.now().toUtc().toIso8601String();
        data['schemaVersion'] = WorkIndex.version;
        data['index'] = {
          ...WorkIndex.build(data, record.parent),
          ...indexChanges
        };
        await _write(record, data);
        await record.setLastModified(stamp);
        final work = _workFromData(record, data);
        _changed(work);
        return work;
      });
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<SavedWork> render(SavedWork work) {
    return _renders.putIfAbsent(work.requestId, () {
      final job = () async {
        final key = await _recordKey(await _record(work.requestId));
        final active = _activeCaptureRenders[key];
        if (active != null) return active;
        final task = _renderCapture(work);
        _activeCaptureRenders[key] = task;
        try {
          return await task;
        } finally {
          _activeCaptureRenders.remove(key);
        }
      }();
      return job.whenComplete(() {
        _renders.remove(work.requestId);
      });
    });
  }

  static bool _canApplyCaptureRender(SavedWork work) =>
      work.metadata?['committedEditRecipe'] == null;

  Future<SavedWork> _renderCapture(SavedWork work) async {
    final current = await _read(await _record(work.requestId));
    // Capture recipes cannot regenerate an edited rendition, even when
    // that rendition is missing from disk.
    if (!_canApplyCaptureRender(current)) return current;
    final data = current.metadata ?? {};
    final existing = data['renderedPath'];
    if (data['renderStatus'] == 'ready' &&
        existing is String &&
        await File(existing).exists()) return current;
    final raw = data['filterRecipe'];
    if (raw is! Map) throw StateError('这张旧照片缺少拍摄配方，仍可查看原片');
    final recipe = (jsonDecode(jsonEncode(raw)) as Map).cast<String, dynamic>();
    final started = await _update(
        work.requestId, {'renderStatus': 'processing', 'renderError': null},
        onlyIf: _canApplyCaptureRender);
    if (!_canApplyCaptureRender(started)) return started;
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
          ((rendered['strength'] as num) - (recipe['strength'] as num)).abs() >
              0.00001 ||
          path is! String ||
          path == current.path ||
          !await File(path).exists() ||
          await File(path).length() == 0) {
        throw StateError('成片回执与照片配方不一致或文件无效');
      }
      return await _update(
          work.requestId,
          {
            'renderStatus': 'ready',
            'renderedPath': path,
            'exportStatus': 'not_exported',
            'exportUri': null,
            'exportError': null,
            'renderApplied': rendered['renderApplied'] == true,
            'renderRecipe': recipe,
            'renderDurationMs': rendered['renderDurationMs'],
            'renderWidth': rendered['width'],
            'renderHeight': rendered['height'],
            'renderExifOrientation': rendered['exifOrientation'],
            'renderColorSpace': rendered['colorSpace'],
            'renderLutSha256': rendered['lutSha256'],
            'filterAppliedToCapture': data['filterAppliedToCapture'] ?? false
          },
          indexChanges: _resetThumbnail,
          onlyIf: _canApplyCaptureRender);
    } catch (error) {
      final latest = await _update(
          work.requestId,
          {
            'renderStatus': 'failed',
            'renderError': error.toString(),
            'renderApplied': false
          },
          onlyIf: _canApplyCaptureRender);
      if (!_canApplyCaptureRender(latest)) {
        if (kDebugMode) {
          debugPrint(
              'Ignored superseded capture render failure for ${work.requestId}: $error');
        }
        return latest;
      }
      rethrow;
    }
  }

  // Retain the previous programmatic entry point and its render-on-demand
  // behavior. The detail menu exports existing files only.
  Future<SavedWork> export(SavedWork work) async {
    final record = await _read(await _record(work.requestId));
    final current =
        renderedExportProblem(record) == null ? record : await render(record);
    final batch = await exportSelection(current, WorkExportChoice.rendered);
    final error = batch.results.single.error;
    if (error != null) throw error;
    return _read(await _record(work.requestId));
  }

  String? renderedExportProblem(SavedWork work) {
    final data = work.metadata ?? {};
    if (_editJobs.containsKey(work.requestId) ||
        data['renderStatus'] == 'processing') {
      return '成片正在生成';
    }
    if (data['renderStatus'] == 'failed') return '成片生成失败';
    final path = data['renderedPath'];
    if (path is! String || !File(path).existsSync()) return '成片尚未生成或文件已丢失';
    return null;
  }

  String? originalExportProblem(SavedWork work) {
    try {
      final file = File(work.path);
      if (!file.existsSync()) return '原片文件已丢失';
      final id = utf8
          .encode(work.requestId)
          .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
          .join();
      if (p.basename(file.resolveSymbolicLinksSync()) != '$id.jpg') {
        return '原片路径与当前作品不匹配';
      }
      return null;
    } on FileSystemException {
      return '原片无法读取';
    }
  }

  Future<String> _originalExportPath(SavedWork work) async {
    final root = await (await directory()).resolveSymbolicLinks();
    final file = File(work.path);
    if (!await file.exists()) throw StateError('原片文件已丢失');
    final canonical = await file.resolveSymbolicLinks();
    final expected =
        p.basenameWithoutExtension((await _record(work.requestId)).path);
    if (!p.equals(p.dirname(canonical), root) ||
        p.basename(canonical) != '$expected.jpg') {
      throw StateError('原片路径与当前作品不匹配');
    }
    return canonical;
  }

  Future<WorkExportBatch> exportSelection(
    SavedWork work,
    WorkExportChoice choice, {
    Future<bool> Function()? requestPermission,
  }) {
    final key = (work.requestId, choice);
    return _exports.putIfAbsent(key, () {
      // Resolve both inputs at selection time, before waiting on older exports.
      final selected = _record(work.requestId).then(_read);
      final operation = Future.wait<void>([
        _exportQueue,
        selected.then<void>((_) {}),
      ]).then((_) async {
        final current = await selected;
        final kinds = switch (choice) {
          WorkExportChoice.original => [WorkExportKind.original],
          WorkExportChoice.rendered => [WorkExportKind.rendered],
          WorkExportChoice.both => [
              WorkExportKind.original,
              WorkExportKind.rendered
            ],
        };
        final paths = <WorkExportKind, String>{};
        final errors = <WorkExportKind, Object>{};
        for (final kind in kinds) {
          try {
            final String path;
            if (kind == WorkExportKind.original) {
              path = await _originalExportPath(current);
            } else {
              final problem = renderedExportProblem(current);
              if (problem != null) throw StateError(problem);
              path = current.metadata!['renderedPath'] as String;
              if (exportPhoto == null) {
                final canonical = await File(path).resolveSymbolicLinks();
                final parent =
                    await (await directory()).parent.resolveSymbolicLinks();
                if (!p.isWithin(p.join(parent, 'renders'), canonical)) {
                  if (!p.equals(
                      canonical, await _originalExportPath(current))) {
                    throw StateError('成片路径与当前作品不匹配');
                  }
                }
              }
            }
            final stream = await File(path).open();
            try {
              final header = await stream.read(2);
              if (header.length != 2 || header[0] != 255 || header[1] != 216) {
                throw StateError('${kind.label}无法读取');
              }
            } finally {
              await stream.close();
            }
            paths[kind] = path;
          } catch (error) {
            errors[kind] = error;
          }
        }
        var sameFile = false;
        if (paths.length == 2) {
          try {
            sameFile = await FileSystemEntity.identical(
                paths[WorkExportKind.original]!,
                paths[WorkExportKind.rendered]!);
          } on FileSystemException {
            // Each copy still handles a source that disappeared after selection.
          }
        }
        final results = <WorkExportResult>[];
        for (final kind in kinds) {
          final path = paths[kind];
          if (path == null) {
            results.add(WorkExportResult(kind, error: errors[kind]));
            continue;
          }
          final same = sameFile && kind == WorkExportKind.rendered;
          final previous = same ? results.first : null;
          results.add(await _exportTarget(
              current, kind, path, requestPermission, previous));
        }
        return WorkExportBatch(results, sameFile: sameFile);
      });
      _exportQueue =
          operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
      return operation.whenComplete(() {
        _exports.remove(key);
      });
    });
  }

  Future<WorkExportResult> _exportTarget(
    SavedWork work,
    WorkExportKind kind,
    String path,
    Future<bool> Function()? requestPermission,
    WorkExportResult? sameFile,
  ) async {
    String? uri;
    bool reused = false;
    Object? failure;
    try {
      if (sameFile != null) {
        if (sameFile.error != null) throw sameFile.error!;
        uri = sameFile.uri;
        reused = true;
      } else {
        Future<Map<String, dynamic>> send() =>
            exportPhoto?.call(work.requestId, path) ??
            CameraBridge.exportPhoto(work.requestId, path, kind: kind.name);
        Map<String, dynamic> receipt;
        try {
          receipt = await send();
        } on PlatformException catch (error) {
          if (error.code != 'STORAGE_PERMISSION_REQUIRED' ||
              requestPermission == null ||
              !await requestPermission()) rethrow;
          receipt = await send();
        }
        if (receipt['uri'] is! String ||
            !(receipt['uri'] as String).startsWith('content://')) {
          throw StateError('系统图库未确认保存');
        }
        uri = receipt['uri'] as String;
        reused = receipt['reused'] == true;
      }
    } catch (error) {
      failure = error;
    }
    final status = failure == null ? 'saved' : 'failed';
    try {
      await _update(
          work.requestId,
          kind == WorkExportKind.original
              ? {'originalExportStatus': status, 'originalExportUri': uri}
              : {
                  'exportStatus': status,
                  'exportUri': uri,
                  'exportError': failure?.toString()
                }, onlyIf: (latest) {
        final actual = kind == WorkExportKind.original
            ? latest.path
            : latest.metadata?['renderedPath'];
        final expected = kind == WorkExportKind.original
            ? work.path
            : work.metadata?['renderedPath'];
        return actual == expected;
      });
    } catch (error) {
      // A successful MediaStore write can be reused on retry even if index I/O failed.
      if (uri == null) failure ??= error;
    }
    return WorkExportResult(kind, uri: uri, reused: reused, error: failure);
  }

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
    return _mutate(record, () async {
      if (await record.exists() ||
          await File('${record.path}.bak').exists() ||
          await File('${record.path}.tmp').exists()) {
        final saved =
            _workFromData(record, await _readData(record, recover: true));
        if (!await File(saved.path).exists()) throw StateError('保存的原图已丢失');
        return saved;
      }
      final original = File('${root.path}/$id.jpg');
      if (!await original.exists()) {
        final temp = await source.copy('${original.path}.tmp');
        if (await temp.length() == 0) throw StateError('照片为空');
        await temp.rename(original.path);
      } else if (await original.length() == 0) {
        throw StateError('已有原片文件异常，已保留以便恢复');
      }
      final data = <String, dynamic>{
        'requestId': requestId,
        'metadata': {...metadata, 'requestId': requestId},
        'file': '$id.jpg',
        'createdAt': (metadata['captureContext'] as Map?)?['createdAt'] ??
            metadata['createdAt'] ??
            DateTime.now().toUtc().toIso8601String(),
        'captureTimeSource':
            (metadata['captureContext'] as Map?)?['createdAt'] != null
                ? 'shutterSnapshot'
                : metadata['createdAt'] != null
                    ? 'captureMetadata'
                    : 'recordCreatedAt',
      };
      data['schemaVersion'] = WorkIndex.version;
      data['updatedAt'] = data['createdAt'];
      data['index'] = WorkIndex.build(data, root);
      await _write(record, data);
      final work = await _read(record);
      _changed(work);
      return work;
    });
  }

  Future<Map<String, dynamic>> _readData(File record,
      {bool recover = false}) async {
    Map<String, dynamic>? data;
    for (final file in [
      record,
      File('${record.path}.bak'),
      File('${record.path}.tmp')
    ]) {
      try {
        final candidate =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        if (candidate['requestId'] is! String || candidate['file'] is! String)
          continue;
        data = candidate;
        if (recover && file.path != record.path) {
          await _write(record, data);
          loadWarnings.add('已恢复一条中断记录');
        }
        break;
      } catch (_) {/* Keep all originals if a record cannot be recovered. */}
    }
    if (data == null) throw const FormatException('作品记录损坏，原文件已保留');
    return data;
  }

  Future<SavedWork> _read(File record, {bool migrate = false}) async {
    final data = await _readData(record, recover: migrate);
    final index = WorkIndex.build(data, record.parent);
    if (migrate && (data['schemaVersion'] as num? ?? 0) < WorkIndex.version) {
      final stamp = await record.lastModified();
      data['index'] = index;
      data['schemaVersion'] = WorkIndex.version;
      try {
        await _write(record, data);
        await record.setLastModified(stamp);
      } catch (_) {
        loadWarnings.add('旧作品升级暂未写入，仍可读取，原记录已保留');
      }
    }
    return _workFromData(record, data);
  }

  SavedWork _workFromData(File record, Map<String, dynamic> data) {
    final index = WorkIndex.build(data, record.parent);
    final metadata = (data['metadata'] as Map?)?.cast<String, dynamic>();
    final rendered = index['renderedRelativePath'];
    return SavedWork(
        data['requestId'] as String,
        WorkIndex.resolve(
            record.parent, index['originalRelativePath'] as String),
        metadata == null
            ? null
            : {
                ...metadata,
                if (data['editing'] is Map)
                  'committedEditRecipe':
                      (data['editing'] as Map)['committedRecipe'],
                if (rendered is String)
                  'renderedPath': WorkIndex.resolve(record.parent, rendered)
              },
        index);
  }

  Future<List<SavedWork>> load() async {
    if (!_loaded) {
      if (_loading == null) {
        _loading = _pending.then((_) async {
          final root = await directory();
          if (await root.exists()) {
            final records = await root
                .list()
                .where((f) =>
                    f is File &&
                    (f.path.endsWith('.json') ||
                        f.path.endsWith('.json.tmp') ||
                        f.path.endsWith('.json.bak')))
                .toList();
            final paths = records
                .map((f) => f.path.replaceFirst(RegExp(r'\.(tmp|bak)$'), ''))
                .toSet();
            for (final path in paths) {
              try {
                final record = File(path);
                final work =
                    await _mutate(record, () => _read(record, migrate: true));
                _catalog[work.requestId] = work;
              } catch (_) {
                loadWarnings.add('一条作品记录无法读取，已保留以便恢复');
              }
            }
          }
          _loaded = true;
        });
        _pending =
            _loading!.then<void>((_) {}, onError: (Object _, StackTrace __) {});
      }
      try {
        await _loading;
      } catch (_) {
        _loading = null;
        rethrow;
      }
    }
    await _pending;
    final works = _catalog.values.toList();
    works.sort((a, b) {
      final order = (b.capturedAt?.microsecondsSinceEpoch ?? 0)
          .compareTo(a.capturedAt?.microsecondsSinceEpoch ?? 0);
      return order != 0 ? order : b.requestId.compareTo(a.requestId);
    });
    return works;
  }
}
