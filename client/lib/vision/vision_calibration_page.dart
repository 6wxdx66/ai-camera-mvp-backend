import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'vision_calibration.dart';
import 'vision_event.dart';

Future<void> copyVisionCalibration(
    BuildContext context, Map<String, Map<String, Object?>> records,
    {String? group}) async {
  try {
    await Clipboard.setData(ClipboardData(
        text: const JsonEncoder.withIndent('  ')
            .convert(calibrationReport(records, group: group))));
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('已复制坐标校准报告')));
    }
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('复制失败，请重试')));
    }
  }
}

class VisionCalibrationStart extends StatelessWidget {
  const VisionCalibrationStart(
      {super.key,
      required this.records,
      required this.group,
      required this.canCapture,
      required this.details});

  final Map<String, Map<String, Object?>> records;
  final String? group;
  final bool canCapture;
  final String details;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('坐标校准 · ${group ?? '等待几何'}',
                    style: Theme.of(context).textTheme.titleLarge),
                Text(details),
                const Text('让屏幕上 A–E 五个标记同时入镜。固定手机和标尺，清晰后再采集。'),
                if (!canCapture) const Text('等待预览就绪，并将变焦设为 1.0×。'),
                const SizedBox(height: 8),
                Text('已有记录 ${records.length}/12'),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final id in calibrationGroupIds)
                    Text(
                        '$id ${records[id]?['status'] == 'within_threshold' ? '≤3%' : records.containsKey(id) ? '复核' : '待采'}'),
                ]),
                Wrap(spacing: 8, children: [
                  FilledButton(
                      onPressed: canCapture
                          ? () => Navigator.pop(context, true)
                          : null,
                      child:
                          Text(records.containsKey(group) ? '重新采集此组' : '冻结双帧')),
                  TextButton(
                      onPressed: records.isEmpty
                          ? null
                          : () => copyVisionCalibration(context, records),
                      child: const Text('复制坐标校准报告')),
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('返回取景')),
                ]),
              ]),
        ),
      );
}

class VisionCalibrationReview extends StatefulWidget {
  const VisionCalibrationReview(
      {super.key,
      required this.pair,
      required this.logicalSize,
      required this.dpr,
      required this.landscape,
      required this.store,
      required this.records,
      required this.currentGeometry,
      required this.validate});

  final VisionCalibrationPair pair;
  final Size logicalSize;
  final double dpr;
  final bool landscape;
  final VisionCalibrationStore store;
  final Map<String, Map<String, Object?>> records;
  final VisionGeometryEvent? Function() currentGeometry;
  final Future<bool> Function() validate;

  @override
  State<VisionCalibrationReview> createState() =>
      _VisionCalibrationReviewState();
}

class _VisionCalibrationReviewState extends State<VisionCalibrationReview> {
  final _analysis = <String, Offset>{};
  final _reference = <String, Offset>{};
  bool _stationary = false;
  bool _saving = false;
  String? _error;
  Map<String, Object?>? _saved;
  late final _analysisImage = MemoryImage(widget.pair.analysisImage);
  late final _previewImage = MemoryImage(widget.pair.previewImage);

  @override
  void dispose() {
    _analysisImage.evict();
    _previewImage.evict();
    super.dispose();
  }

  bool get _isAnalysis => _analysis.length < calibrationMarkers.length;
  bool get _complete => _reference.length == calibrationMarkers.length;

