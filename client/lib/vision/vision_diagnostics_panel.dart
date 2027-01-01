import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'guidance_eligibility.dart';
import 'pose_validity.dart';
import 'vision_diagnostic_export.dart';
import 'vision_event.dart';
import 'vision_pose_overlay.dart';
import 'vision_session_controller.dart';

class VisionDiagnosticsPanel extends StatefulWidget {
  const VisionDiagnosticsPanel(
      {super.key,
      required this.controller,
      required this.overlayOptions,
      required this.overlayDiagnostics,
      required this.onCalibration,
      required this.onClose,
      required this.lens,
      required this.aspectRatio});

  final VisionSessionController controller;
  final ValueNotifier<VisionOverlayOptions> overlayOptions;
  final Map<String, Object?> Function() overlayDiagnostics;
  final VoidCallback onCalibration;
  final VoidCallback onClose;
  final String lens, aspectRatio;

  @override
  State<VisionDiagnosticsPanel> createState() => _VisionDiagnosticsPanelState();
}

class _VisionDiagnosticsPanelState extends State<VisionDiagnosticsPanel> {
  late final Timer _refresh;
  final _documents = VisionDiagnosticExporter();

  @override
  void initState() {
    super.initState();
    // Refresh the rolling rate after silence, only while the panel is visible.
    _refresh =
        Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  Map<String, Object?> _snapshot({bool completeFile = false}) =>
      widget.controller.diagnostics(
          includeGuidanceEvidence: completeFile,
          includeDistanceHistory: completeFile)
        ..['camera'] = {'lens': widget.lens, 'aspectRatio': widget.aspectRatio}
        ..['overlay'] = widget.overlayDiagnostics();

  Future<void> _saveDocument() async {
    if (_documents.saving) return;
    final pending = _documents.save(_snapshot(completeFile: true));
    setState(() {});
    final outcome = await pending;
    if (!mounted) return;
    setState(() {});
    final message = switch (outcome) {
      VisionDocumentOutcome.saved => '完整AI诊断文件已保存',
      VisionDocumentOutcome.cancelled => '已取消导出，未写入文件',
      VisionDocumentOutcome.busy => '已有导出正在进行',
      VisionDocumentOutcome.failed => 'AI诊断文件导出失败，可重试',
    };
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy({bool summary = false}) async {
    final data = _snapshot();
    final timeline = data['timeline'];
    if (summary && timeline is Map<String, Object?>) {
      timeline.remove('events');
      final critical = timeline['critical'];
      if (critical is Map<String, Object?>) critical.remove('events');
      timeline['summaryOnly'] = true;
    }
    final text = jsonEncode(data);
    var message = summary ? '已复制AI诊断摘要（不含事件明细）' : '已复制完整AI诊断';
    if (!summary && utf8.encode(text).length > 256 * 1024) {
      message = '完整AI诊断过大，未复制。可单独复制摘要（不含事件明细）。';
    } else {
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } catch (_) {
        message = summary ? '摘要复制失败，请重试' : '完整AI诊断复制失败，可重试或单独复制摘要';
      }
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => Material(
        color: const Color(0xF2222222),
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                const Expanded(
                    child: Text('AI视觉诊断',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold))),
                Expanded(
                    flex: 3,
                    child: Tooltip(
                        message: '复制AI视觉诊断',
                        child: TextButton(
                            onPressed: _copy,
                            style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFF51EDC1),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 2)),
                            child: const Text('复制完整AI诊断',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12))))),
                IconButton(
                    onPressed: widget.onClose,
                    tooltip: '关闭视觉诊断',
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 40, height: 44),
                    icon: const Icon(Icons.close, color: Colors.white)),
              ]),
              Flexible(
                  child: ListView(
                shrinkWrap: true,
                primary: false,
                children: [
                  ValueListenableBuilder(
                    valueListenable: widget.overlayOptions,
                    builder: (_, options, __) {
                      void set(VisionOverlayOptions value) =>
                          widget.overlayOptions.value = value;
                      return Wrap(spacing: 4, children: [
                        FilterChip(
                            label: const Text('人体框'),
                            showCheckmark: false,
                            selected: options.boxes,
                            onSelected: (value) =>
                                set(options.copyWith(boxes: value))),
                        FilterChip(
                            label: const Text('关键点'),
                            showCheckmark: false,
                            selected: options.points,
                            onSelected: (value) =>
                                set(options.copyWith(points: value))),
                        FilterChip(
                            label: const Text('骨骼'),
                            showCheckmark: false,
                            selected: options.skeleton,
                            onSelected: (value) =>
                                set(options.copyWith(skeleton: value))),
                        FilterChip(
                            label: const Text('点名称'),
                            showCheckmark: false,
                            selected: options.names,
                            onSelected: (value) =>
                                set(options.copyWith(names: value))),
                        TextButton(
                            onPressed: () => set(options.copyWith(
                                boxes: true, points: true, skeleton: true)),
                            child: const Text('开启框点骨骼')),
                        TextButton(
                            onPressed: () => set(const VisionOverlayOptions()),
                            child: const Text('全关')),
                        ChoiceChip(
                            label: const Text('原始识别'),
                            selected: !options.stable,
                            showCheckmark: false,
                            onSelected: (_) =>
                                set(options.copyWith(stable: false))),
                        ChoiceChip(
                            label: const Text('稳定显示'),
                            selected: options.stable,
                            showCheckmark: false,
                            onSelected: (_) =>
                                set(options.copyWith(stable: true))),
                        FilterChip(
                            label: const Text('紧凑诊断'),
                            selected: options.compact,
                            showCheckmark: false,
                            onSelected: (value) =>
                                set(options.copyWith(compact: value))),
                      ]);
                    },
                  ),
                  ListenableBuilder(
                      listenable: widget.controller,
                      builder: (_, __) {
                        final v = widget.controller;
                        final geometry = v.geometry;
                        final status = switch (v.phase) {
                          VisionResultPhase.waiting => v.lastStatus ==
                                  VisionResultStatus.skipped
                              ? '已跳过一帧，等待结果'
                              : v.model == VisionState.ready && geometry == null
                                  ? '等待有效几何'
                                  : '等待有效结果',
                          VisionResultPhase.noPerson => '分析成功，无人',
                          VisionResultPhase.person => '检测到人物',
                          VisionResultPhase.partial => '部分识别',
                          VisionResultPhase.failed => '推理失败',
                          VisionResultPhase.expired => '结果已过期',
                        };
                        final model = switch (v.model) {
                          VisionState.uninitialized => '尚未初始化',
                          VisionState.loading => '加载中',
                          VisionState.ready => '已就绪',
                          VisionState.unsupported => '设备或能力不支持',
                          VisionState.initFailed => '初始化失败',
                          VisionState.stopped => '会话已停止',
                        };
                        final verdict = v.poseValidity;
                        final quality = switch (verdict.state) {
                          PoseValidityState.noSubject => '无人',
                          PoseValidityState.insufficientEvidence => '证据不足',
                          PoseValidityState.possibleInvalidPose => '疑似异常',
                          PoseValidityState.partialBody => '局部身体',
                          PoseValidityState.upperBodyUsable => '上半身可用',
                          PoseValidityState.fullBodyCandidate => '全身候选',
                        };
                        final trace = v.timeline;
                        final evidence = trace?.guidanceEvidence.export();
                        final debug = v.result?.debugPoints;
                        final nativePoints = debug == null
                            ? '未收到'
                            : '${debug.points.length}/${VisionDebugPoints.names.length}'
                                '${debug.issues.isEmpty ? '' : ' 异常'}';
                        final eligibility = v.guidanceEligibility;
                        final admission = v.guidanceAdmission;
                        final distance = v.currentDistanceMeasurement;
                        final measurement = distance?.measurement;
                        String percent(double? ratio) => ratio == null
                            ? '—'
                            : '${(ratio * 100).toStringAsFixed(1)}%';
                        String proxy(double? ratio, String? reason) =>
                            '${percent(ratio)}${reason == null ? '' : ' ($reason)'}';
                        final values = [
                          if (trace != null)
                            '第${trace.round}轮 · ${trace.mode.toUpperCase()} · T+${(trace.nowMs / 1000).toStringAsFixed(1)}s',
                          '姿态条件 $quality${verdict.reasons.isEmpty ? '' : ' · ${verdict.reasons.map((r) => r.name).join(', ')}'}',
                          if (eligibility != null) ...[
                            '位置 ${_eligibilityText(eligibility.position)}',
                            '全身 ${_eligibilityText(eligibility.fullBody)}',
                            '资格重置 ${eligibility.lastReset.name}',
                            '假设准入 · 位置 ${admission.position.reason.name} · 全身 ${admission.fullBody.reason.name} · 正式关闭',
                            if (evidence != null)
                              '证据 ${evidence['retained']} · 覆盖 ${evidence['overwritten']} · 原生点 $nativePoints',
                          ],
                          if (trace != null) ...[
                            '距离测量（仅诊断）',
                            'A 全点跨度 ${proxy(measurement?.a.ratio, measurement?.a.reason)}',
                            'B 脸踝极值 ${proxy(measurement?.b.ratio, measurement?.b.reason)}',
                            'C 脸踝稳健值 ${proxy(measurement?.c.ratio, measurement?.c.reason)}',
                            if (measurement != null)
                              '面部 ${measurement.faceCount}/5 · 踝 左${measurement.leftAnkleY == null ? '缺失' : '有效'}'
                                  ' / 右${measurement.rightAnkleY == null ? '缺失' : '有效'}',
                            '全身假设准入 ${admission.wouldAdmitFullBody ? '允许' : '拒绝'}'
                                ' · ${admission.fullBody.reason.name} · 正式引导关闭',
                          ],
                          '模型 $model · 首次推理 ${v.firstInferenceSucceeded ? '成功' : '等待'}',
                          '$status${v.lastStatus == VisionResultStatus.skipped && v.result != null ? ' · 最新帧跳过' : ''}',
                          '人数 ${v.personCount ?? '—'} · 有效点 ${v.validPointCount ?? '—'}',
                          '最近 ${_metric(v.lastInferenceMs, ' ms')} · 均值 ${_metric(v.averageInferenceMs, ' ms')}',
                          '成功结果接收 ${_metric(v.receivedHz, ' Hz')}',
                          '${widget.lens == 'front' ? '前摄' : '后摄'} · ${widget.aspectRatio} · 镜像 ${geometry == null ? '待确认' : geometry.previewMirrored ? '是' : '否'}',
                          '最近错误 ${v.errorCode ?? '—'}',
                        ];
                        return Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Text(values.join('\n'),
                                style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    height: 1.4)));
                      }),
                  if (widget.controller.timeline != null)
                    Wrap(children: [
                      TextButton(
                          onPressed: _documents.saving ? null : _saveDocument,
                          child: const Text('导出AI诊断文件')),
                      TextButton(
                          onPressed: () {
                            widget.controller.timeline!.reset();
                            widget.overlayOptions.value = widget
                                .overlayOptions.value
                                .copyWith(compact: true);
                            setState(() {});
                          },
                          child: const Text('开始本轮诊断')),
                      TextButton(
                          onPressed: () => _copy(summary: true),
                          child: const Text('复制摘要（不含事件明细）')),
                    ]),
                  TextButton(
                      onPressed: widget.onCalibration,
                      child: const Text('坐标校准')),
                ],
              )),
            ],
          ),
        ),
      );
}

