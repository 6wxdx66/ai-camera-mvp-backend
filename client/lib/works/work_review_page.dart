import 'dart:io';
import 'dart:async';
import 'package:permission_handler/permission_handler.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'work_store.dart';
import 'work_export.dart';
import '../editor/photo_editor_page.dart';

class WorkReviewPage extends StatefulWidget {
  const WorkReviewPage(
      {super.key, required this.work, this.store, this.onZoomChanged});
  final SavedWork work;
  final WorkStore? store;
  final ValueChanged<bool>? onZoomChanged;
  @override
  State<WorkReviewPage> createState() => _WorkReviewPageState();
}

class _WorkReviewPageState extends State<WorkReviewPage> {
  late SavedWork work;
  bool _rendering = false, _exporting = false, _original = false;
  bool _exportMenuOpen = false;
  String? _renderError;
  final _transform = TransformationController();
  bool _zoomed = false;
  int _refreshGeneration = 0;
  WorkStore get _store => widget.store ?? WorkStore.instance;
  String? get _rendered => work.metadata?['renderStatus'] != 'failed' &&
          work.metadata?['renderedPath'] is String &&
          File(work.metadata!['renderedPath'] as String).existsSync()
      ? (work.metadata?['renderedPath'] as String?)
      : null;
  @override
  void initState() {
    super.initState();
    work = widget.work;
    _store.addListener(_changed);
    if (work.metadata?['filterRecipe'] is Map &&
        _rendered == null &&
        File(work.path).existsSync()) unawaited(_render());
  }

  void _changed() => unawaited(_refresh());
  Future<void> _refresh() async {
    final generation = ++_refreshGeneration;
    try {
      final works = await _store.load();
      for (final item in works) {
        if (item.requestId == widget.work.requestId &&
            mounted &&
            generation == _refreshGeneration) {
          setState(() => work = item);
          break;
        }
      }
    } catch (_) {/* The currently displayed photo remains available. */}
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    _transform.dispose();
    super.dispose();
  }

