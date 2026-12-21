import 'dart:io';
import 'dart:async';
import 'package:permission_handler/permission_handler.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'work_store.dart';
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
  String? _renderError;
  final _transform = TransformationController();
  bool _zoomed = false;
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
    try {
      final works = await _store.load();
      for (final item in works) {
        if (item.requestId == widget.work.requestId && mounted) {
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
      final next = await _store.render(work);
      if (mounted) setState(() => work = next);
    } catch (error) {
      if (mounted) setState(() => _renderError = '成片处理失败，原片已保留：$error');
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _export() async {
    if (_exporting || _rendering || _rendered == null) return;
    setState(() => _exporting = true);
    try {
      SavedWork result;
      try {
        result = await _store.export(work);
      } on PlatformException catch (error) {
        if (error.code != 'STORAGE_PERMISSION_REQUIRED') rethrow;
        if (!await Permission.storage.request().isGranted)
          throw StateError('未获得相册写入权限');
        result = await _store.export(work);
      }
      if (mounted) {
        setState(() => work = result);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已保存到系统相册 Pictures/光迹')));
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('保存失败，原片和成片均保留：$error')));
    } finally {
      if (mounted) setState(() => _exporting = false);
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
          TextButton(
              onPressed: _rendered != null &&
                      !_exporting &&
                      work.metadata?['exportStatus'] != 'saved'
                  ? _export
                  : null,
              child: Text(_exporting
                  ? '保存中…'
                  : work.metadata?['exportStatus'] == 'saved'
                      ? '已保存'
                      : '保存成片')),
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
