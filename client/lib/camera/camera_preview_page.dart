import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../native/camera_bridge.dart';
import 'ruler_overlay.dart';

/// Android 原生 CameraX 取景页。
///
/// 支持 4:3 / 1:1 / 16:9，预览容器与原生 ViewPort 同步调整。
/// 拍照成功后把应用私有目录里的 JPEG 路径 pop 回首页。
class CameraPreviewPage extends StatefulWidget {
  const CameraPreviewPage({super.key});

  @override
  State<CameraPreviewPage> createState() => _CameraPreviewPageState();
}

class _CameraPreviewPageState extends State<CameraPreviewPage> {
  static const _ratios = <String>['4:3', '1:1', '16:9'];

  bool _permissionGranted = false;
  bool _starting = true;
  bool _capturing = false;
  bool _started = false;
  bool _restarting = false;
  bool _showRuler = false;
  bool? _focusSuccessful;
  String _aspectRatio = '4:3';
  String? _error;
  Offset? _tapNormalized;
  Orientation? _lastOrientation;
  Map<String, dynamic> _latest = <String, dynamic>{};
  StreamSubscription<Map<String, dynamic>>? _eventSubscription;

  @override
  void initState() {
    super.initState();
    _requestPermission();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.of(context).orientation;
    if (_lastOrientation != null &&
        _lastOrientation != orientation &&
        _started) {
      _tapNormalized = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _restartCamera();
      });
    }
    _lastOrientation = orientation;
  }

  Future<void> _requestPermission() async {
    if (!Platform.isAndroid) {
      setState(() => _error = 'CameraX 取景只支持 Android。');
      return;
    }
    final status = await Permission.camera.request();
    if (!mounted) return;
    if (status.isGranted || status.isLimited) {
      setState(() => _permissionGranted = true);
    } else {
      setState(() => _error = '没有相机权限。请允许相机权限后再试。');
    }
  }

  Future<void> _startCamera() async {
    if (_started) return;
    _started = true;
    _eventSubscription?.cancel();
    try {
      final capabilities = await CameraBridge.start(
        lens: 'back',
        aspectRatio: _aspectRatio,
      );
      if (!mounted) return;
      setState(() {
        _starting = false;
        _latest = capabilities;
      });
      _eventSubscription = CameraBridge.events.listen((event) {
        if (mounted) setState(() => _latest = event);
      });
    } catch (error) {
      _started = false;
      if (!mounted) return;
      setState(() {
        _starting = false;
        _error = '相机启动失败：${error.toString()}';
      });
    }
  }

  Future<void> _restartCamera() async {
    if (_restarting) return;
    _restarting = true;
    setState(() {
      _starting = true;
      _tapNormalized = null;
      _focusSuccessful = null;
    });
    _eventSubscription?.cancel();
    _eventSubscription = null;
    try {
      if (_started) {
        await CameraBridge.stop();
      }
      _started = false;
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _startCamera();
    } catch (error) {
      _started = false;
      if (mounted) {
        setState(() {
          _starting = false;
          _error = '切换画幅失败：${error.toString()}';
        });
      }
    } finally {
      _restarting = false;
    }
  }

  Future<void> _selectAspect(String ratio) async {
    if (ratio == _aspectRatio) return;
    setState(() {
      _aspectRatio = ratio;
      _tapNormalized = null;
      _focusSuccessful = null;
    });
    if (_started) {
      await _restartCamera();
    }
  }

  Future<void> _capture() async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final requestId = 'req_${DateTime.now().millisecondsSinceEpoch}';
      final result = await CameraBridge.capture(requestId);
      debugPrint('CameraX capture metadata: $result');
      final path = result['path'] as String?;
      if (!mounted) return;
      if (path == null || path.isEmpty) {
        throw StateError('没有拿到照片路径');
      }
      Navigator.of(context).pop(path);
    } catch (error) {
      if (!mounted) return;
      setState(() => _capturing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('拍照失败：${error.toString()}')),
      );
    }
  }

  @override
  void dispose() {
    _eventSubscription?.cancel();
    if (_started) {
      CameraBridge.stop();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('CameraX 实拍'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: _showRuler ? '关闭标尺' : '打开标尺',
            icon: Icon(_showRuler ? Icons.grid_on : Icons.grid_off),
            onPressed: () => setState(() => _showRuler = !_showRuler),
          ),
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.no_photography_outlined,
                color: Colors.white54,
                size: 42,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, height: 1.5),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: openAppSettings,
                child: const Text('打开应用设置'),
              ),
            ],
          ),
        ),
      );
    }
    if (!_permissionGranted) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return Column(
      children: [
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: _displayRatio(),
              child: _previewStack(),
            ),
          ),
        ),
        _aspectSelector(),
      ],
    );
  }

  Widget _previewStack() {
    return Stack(
      fit: StackFit.expand,
      children: [
        AndroidView(
          viewType: 'guangji/camera_preview',
          onPlatformViewCreated: (_) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _startCamera();
            });
          },
        ),
        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTapDown: (details) async {
                  final x = (details.localPosition.dx / constraints.maxWidth)
                      .clamp(0.0, 1.0);
                  final y = (details.localPosition.dy / constraints.maxHeight)
                      .clamp(0.0, 1.0);
                  setState(() {
                    _tapNormalized = Offset(x, y);
                    _focusSuccessful = null;
                  });
                  try {
                    final focus = await CameraBridge.setControls(
                      focusX: x,
                      focusY: y,
                    );
                    if (mounted) {
                      setState(() {
                        _focusSuccessful =
                            focus['isFocusSuccessful'] as bool?;
                      });
                    }
                  } catch (_) {
                    // 对焦失败不阻断取景，保留选点框即可。
                  }
                },
                child: CustomPaint(
                  painter: RulerPainter(
                    visible: _showRuler,
                    tapNormalized: _tapNormalized,
                  ),
                  child: const SizedBox.expand(),
                ),
              );
            },
          ),
        ),
        Positioned(
          top: 12,
          left: 12,
          right: 12,
          child: _statusBar(),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 24,
          child: Center(
            child: FloatingActionButton(
              onPressed: _starting || _capturing ? null : _capture,
              backgroundColor: Colors.white,
              foregroundColor: Colors.black,
              child: _capturing
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.camera_alt),
            ),
          ),
        ),
      ],
    );
  }

  Widget _aspectSelector() {
    return SafeArea(
      top: false,
      child: Container(
        color: Colors.black,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: _ratios.map((ratio) {
            final selected = ratio == _aspectRatio;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                label: Text(ratio),
                selected: selected,
                onSelected: (_) => _selectAspect(ratio),
                backgroundColor: Colors.white10,
                selectedColor: Colors.white24,
                labelStyle: TextStyle(
                  color: selected ? Colors.white : Colors.white70,
                  fontSize: 12,
                ),
                side: const BorderSide(color: Colors.white24),
                visualDensity: VisualDensity.compact,
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  double _displayRatio() {
    final base = switch (_aspectRatio) {
      '1:1' => 1.0,
      '16:9' => 16 / 9,
      _ => 4 / 3,
    };
    final portrait = MediaQuery.of(context).orientation == Orientation.portrait;
    return portrait ? 1 / base : base;
  }

  Widget _statusBar() {
    final brightness = _latest['brightness'];
    final scene = _latest['scene'];
    final tap = _tapNormalized;
    final tapText = tap == null
        ? ''
        : ' · 点 (${tap.dx.toStringAsFixed(2)}, ${tap.dy.toStringAsFixed(2)})';
    final focusText = _focusSuccessful == null
        ? ''
        : ' · AF ${_focusSuccessful! ? '✓' : '×'}';
    final text = _starting
        ? '正在启动相机…'
        : '亮度 ${brightness ?? '--'} · 场景 ${scene ?? 'unknown'}'
            ' · $_aspectRatio$focusText$tapText';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}