  Future<void> _render() async {
    if (_rendering) return;
    setState(() {
      _rendering = true;
      _renderError = null;
    });
    try {
      await _store.render(work);
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) setState(() => _renderError = '成片处理失败，原片已保留：$error');
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _export() async {
    if (_exporting || _exportMenuOpen) return;
    final selected = work;
    final originalProblem = _store.originalExportProblem(selected);
    final renderedProblem =
        _rendering ? '成片正在生成' : _store.renderedExportProblem(selected);
    _exportMenuOpen = true;
    try {
      final choice = await showModalBottomSheet<WorkExportChoice>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          builder: (sheet) {
            Widget option(WorkExportChoice choice, String label, IconData icon,
                    String? problem) =>
                ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  subtitle: problem == null ? null : Text(problem),
                  enabled: problem == null,
                  onTap: problem == null
                      ? () => Navigator.pop(sheet, choice)
                      : null,
                );
            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const ListTile(
                      title: Text('保存到相册'),
                      subtitle: Text('原片保存在应用内，保存后可在系统图库查看。')),
                  option(WorkExportChoice.rendered, '保存成片',
                      Icons.photo_outlined, renderedProblem),
                  option(WorkExportChoice.original, '保存原片',
                      Icons.image_outlined, originalProblem),
                  option(
                      WorkExportChoice.both,
                      '同时保存两张',
                      Icons.collections_outlined,
                      originalProblem ?? renderedProblem),
                  ListTile(
                      title: const Text('取消'),
                      onTap: () => Navigator.pop(sheet)),
                ]),
              ),
            );
          });
      if (choice == null || !mounted) return;
      setState(() => _exporting = true);
      final messenger = ScaffoldMessenger.of(context);
      final result = await _store.exportSelection(selected, choice,
          requestPermission: () async =>
              mounted && await Permission.storage.request().isGranted);
      if (!messenger.mounted) return;
      final messages = result.results.map((item) {
        final error = item.error;
        if (error == null)
          return '${item.kind.label}${item.reused ? '已在图库' : '已保存'}';
        String reason = '请单独重试';
        if (error is PlatformException &&
            error.code == 'STORAGE_PERMISSION_REQUIRED') {
          reason = '未获得相册写入权限';
        } else if (error is PlatformException &&
            error.message == 'JPEG_NOT_READABLE') {
          reason = '照片无法读取';
        } else if (error is PlatformException) {
          reason = '请检查存储空间后重试';
        } else if (error is StateError) {
          reason = error.message;
        }
        return '${item.kind.label}保存失败，$reason';
      });
      messenger.showSnackBar(SnackBar(
          content: Text(
        result.sameFile && result.results.every((item) => item.error == null)
            ? '原片和成片是同一文件，图库保留一份副本'
            : messages.join('。'),
      )));
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法读取作品，请重试')));
    } finally {
      _exportMenuOpen = false;
      if (mounted && _exporting) setState(() => _exporting = false);
    }
  }

  String get _filterSummary {
    final data = work.metadata ?? {};
    final edited = data['committedEditRecipe'] as Map?;
    final recipe = (edited?['filter'] ?? data['filterRecipe']) as Map?;
    final id = recipe?['id'] ?? data['recipeId'];
    final name = const {
          'original': '原色',
          'film': '胶片',
          'ccd': 'CCD',
          'instant': '拍立得'
        }[id] ??
        '滤镜未知';
    final strength = recipe?['strength'] ?? data['strength'];
    final percent = strength is num
        ? '${(strength * 100).toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}%'
        : '强度未知';
    final captured = work.capturedAt?.toLocal();
    final time = captured == null
        ? '拍摄时间未知'
        : '${captured.year}-${captured.month.toString().padLeft(2, '0')}-${captured.day.toString().padLeft(2, '0')} ${captured.hour.toString().padLeft(2, '0')}:${captured.minute.toString().padLeft(2, '0')}';
    return '$name · $percent\n当前显示：${_original || _rendered == null ? '原片' : '滤镜成片'} · $time';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(title: const Text('照片详情'), actions: [
          IconButton(
              tooltip: '编辑照片',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _exporting
                  ? null
                  : () async {
                      await Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) =>
                              PhotoEditorPage(work: work, store: _store)));
                      if (mounted) await _refresh();
                    }),
          TextButton(
              onPressed: _rendered != null && !_rendering
                  ? () => setState(() => _original = !_original)
                  : null,
              child: Text(_original ? '看成片' : '看原片')),
          IconButton(
              tooltip: '保存到相册',
              onPressed: _exporting ? null : _export,
              icon: _exporting
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.save_alt)),
          if (kDebugMode)
            IconButton(
                tooltip: '复制本次拍摄数据',
                icon: const Icon(Icons.copy),
                onPressed: () async {
                  if (work.metadata == null) {
                    ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('这张旧照片没有校准数据')));
                    return;
                  }
                  final data = {
                    ...work.metadata!,
                    'savedOriginalPath': work.path
                  };
                  const fields = [
                    'requestId',
                    'lens',
                    'aspectRatio',
                    'viewSizePx',
                    'contentRect',
                    'cropRect',
                    'cropSpace',
                    'sourceWidth',
                    'sourceHeight',
                    'jpegWidth',
                    'jpegHeight',
                    'jpegOrientedWidth',
                    'jpegOrientedHeight',
                    'exifOrientation',
                    'rotationDegrees',
                    'previewMirrored',
                    'jpegMirrored',
                    'jpegToViewMatrix',
                    'viewToJpegMatrix',
                    'sourceCropRect',
                    'sourceSpace',
                    'sourceRotationDegrees',
                    'sourceToOrientedJpegMatrix',
                    'captureContext',
                    'calibrationTaps'
                  ];
                  data['missingFields'] =
                      fields.where((key) => !data.containsKey(key)).toList();
                  await Clipboard.setData(ClipboardData(
                      text: const JsonEncoder.withIndent('  ').convert(data)));
                  if (context.mounted)
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('已复制')));
                })
        ]),
        body: Column(children: [
          if (_rendering)
            const Padding(padding: EdgeInsets.all(8), child: Text('正在生成滤镜成片…')),
          if (_renderError != null)
            Padding(
                padding: const EdgeInsets.all(8),
                child: Column(children: [
                  Text(_renderError!),
                  TextButton(onPressed: _render, child: const Text('重试生成成片'))
                ])),
          Padding(
              padding: const EdgeInsets.all(8),
              child: Text(_filterSummary,
                  key: const ValueKey('photo-filter-summary'),
                  textAlign: TextAlign.center)),
          Expanded(
              child: Center(
                  child: InteractiveViewer(
                      transformationController: _transform,
                      panEnabled: _zoomed,
                      onInteractionUpdate: (_) {
                        final zoomed =
                            _transform.value.getMaxScaleOnAxis() > 1.01;
                        if (zoomed != _zoomed) {
                          setState(() => _zoomed = zoomed);
                          widget.onZoomChanged?.call(zoomed);
                        }
                      },
                      child: Image.file(
                        File(!_original && _rendered != null
                            ? _rendered!
                            : work.path),
                        errorBuilder: (_, __, ___) => const Padding(
                            padding: EdgeInsets.all(24),
                            child: Text('这张照片的文件已丢失或无法读取，其他作品仍可查看',
                                textAlign: TextAlign.center)),
                      )))),
        ]),
      );
}