  Future<void> _save() async {
    if (_saving || !_complete) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final valid = await widget.validate();
      if (!mounted) return;
      final sameOrientation =
          (MediaQuery.orientationOf(context) == Orientation.landscape) ==
              widget.landscape;
      final result = evaluateVisionCalibration(
        pair: widget.pair,
        current: valid && sameOrientation ? widget.currentGeometry() : null,
        logicalSize: widget.logicalSize,
        dpr: widget.dpr,
        landscape: widget.landscape,
        analysis: _analysis,
        preview: _reference,
        stationary: _stationary,
      );
      await widget.store.save(result);
      if (mounted) setState(() => _saved = result);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重新采集或重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pair = widget.pair;
    final geo = pair.geometry;
    final group = calibrationGroup(geo.lens, geo.aspectRatio, widget.landscape);
    final points = _isAnalysis ? _analysis : _reference;
    final width = _isAnalysis ? pair.inputSize[0] : geo.previewSizePx.width;
    final height = _isAnalysis ? pair.inputSize[1] : geo.previewSizePx.height;
    final saved = _saved;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(
            title: Text('$group · ${_isAnalysis ? '分析帧 1/2' : '实际预览 2/2'}'),
            actions: [
              TextButton(
                  onPressed:
                      _saving ? null : () => Navigator.pop(context, false),
                  child: const Text('返回取景'))
            ]),
        body: SafeArea(
          child: Column(children: [
            Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                child: Text(_complete
                    ? '五点已标记。确认两张图清晰且设备和标尺未移动。'
                    : '点按 ${calibrationMarkers[points.length]} 的中心（${points.length + 1}/5）')),
            Expanded(
                child: Center(
                    child: AspectRatio(
                        aspectRatio: width / height,
                        child: LayoutBuilder(
                            builder: (_, box) => GestureDetector(
                                  key: const ValueKey(
                                      'calibration-marker-surface'),
                                  onTapUp: _complete || _saving
                                      ? null
                                      : (details) {
                                          final p = details.localPosition;
                                          final point = Offset(
                                              p.dx / box.maxWidth,
                                              p.dy / box.maxHeight);
                                          if (point.dx < 0 ||
                                              point.dy < 0 ||
                                              point.dx >= 1 ||
                                              point.dy >= 1) return;
                                          setState(() => points[
                                              calibrationMarkers[
                                                  points.length]] = point);
                                        },
                                  child: Stack(fit: StackFit.expand, children: [
                                    Image(
                                        image: _isAnalysis
                                            ? _analysisImage
                                            : _previewImage,
                                        fit: BoxFit.fill,
                                        gaplessPlayback: false),
                                    for (final marked in points.entries)
                                      Positioned(
                                        left:
                                            marked.value.dx * box.maxWidth - 11,
                                        top: marked.value.dy * box.maxHeight -
                                            11,
                                        child: IgnorePointer(
                                            child: Container(
                                                width: 22,
                                                height: 22,
                                                alignment: Alignment.center,
                                                decoration: BoxDecoration(
                                                    color: Colors.indigo,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            11)),
                                                child: Text(marked.key,
                                                    style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 12)))),
                                      ),
                                  ]),
                                ))))),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 86),
              child: SingleChildScrollView(
                child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      if (!_saving &&
                          saved == null &&
                          (_analysis.isNotEmpty || _reference.isNotEmpty))
                        TextButton(
                            onPressed: () => setState(() {
                                  final previous = _reference.isNotEmpty
                                      ? _reference
                                      : _analysis;
                                  previous.remove(previous.keys.last);
                                }),
                            child: const Text('撤销上一点')),
                      if (_complete && saved == null) ...[
                        Row(mainAxisSize: MainAxisSize.min, children: [
                          Checkbox(
                              value: _stationary,
                              onChanged: _saving
                                  ? null
                                  : (value) => setState(
                                      () => _stationary = value ?? false)),
                          const Text('标记清晰且无移动'),
                        ]),
                        FilledButton(
                            onPressed: _saving ? null : _save,
                            child: Text(_stationary ? '计算并保存' : '保存为待重测')),
                      ],
                      if (_error != null) Text(_error!),
                      if (saved != null) ...[
                        Text(_summary(saved)),
                        TextButton(
                            onPressed: () => copyVisionCalibration(
                                context, {...widget.records, group: saved},
                                group: group),
                            child: const Text('复制当前组')),
                        TextButton(
                            onPressed: () => copyVisionCalibration(
                                context, {...widget.records, group: saved}),
                            child: const Text('复制坐标校准报告')),
                        TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('重新采集')),
                      ],
                    ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  String _summary(Map<String, Object?> result) {
    final maximum = result['maxError'];
    if (maximum is! num) return '待重测 · ${result['reason']}';
    return '${result['status'] == 'within_threshold' ? '本组测量达标' : '本组需复核'}'
        ' · 最大误差 ${(maximum * 100).toStringAsFixed(2)}%';
  }
}
