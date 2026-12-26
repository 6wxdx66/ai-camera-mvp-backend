import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'vision_event.dart';
import 'vision_pose_overlay.dart';
import 'vision_session_controller.dart';

class VisionDiagnosticsPanel extends StatefulWidget {
  const VisionDiagnosticsPanel(
      {super.key,
      required this.controller,
      required this.overlayOptions,
      required this.overlayDiagnostics,
      required this.onClose,
      required this.lens,
      required this.aspectRatio});

  final VisionSessionController controller;
  final ValueNotifier<VisionOverlayOptions> overlayOptions;
  final Map<String, Object?> Function() overlayDiagnostics;
  final VoidCallback onClose;
  final String lens, aspectRatio;

  @override
  State<VisionDiagnosticsPanel> createState() => _VisionDiagnosticsPanelState();
}

class _VisionDiagnosticsPanelState extends State<VisionDiagnosticsPanel> {
  late final Timer _refresh;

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

  Future<void> _copy() async {
    final data = widget.controller.diagnostics();
    data['camera'] = {'lens': widget.lens, 'aspectRatio': widget.aspectRatio};
    data['overlay'] = widget.overlayDiagnostics();
    final clipboard =
        ClipboardData(text: const JsonEncoder.withIndent('  ').convert(data));
    var message = '视觉诊断已复制';
    try {
      await Clipboard.setData(clipboard);
    } catch (_) {
      message = '无法复制视觉诊断，请重试';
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
                IconButton(
                    onPressed: _copy,
                    tooltip: '复制视觉诊断',
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 40, height: 44),
                    icon: const Icon(Icons.content_copy, color: Colors.white)),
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
                            onPressed: () => set(const VisionOverlayOptions(
                                boxes: true,
                                points: true,
                                skeleton: true,
                                names: true)),
                            child: const Text('全开')),
                        TextButton(
                            onPressed: () => set(const VisionOverlayOptions()),
                            child: const Text('全关')),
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
                        final values = [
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
                ],
              )),
            ],
          ),
        ),
      );
}

String _metric(double? value, String unit) =>
    value == null ? '—' : '${value.toStringAsFixed(1)}$unit';
