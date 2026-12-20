import 'dart:io';
import 'dart:async';
import 'package:permission_handler/permission_handler.dart';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'work_store.dart';

class WorkReviewPage extends StatefulWidget {
  const WorkReviewPage({super.key, required this.work, this.store});
  final SavedWork work;
  final WorkStore? store;
  @override
  State<WorkReviewPage> createState() => _WorkReviewPageState();
}

class _WorkReviewPageState extends State<WorkReviewPage> {
  late SavedWork work;
  bool _rendering = false, _exporting = false, _original = false;
  String? _renderError;
  WorkStore get _store => widget.store ?? WorkStore.instance;
  String? get _rendered => work.metadata?['renderStatus'] == 'ready'
      ? (work.metadata?['renderedPath'] as String?)
      : null;
  @override
  void initState() {
    super.initState();
    work = widget.work;
    if (work.metadata?['filterRecipe'] is Map) unawaited(_render());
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
    final recipe = data['filterRecipe'] as Map?;
    final id = data['recipeId'] ?? recipe?['id'];
    final name = const {
          'original': '原色',
          'film': '胶片',
          'ccd': 'CCD',
          'instant': '拍立得'
        }[id] ??
        '滤镜未知';
    final strength = data['strength'] ?? recipe?['strength'];
    final percent = strength is num ? '${(strength * 100).round()}%' : '强度未知';
    final preview = data['filterAppliedToPreview'];
    final applied = preview == true
        ? '预览生效'
        : preview == false
            ? '预览未应用'
            : '预览状态未知';
    final shortId = work.requestId.length > 12
        ? work.requestId.substring(work.requestId.length - 12)
        : work.requestId;
    return '$name · $percent · $applied\n当前显示：${_original || _rendered == null ? '原片' : '滤镜成片'} · $shortId';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('照片回看'), actions: [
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
          if (kDebugMode)
            Padding(
                padding: const EdgeInsets.all(8),
                child: Text(_filterSummary,
                    key: const ValueKey('photo-filter-summary'),
                    textAlign: TextAlign.center)),
          if (kDebugMode)
            Text(
                '${work.metadata?["aspectRatio"] ?? "旧照片"} ${((work.metadata?["captureContext"] as Map?)?["orientation"]) ?? "方向未知"}',
                style: const TextStyle(fontSize: 10)),
          Expanded(
              child: Center(
                  child: InteractiveViewer(
                      child: Image.file(
            File(!_original && _rendered != null ? _rendered! : work.path),
            errorBuilder: (_, __, ___) => const Text('原图无法打开'),
          )))),
        ]),
      );
}