class VisionCompactDiagnostics extends StatefulWidget {
  const VisionCompactDiagnostics({super.key, required this.controller});

  final VisionSessionController controller;

  @override
  State<VisionCompactDiagnostics> createState() =>
      _VisionCompactDiagnosticsState();
}

class _VisionCompactDiagnosticsState extends State<VisionCompactDiagnostics> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(
        const Duration(milliseconds: 250), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return IgnorePointer(
      child: Align(
          alignment: Alignment.centerLeft,
          child: ListenableBuilder(
            listenable: controller,
            builder: (_, __) {
              final hz = controller.receivedHz;
              final personCount = controller.personCount;
              final message = switch (controller.model) {
                VisionState.uninitialized => '等待模型',
                VisionState.loading => '模型加载中',
                VisionState.unsupported => '设备不支持',
                VisionState.initFailed => '模型初始化失败',
                VisionState.stopped => '视觉已停止',
                VisionState.ready => switch (controller.phase) {
                    VisionResultPhase.waiting => '等待结果',
                    VisionResultPhase.expired => '结果已过期',
                    VisionResultPhase.failed => '推理失败',
                    VisionResultPhase.noPerson => '未检测到人物',
                    VisionResultPhase.person ||
                    VisionResultPhase.partial =>
                      '${controller.phase == VisionResultPhase.partial ? '部分识别' : '$personCount人'}'
                          ' · ${controller.validPointCount}点'
                          '${hz == null ? '' : ' · ${hz.toStringAsFixed(1)}Hz'}',
                  },
              };
              return DecoratedBox(
                  decoration: BoxDecoration(
                      color: const Color(0xB0202020),
                      borderRadius: BorderRadius.circular(12)),
                  child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 4),
                      child: DefaultTextStyle(
                          style: const TextStyle(
                              fontSize: 11, color: Colors.white),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (controller.timeline case final trace?)
                                  Text(
                                      '${trace.round} · T+${(trace.nowMs / 1000).toStringAsFixed(1)}s '
                                      '${trace.mode.toUpperCase()} · #${trace.lastClear == 0 ? '—' : trace.lastClear}'),
                                Text(message),
                              ]))));
            },
          )),
    );
  }
}

String _eligibilityText(GuidanceCapability gate) {
  final label = switch (gate.state) {
    GuidanceState.unavailable => '不可用',
    GuidanceState.pending => '等待确认',
    GuidanceState.confirmed => '可用',
  };
  return '$label · ${gate.frames}帧 · ${gate.reason.name}';
}

String _metric(double? value, String unit) =>
    value == null ? '—' : '${value.toStringAsFixed(1)}$unit';
