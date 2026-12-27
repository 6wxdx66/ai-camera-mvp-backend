import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'vision_calibration.dart';
import 'vision_calibration_annotation.dart';
import 'vision_calibration_canvas.dart';
import 'vision_event.dart';

Future<void> copyVisionCalibration(
    BuildContext context, Map<String, Map<String, Object?>> records,
    {String? group, required VisionCalibrationStore store}) async {
  try {
    final history = await store.loadHistory();
    await Clipboard.setData(ClipboardData(
        text: const JsonEncoder.withIndent('  ').convert(
            calibrationReport(records, group: group, history: history))));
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
      required this.store,
      required this.group,
      required this.canCapture,
      required this.details});

  final Map<String, Map<String, Object?>> records;
  final VisionCalibrationStore store;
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
                          : () => copyVisionCalibration(context, records,
                              store: store),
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
  final _analysis = <String, CalibrationMark>{};
  final _reference = <String, CalibrationMark>{};
  final _undo = <({bool analysis, String letter, CalibrationMark? previous})>[];
  final _transform = TransformationController();
  final _canvasKey = GlobalKey();
  bool _isAnalysis = true;
  bool _editingPoint = false;
  bool _stationary = false;
  bool _saving = false;
  bool _fullScreen = false;
  bool _rotatedSinceCapture = false;
  String _letter = 'A';
  int _attempt = 0;
  String _attemptKind = 'initial';
  String? _error;
  Map<String, Object?>? _saved;
  late final _analysisImage = MemoryImage(widget.pair.analysisImage);
  late final _previewImage = MemoryImage(widget.pair.previewImage);
  late final _analysisSize = Size(
      widget.pair.inputSize[0].toDouble(), widget.pair.inputSize[1].toDouble());
  late final _previewSize = Size(
      widget.pair.geometry.previewSizePx.width.toDouble(),
      widget.pair.geometry.previewSizePx.height.toDouble());

  Map<String, CalibrationMark> get _marks =>
      _isAnalysis ? _analysis : _reference;
  Size get _size => _isAnalysis ? _analysisSize : _previewSize;
  bool get _complete =>
      _analysis.length == calibrationMarkers.length &&
      _reference.length == calibrationMarkers.length;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if ((MediaQuery.orientationOf(context) == Orientation.landscape) !=
        widget.landscape) {
      _rotatedSinceCapture = true;
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    _analysisImage.evict();
    _previewImage.evict();
    super.dispose();
  }

  void _selectFrame(bool analysis, {String? point}) {
    if (_isAnalysis != analysis) _transform.value = Matrix4.identity();
    _isAnalysis = analysis;
    _letter = point ??
        calibrationMarkers.firstWhere((name) => !_marks.containsKey(name),
            orElse: () => 'A');
    _editingPoint = point != null;
  }

  void _setMark(CalibrationMark mark) {
    _undo.add(
        (analysis: _isAnalysis, letter: _letter, previous: _marks[_letter]));
    _marks[_letter] = mark;
  }

  void _mark(CalibrationMark mark) => setState(() {
        _setMark(mark);
        if (_editingPoint) return;
        for (final next in calibrationMarkers) {
          if (!_marks.containsKey(next)) {
            _letter = next;
            return;
          }
        }
        if (_isAnalysis && _reference.length < calibrationMarkers.length) {
          _selectFrame(false);
        }
      });

  void _undoMark() => setState(() {
        final entry = _undo.removeLast();
        _selectFrame(entry.analysis, point: entry.letter);
        final previous = entry.previous;
        if (previous == null) {
          _marks.remove(entry.letter);
          _editingPoint = false;
        } else {
          _marks[entry.letter] = previous;
        }
      });

  void _zoom() {
    final viewport = _canvasKey.currentContext?.size;
    if (viewport == null || viewport.isEmpty) return;
    final center = viewport.center(Offset.zero);
    final anchor = _transform.toScene(center);
    final scale = (_transform.value.getMaxScaleOnAxis() * 3).clamp(1.0, 8.0);
    _transform.value = Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(2, 2, scale)
      ..setEntry(
          0,
          3,
          (center.dx - anchor.dx * scale)
              .clamp(viewport.width * (1 - scale), 0.0))
      ..setEntry(
          1,
          3,
          (center.dy - anchor.dy * scale)
              .clamp(viewport.height * (1 - scale), 0.0));
  }

  void _blindRepeat() => setState(() {
        _analysis.clear();
        _reference.clear();
        _undo.clear();
        _saved = null;
        _stationary = false;
        _attemptKind = 'blind_repeat';
        _selectFrame(true);
        _transform.value = Matrix4.identity();
      });

  Future<void> _save() async {
    if (_saving || !_complete) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final valid = await widget.validate();
      if (!mounted) return;
      final pair = widget.pair;
      final attempt = _attempt + 1;
      final result = {
        ...evaluateVisionCalibration(
          pair: pair,
          current:
              valid && !_rotatedSinceCapture ? widget.currentGeometry() : null,
          logicalSize: widget.logicalSize,
          dpr: widget.dpr,
          landscape: widget.landscape,
          analysis: _analysis.map(
              (name, mark) => MapEntry(name, mark.normalized(_analysisSize))),
          preview: _reference.map(
              (name, mark) => MapEntry(name, mark.normalized(_previewSize))),
          stationary: _stationary,
        ),
        'id': '${pair.id}-r1-$attempt',
        'captureId': pair.id,
        'annotationAttempt': attempt,
        'attemptKind': _attemptKind,
        'toolVersion': 2,
        'annotationMethod': 'manual_zoom_and_pixel_nudge',
        'assistedCenter': false,
        'analysisImageSizePx': [_analysisSize.width, _analysisSize.height],
        'previewImageSizePx': [_previewSize.width, _previewSize.height],
        'annotationRectSpace': 'annotation_viewport_logical_px_before_clipping',
        'captureReadGapMs': pair.previewReadAt - pair.receivedAt,
        'annotations': {
          'analysis':
              _analysis.map((name, mark) => MapEntry(name, mark.toJson())),
          'preview':
              _reference.map((name, mark) => MapEntry(name, mark.toJson())),
        },
      };
      await widget.store.save(result);
      if (mounted)
        setState(() {
          _attempt = attempt;
          _saved = result;
          _fullScreen = false;
        });
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请重试。');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final geo = widget.pair.geometry;
    final group = calibrationGroup(geo.lens, geo.aspectRatio, widget.landscape);
    final saved = _saved;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        body: SafeArea(
          child: saved != null
              ? _results(group, saved)
              : LayoutBuilder(builder: (_, box) {
                  final canvas = VisionCalibrationCanvas(
                    key: _canvasKey,
                    image: _isAnalysis ? _analysisImage : _previewImage,
                    imageSize: _size,
                    transform: _transform,
                    marks: _marks,
                    selected: _letter,
                    onMark: _saving ? null : _mark,
                  );
                  if (_fullScreen) {
                    return Stack(fit: StackFit.expand, children: [
                      canvas,
                      Positioned(
                          top: 4,
                          right: 4,
                          child: FilledButton.tonal(
                            onPressed: () => setState(() {
                              _fullScreen = false;
                              _transform.value = Matrix4.identity();
                            }),
                            child: Text(
                                '${_isAnalysis ? '1/2' : '2/2'} $_letter · 退出全屏'),
                          )),
                    ]);
                  }
                  final wide =
                      box.maxWidth > box.maxHeight && box.maxWidth >= 500;
                  final controls = SingleChildScrollView(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: _controls(group),
                  );
                  return wide
                      ? Row(children: [
                          Expanded(child: canvas),
                          SizedBox(width: 184, child: controls),
                        ])
                      : Column(children: [
                          Expanded(child: canvas),
                          ConstrainedBox(
                            constraints:
                                BoxConstraints(maxHeight: box.maxHeight * .42),
                            child: controls,
                          ),
                        ]);
                }),
        ),
      ),
    );
  }

  Widget _controls(String group) {
    final point = _marks[_letter];
    Widget nudge(String label, IconData icon, Offset offset) => IconButton(
          tooltip: label,
          onPressed: point == null || _saving
              ? null
              : () => setState(() {
                    _editingPoint = true;
                    _setMark(point.nudge(offset, _size));
                  }),
          icon: Icon(icon),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          spacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('$group · ${_isAnalysis ? '分析帧 1/2' : '实际预览 2/2'} · $_letter'),
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context, false),
              child: const Text('返回取景'),
            ),
          ]),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        TextButton(
          onPressed: _saving ? null : () => setState(() => _selectFrame(true)),
          child: Text('分析 ${_analysis.length}/5'),
        ),
        TextButton(
          onPressed: _saving ? null : () => setState(() => _selectFrame(false)),
          child: Text('预览 ${_reference.length}/5'),
        ),
        IconButton(
          tooltip: '全屏标注',
          onPressed: _saving
              ? null
              : () => setState(() {
                    _fullScreen = true;
                    _transform.value = Matrix4.identity();
                  }),
          icon: const Icon(Icons.fullscreen),
        ),
      ]),
      Wrap(children: [
        for (final name in calibrationMarkers)
          IconButton(
            tooltip: '${_marks.containsKey(name) ? '修改' : '标注'} $name',
            isSelected: name == _letter,
            style: IconButton.styleFrom(
                minimumSize: const Size(34, 44),
                padding: const EdgeInsets.symmetric(horizontal: 6)),
            onPressed: _saving
                ? null
                : () => setState(() {
                      _letter = name;
                      _editingPoint = _marks.containsKey(name);
                    }),
            icon: Text(_marks.containsKey(name) ? '$name✓' : name,
                style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: name == _letter
                        ? Theme.of(context).colorScheme.primary
                        : null)),
          ),
      ]),
      Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
        IconButton(
            tooltip: '放大（最高 8 倍）',
            onPressed: _saving ? null : _zoom,
            icon: const Icon(Icons.zoom_in)),
        IconButton(
            tooltip: '还原缩放',
            onPressed:
                _saving ? null : () => _transform.value = Matrix4.identity(),
            icon: const Icon(Icons.fit_screen)),
        IconButton(
            tooltip: '撤销上一点',
            onPressed: _undo.isEmpty || _saving ? null : _undoMark,
            icon: const Icon(Icons.undo)),
        IconButton(
            tooltip: '清除本帧标记',
            onPressed: _marks.isEmpty || _saving
                ? null
                : () => setState(() {
                      _marks.clear();
                      _undo.removeWhere(
                          (action) => action.analysis == _isAnalysis);
                      _selectFrame(_isAnalysis);
                    }),
            icon: const Icon(Icons.clear_all)),
        nudge('左移 1 原图像素', Icons.arrow_left, const Offset(-1, 0)),
        nudge('右移 1 原图像素', Icons.arrow_right, const Offset(1, 0)),
        nudge('上移 1 原图像素', Icons.arrow_drop_up, const Offset(0, -1)),
        nudge('下移 1 原图像素', Icons.arrow_drop_down, const Offset(0, 1)),
      ]),
      if (_rotatedSinceCapture) const Text('屏幕已旋转，请返回取景重新冻结。'),
      if (_complete) ...[
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          Checkbox(
            value: _stationary,
            onChanged: _saving
                ? null
                : (value) => setState(() => _stationary = value ?? false),
          ),
          const Text('标记清晰且无移动'),
        ]),
        FilledButton(
          onPressed: _saving ? null : _save,
          child:
              Text(_stationary && !_rotatedSinceCapture ? '计算并保存' : '保存为待重测'),
        ),
      ],
      if (_error != null) Text(_error!),
    ]);
  }

  Widget _results(String group, Map<String, Object?> result) {
    final maximum = result['maxError'] as double?;
    final rows = (result['points'] as List<Map<String, Object?>>?) ?? const [];
    String percent(double value) => '${(value * 100).toStringAsFixed(2)}%';
    return ListView(padding: const EdgeInsets.all(12), children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('$group · 测量 $_attempt'),
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('返回取景')),
      ]),
      if (maximum == null)
        Text('本组待重测 · ${_resultReason(result['reason'])}')
      else ...[
        Text(result['status'] == 'within_threshold' ? '本组测量达标' : '本组需复核'),
        Text(
            '平均 ${percent(result['meanError'] as double)} · 最大 ${percent(maximum)}'
            '（${result['worstMarker']}）'),
        if (result['suspectedMirror'] == true ||
            result['suspectedRotation'] == true)
          Text(_resultReason(result['reason'])),
      ],
      for (final row in rows)
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text('${row['marker']}　${percent(row['normalizedError'] as double)}'
              '${(row['normalizedError'] as double) > .03 + 1e-12 ? ' · 超过 3%' : ''}'),
          for (final entry in [(true, '分析'), (false, '预览')])
            TextButton(
              onPressed: () => setState(() {
                _saved = null;
                _attemptKind = 'correction';
                _selectFrame(entry.$1, point: row['marker'] as String);
              }),
              child: Text('改${entry.$2} ${row['marker']}'),
            ),
        ]),
      Wrap(spacing: 6, children: [
        if (rows.isEmpty)
          TextButton(
              onPressed: () => setState(() {
                    _saved = null;
                    _attemptKind = 'correction';
                  }),
              child: const Text('修改标注')),
        TextButton(onPressed: _blindRepeat, child: const Text('同双帧盲测')),
        TextButton(
          onPressed: () => copyVisionCalibration(
              context, {...widget.records, group: result},
              group: group, store: widget.store),
          child: const Text('复制当前组'),
        ),
        TextButton(
          onPressed: () => copyVisionCalibration(
              context, {...widget.records, group: result},
              store: widget.store),
          child: const Text('复制坐标校准报告'),
        ),
        TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('重新采集')),
      ]),
    ]);
  }

  String _resultReason(Object? reason) => switch (reason) {
        'session_or_geometry_changed' ||
        'layout_orientation_mismatch' =>
          '预览会话或方向已变化，请重新冻结。',
        'uncertain_motion_or_marker_quality' => '请确认标尺清晰，且拍摄条件未变化。',
        'duplicate_marker_position' ||
        'missing_or_outside_reference' ||
        'degenerate_reference' =>
          '请复核 A–E 是否独立落在各自的标尺中心。',
        'suspected_mirror' => '两帧标记方向疑似镜像差异。',
        'suspected_rotation' => '两帧标记方向疑似旋转差异。',
        _ => '请检查预览范围后重新冻结。',
      };
}
