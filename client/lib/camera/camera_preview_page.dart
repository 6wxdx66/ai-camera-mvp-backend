import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../native/camera_bridge.dart';
import '../vision/guidance_admission.dart';
import '../vision/vision_calibration.dart';
import '../vision/vision_calibration_page.dart';
import '../vision/vision_diagnostics_panel.dart';
import '../vision/vision_event.dart';
import '../vision/vision_pose_overlay.dart';
import '../vision/vision_pose_stabilizer.dart';
import '../vision/vision_timeline.dart';
import '../vision/vision_session_controller.dart';
import '../works/work_store.dart';
import '../works/work_gallery_page.dart';
import '../works/work_thumbnail.dart';
import 'camera_controls.dart';
import 'capture_request.dart';
import 'filter_controller.dart';
import 'filter_panel.dart';
import 'shot_guidance.dart';

/// Android 原生 CameraX 取景页。
///
/// 拍照成功后把应用私有目录里的 JPEG 路径 pop 回首页，
/// 首页继续复用原来的分析/解释卡片逻辑。
class CameraPreviewPage extends StatefulWidget {
  const CameraPreviewPage(
      {super.key,
      this.returnPhoto = true,
      this.analysisBuilder,
      this.filterController,
      this.workStore,
      this.shotGuidance});
  final FilterController? filterController;
  final WorkStore? workStore;
  final bool returnPhoto;
  final WidgetBuilder? analysisBuilder;
  final ShotGuidance? shotGuidance;

  @override
  State<CameraPreviewPage> createState() => _CameraPreviewPageState();
}

class _CameraPreviewPageState extends State<CameraPreviewPage>
    with WidgetsBindingObserver {
  bool _permissionGranted = false;
  bool _starting = true;
  bool _capturing = false;
  bool _started = false;
  bool _permissionBusy = false;
  bool _inAnalysis = false;
  bool _background = false;
  Future<void> _lifecycleStop = Future<void>.value();
  Map<String, dynamic>? _savedFilter;
  bool _filterFallback = false;
  bool _previewAttached = false;
  int _viewEpoch = 0;
  int _cameraGeneration = 0;
  final _controls = CameraControls();
  final _vision =
      VisionSessionController(timeline: kDebugMode ? VisionTimeline() : null);
  final _stabilizer = VisionPoseStabilizer();
  final _visionOptions = ValueNotifier(const VisionOverlayOptions());
  final _previewLayout = GlobalKey();
  bool _visionOpen = false;
  bool _visionCalibrationOpen = false;
  bool _controlsBusy = false;
  String? _expandedControl;
  bool _filtersOpen = false;
  int _filterQuery = 0;
  late final FilterController _filters;
  void _filterChanged() {
    if (mounted) setState(() {});
  }

  Timer? _waitTimer;
  Timer? _focusTimer;
  Offset? _focusPoint;
  int _focusRequest = 0;
  final List<Map<String, dynamic>> _calibrationTaps = [];
  Orientation? _orientation;
  bool _rebinding = false;
  bool _rebindPending = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = MediaQuery.orientationOf(context);
    if (_orientation != null && _orientation != next) {
      _vision.stop(reason: 'orientationChange');
      _clearFocus();
      _calibrationTaps.clear();
      _rebindPending = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _rebind();
      });
    }
    _orientation = next;
  }

  Future<void> _rebind([String? ratio]) async {
    _filters.cancelComparison();
    if (_rebinding ||
        _controlsBusy ||
        _capturing ||
        _starting ||
        _inAnalysis ||
        !_permissionGranted) {
      _rebindPending = true;
      return;
    }
    _rebindPending = false;
    _rebinding = true;
    ++_cameraGeneration;
    _vision.stop(reason: ratio == null ? 'previewRebind' : 'aspectChange');
    await _filters.flush();
    _calibrationTaps.clear();
    setState(() {
      _clearFocus();
      _starting = true;
      _started = false;
      if (ratio != null) _controls.aspectRatio = ratio;
    });
    try {
      await CameraBridge.stop();
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) await _startCamera();
    } finally {
      _rebinding = false;
      _drainRebind();
    }
  }

  void _drainRebind() {
    if (!mounted ||
        !_rebindPending ||
        _rebinding ||
        _starting ||
        _capturing ||
        _controlsBusy ||
        _inAnalysis) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _rebind();
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  Future<void> _copyTaps() async {
    Map<String, dynamic> diagnostics;
    try {
      diagnostics = await CameraBridge.getDiagnostics();
    } catch (error) {
      diagnostics = {'diagnosticsError': error.toString()};
    }
    await Clipboard.setData(ClipboardData(
        text: const JsonEncoder.withIndent('  ').convert({
      'coordinateSpace':
          'PreviewView display coordinates; logical px and normalized; native px derived using DPR',
      'taps': _calibrationTaps,
      'cameraDiagnostics': diagnostics,
      'flutterFilter': _filters.accepted,
      'filterError': _filters.error,
      'flutterFilterEvents': _filters.diagnostics,
      'cameraError': _error,
      'appLifecycle': WidgetsBinding.instance.lifecycleState?.name,
      'background': _background,
      'generation': _cameraGeneration,
      'viewAttached': _previewAttached,
    })));
    if (mounted)
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('点按坐标已复制：按 A、B、TL、TR、BL、BR 顺序记录')));
  }

  void _clearFocus() {
    _focusRequest++;
    _focusTimer?.cancel();
    _focusPoint = null;
  }

  Future<void> _focusAt(Offset point, Size size) async {
    if (_filters.comparing) return;
    if (!_started ||
        _starting ||
        _rebindPending ||
        _rebinding ||
        _capturing ||
        _controlsBusy ||
        _inAnalysis ||
        _error != null ||
        !size.contains(point)) return;
    final request = ++_focusRequest;
    _calibrationTaps.add({
      'sequence': _calibrationTaps.length + 1,
      'lens': _controls.lens,
      'aspectRatio': _controls.aspectRatio,
      'orientation': _orientation?.name,
      'x': point.dx,
      'y': point.dy,
      'viewWidth': size.width,
      'viewHeight': size.height,
      'normalizedX': point.dx / size.width,
      'normalizedY': point.dy / size.height,
      'devicePixelRatio': MediaQuery.devicePixelRatioOf(context)
    });
    _focusTimer?.cancel();
    setState(() => _focusPoint = point);
    _focusTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted && request == _focusRequest)
        setState(() => _focusPoint = null);
    });
    try {
      // PreviewView owns crop/rotation/mirroring. Send view-relative coordinates once.
      await CameraBridge.setControls(
          focusX: point.dx / size.width, focusY: point.dy / size.height);
      // The selection box indicates the tap only; native AF result is separate.
    } catch (_) {
      if (mounted && request == _focusRequest) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('无法发起对焦，请重试')));
      }
    }
  }

  String? _waitMessage;

  void _beginWait(String message) {
    _waitTimer?.cancel();
    _waitMessage = null;
    _waitTimer = Timer(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _waitMessage = message);
    });
  }

  void _endWait() {
    _waitTimer?.cancel();
    if (mounted) setState(() => _waitMessage = null);
  }

  String? _error;
  SavedWork? _recent;
  int _recentGeneration = 0;
  WorkStore get _store => widget.workStore ?? WorkStore.instance;

  StreamSubscription<Object?>? _eventSubscription;

  Future<void> _cancelCameraEvents() async {
    final subscription = _eventSubscription;
    _eventSubscription = null;
    await subscription?.cancel();
  }

  @override
  void initState() {
    super.initState();
    if (kDebugMode) {
      _vision.addListener(_updatePoseDisplay);
      _visionOptions.addListener(_updatePoseDisplay);
    }
    _filters = widget.filterController ?? FilterController();
    _filters.addListener(_filterChanged);
    WidgetsBinding.instance.addObserver(this);
    _requestPermission();
    _restoreRecent();
    _loadFilterChoices();
  }

  int _lastEmaResetTotal = 0;
  bool? _lastOverlayEnabled;

  void _updatePoseDisplay() {
    final timeline = _vision.timeline!;
    final options = _visionOptions.value;
    final mode = options.stable ? 'stable' : 'raw';
    if (timeline.mode != mode) {
      timeline.boundary('modeChange');
      timeline.mode = mode;
      timeline.note('mode', mode);
    }
    if (_lastOverlayEnabled != options.enabled) {
      _lastOverlayEnabled = options.enabled;
      if (!options.enabled) {
        timeline.suspend('overlayDisabled');
      } else {
        timeline.note('overlayControl', 'overlayEnabled');
      }
    }
    _stabilizer.update(_vision.result,
        enabled: _visionOptions.value.stable && !_visionCalibrationOpen,
        clearReason: _vision.model == VisionState.stopped
            ? 'stopped'
            : _vision.geometry == null
                ? 'sessionOrGeometryChanged'
                : _vision.phase.name);
    _vision.recordPoseValidity();
    _vision.recordGuidanceEligibility();
    final resets = _stabilizer.resetCount;
    if (resets != _lastEmaResetTotal) {
      _lastEmaResetTotal = resets;
      timeline.note('ema', _stabilizer.resetReason ?? 'unknown',
          geometry: _vision.geometry);
    }
  }

  Future<void> _openVisionCalibration() async {
    if (!kDebugMode || !_controlsEnabled || _visionCalibrationOpen) return;
    _vision.timeline?.suspend('calibrationOpening');
    setState(() {
      _visionOpen = false;
      _visionCalibrationOpen = true;
      _controlsBusy = true;
    });
    _updatePoseDisplay();
    try {
      final store = await VisionCalibrationStore.open();
      var again = true;
      while (again && mounted && !_background) {
        final records = await store.load();
        if (!mounted || _background) return;
        final geometry = _vision.geometry;
        final landscape =
            MediaQuery.orientationOf(context) == Orientation.landscape;
        final group = geometry == null
            ? null
            : calibrationGroup(geometry.lens, geometry.aspectRatio, landscape);
        final session = geometry?.header.sessionId;
        final generation = _cameraGeneration;
        final details = geometry == null
            ? '等待有效预览。'
            : '${geometry.lens == VisionLens.back ? '后摄' : '前摄'} · ${_controls.aspectRatio} · '
                '${landscape ? '横屏' : '竖屏'} · 分析转正 ${geometry.rotationDegrees}° · ${_controls.zoom.toStringAsFixed(2)}×\n'
                '会话 $session · 几何 ${geometry.geometryId} · 有效区域 '
                '${geometry.contentRectPx.right - geometry.contentRectPx.left}×'
                '${geometry.contentRectPx.bottom - geometry.contentRectPx.top} px';
        final sample = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          builder: (_) => VisionCalibrationStart(
              records: records,
              store: store,
              group: group,
              details: details,
              canCapture: geometry != null &&
                  _started &&
                  !_starting &&
                  !_rebindPending &&
                  (_controls.zoom - 1).abs() < .001),
        );
        if (sample != true || geometry == null || !mounted || _background)
          return;
        final view = _previewLayout.currentContext?.findRenderObject();
        if (view is! RenderBox ||
            !view.hasSize ||
            generation != _cameraGeneration ||
            _rebindPending ||
            _vision.geometry?.geometryId != geometry.geometryId ||
            _vision.sessionId != session) throw StateError('预览已变化，请重采');
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final logicalSize = view.size;
        final VisionCalibrationPair pair;
        try {
          await _filters.flush();
          await _filters.beginComparison();
          final payload = await CameraBridge.captureVisionCalibration(
              session!, geometry.geometryId);
          pair = VisionCalibrationPair(payload);
        } finally {
          await _filters.endComparison();
        }
        if (!mounted || _background) return;
        if (generation != _cameraGeneration ||
            _rebindPending ||
            !pair.matches(_vision.geometry)) {
          throw StateError('预览已变化，请重采');
        }
        again = await showDialog<bool>(
                context: context,
                useSafeArea: false,
                barrierDismissible: false,
                builder: (_) => VisionCalibrationReview(
                      pair: pair,
                      logicalSize: logicalSize,
                      dpr: dpr,
                      landscape: landscape,
                      store: store,
                      records: records,
                      currentGeometry: () => _vision.geometry,
                      validate: () async {
                        if (!mounted ||
                            _background ||
                            generation != _cameraGeneration ||
                            _rebindPending ||
                            !pair.matches(_vision.geometry)) return false;
                        final valid =
                            await CameraBridge.validateVisionCalibration(
                                session,
                                geometry.geometryId,
                                pair.displayRotation);
                        return valid &&
                            mounted &&
                            generation == _cameraGeneration &&
                            !_rebindPending &&
                            pair.matches(_vision.geometry);
                      },
                    )) ??
            false;
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('未能取得同一几何的清晰双帧。请固定手机，确认预览就绪后重采。')));
    } finally {
      if (mounted) {
        setState(() {
          _visionCalibrationOpen = false;
          _controlsBusy = false;
        });
        _updatePoseDisplay();
        if (!_filters.synchronized)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('滤镜恢复未确认，请重新选择滤镜。')));
        _drainRebind();
      }
    }
  }

  Future<void> _loadFilterChoices() async {
    final query = ++_filterQuery;
    final choices = await loadNativeFilterChoices();
    if (mounted && query == _filterQuery && widget.filterController == null) {
      _filters.updateChoices(choices);
    }
  }

  Future<void> _restoreRecent() async {
    final generation = ++_recentGeneration;
    try {
      final works = await _store.load();
      if (mounted && generation == _recentGeneration)
        setState(() => _recent = works.isEmpty ? null : works.first);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('最近照片记录读取失败，仍可继续拍照')));
    }
  }

  Future<void> _openRecent() async {
    if (_capturing || _inAnalysis) return;
    if (!mounted) return;
    await _openSecondary((_) => WorkGalleryPage(store: _store));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_background || !_permissionGranted || _inAnalysis) return;
      _background = true;
      _filters.cancelComparison();
      ++_cameraGeneration;
      _vision.stop(reason: 'background');
      if (_filters.selectedId != 'original')
        _savedFilter = Map.of(_filters.accepted);
      setState(() {
        _started = false;
        _starting = true;
      });
      _lifecycleStop = _lifecycleStop.then((_) async {
        await CameraBridge.stop();
      }).catchError((Object error) {
        if (mounted) setState(() => _error = '相机暂停失败，请重试');
      });
      return;
    }
    if (state == AppLifecycleState.resumed && _background) {
      _background = false;
      _vision.timeline?.boundary('foreground');
      unawaited(_lifecycleStop.then((_) async {
        if (mounted && !_background && !_inAnalysis)
          await _requestPermission(request: false);
      }));
      return;
    }
    if (state == AppLifecycleState.resumed && !_permissionGranted) {
      _requestPermission(request: false);
    }
  }

  @override
  void didChangeMetrics() {
    unawaited(_filters.endComparison());
    // Rotation/window changes invalidate view-local points, not sensor coordinates.
    if (mounted) setState(_clearFocus);
  }

  Future<void> _requestPermission({bool request = true}) async {
    if (_permissionBusy) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      setState(() => _error = 'CameraX 取景只支持 Android。');
      return;
    }
    _permissionBusy = true;
    final status = await (() async {
      final current = await Permission.camera.status;
      return request && !current.isGranted
          ? await Permission.camera.request()
          : current;
    })()
        .whenComplete(() => _permissionBusy = false);
    if (!mounted) return;
    if (status.isGranted || status.isLimited) {
      setState(() {
        _permissionGranted = true;
        _error = null;
      });
      if (_previewAttached && !_inAnalysis) await _startCamera();
    } else {
      setState(() => _error = '没有相机权限。请允许相机权限后再试。');
    }
  }

  Future<void> _startCamera() async {
    if (_background ||
        _started ||
        !_previewAttached ||
        !_permissionGranted ||
        _inAnalysis) return;
    final generation = ++_cameraGeneration;
    _beginWait('正在打开相机');
    _started = true;
    _syncVisionCamera();
    _vision.beginBinding();
    setState(() {
      _starting = true;
      _error = null;
    });
    try {
      _eventSubscription ??= CameraBridge.events.listen((event) {
        if (!mounted || _background || _inAnalysis || !_started) return;
        _dispatchCameraEvent(event);
      }, onError: (Object error) {
        if (mounted && !_background && !_inAnalysis) {
          _vision.recordChannelError();
        }
      });
      final capabilities = await CameraBridge.start(
          lens: _controls.lens, aspectRatio: _controls.aspectRatio);
      if (!mounted || generation != _cameraGeneration) return;
      if (capabilities['previewFirstFrame'] != true) {
        throw StateError('未收到预览首帧确认');
      }
      _controls.reset(capabilities);
      _syncVisionCamera();
      _vision.confirmSession(capabilities['sessionId']);
      _vision.timeline?.note('preview', 'firstFrameConfirmed');
      if (capabilities['filterPreviewUnavailable'] == true) {
        if (_filters.selectedId != 'original')
          _savedFilter = Map.of(_filters.accepted);
        _filterFallback = true;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('实时滤镜不可用，已恢复原色预览')));
      }
      await _loadFilterChoices();
      if (!mounted || generation != _cameraGeneration) return;
      await _filters.restore();
      if (capabilities['filterPreviewUnavailable'] != true)
        _filterFallback = false;
      if (capabilities['filterPreviewUnavailable'] != true &&
          _savedFilter != null) {
        await _filters.restoreRecipe(_savedFilter!);
        if (_filters.error == null) {
          _savedFilter = null;
          _filterFallback = false;
        }
      }
      if (!mounted || generation != _cameraGeneration) return;
      setState(() {
        _starting = false;
      });
    } catch (error) {
      if (!mounted || generation != _cameraGeneration) return;
      _vision.stop();
      setState(() {
        _started = false;
        _starting = false;
        _error = error.toString().contains('PREVIEW_LAYOUT')
            ? '取景视图暂未就绪，请重试启动相机'
            : '相机启动失败：${error.toString()}';
      });
    } finally {
      if (mounted && generation == _cameraGeneration) {
        _endWait();
        _drainRebind();
      }
    }
  }

  void _syncVisionCamera() {
    final trace = _vision.timeline;
    if (trace == null) return;
    trace.previewLens = _controls.lens;
    trace.previewAspect = _controls.aspectRatio;
    trace.zoom = _controls.zoom;
  }

  void _dispatchCameraEvent(Object? message) {
    if (_vision.dispatch(message) || message is! Map) return;
    final currentSession = _controls.capabilities['sessionId'];
    if (message['previewRecovering'] == true) {
      if (message['sessionId'] != null &&
          message['sessionId'] != currentSession) return;
      _vision.beginBinding(reason: 'previewRecovering');
      _filters.cancelComparison();
      setState(() => _starting = true);
      _beginWait('正在恢复相机预览');
      return;
    }
    if (message['filterPreviewUnavailable'] != true &&
        message['previewRecovered'] != true) return;
    if (message['previousSessionId'] != null &&
        message['previousSessionId'] != currentSession) return;
    final capabilities = message['capabilities'];
    if (message['cameraRecovered'] == false) {
      _vision.stop();
    } else if (capabilities is Map) {
      _vision.confirmSession(capabilities['sessionId']);
    }
    setState(() {
      _clearFocus();
      _calibrationTaps.clear();
      if (capabilities is Map) {
        _controls.reset(Map<String, dynamic>.from(capabilities));
        _syncVisionCamera();
        if (message['previewRecovered'] == true &&
            message['cameraRecovered'] == true) {
          _vision.timeline?.note('preview', 'recoveryFirstFrameConfirmed');
        }
      }
      if (message['cameraRecovered'] == false) {
        _started = false;
        _error = '原色预览恢复失败，请重试启动相机';
      }
      _starting = false;
    });
    _endWait();
    if (message['filterPreviewUnavailable'] == true) {
      if (_filters.selectedId != 'original')
        _savedFilter = Map.of(_filters.accepted);
      setState(() => _filterFallback = true);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('实时滤镜不可用，已尝试恢复原色预览')));
    }
    _loadFilterChoices();
  }

  Future<void> _capture() async {
    if (_filters.comparing) return;
    if (!_started ||
        _starting ||
        _rebindPending ||
        _rebinding ||
        _capturing ||
        _controlsBusy) return;
    setState(() {
      _expandedControl = null;
      _capturing = true;
    });
    try {
      await _filters.flush();
      if (!mounted) return;
      final requestId = CaptureRequest.newId();
      final recipe = await _filters.shutterRecipe();
      final snapshot = CaptureRequest.snapshot({
        'lens': _controls.lens,
        'aspectRatio': _controls.aspectRatio,
        'orientation': _orientation?.name,
        'sessionId': _controls.capabilities['sessionId'],
        'filterRecipe': recipe,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'calibrationTaps': _calibrationTaps,
      });
      if (!_filters.synchronized) throw StateError('滤镜状态未确认，请恢复原色后再拍');
      final work = await (widget.workStore ?? WorkStore.instance)
          .capture(requestId, () async {
        final result = await CameraBridge.capture(requestId);
        return {
          ...result,
          'captureContext': snapshot,
          if (kDebugMode)
            'flutterFilterEventsAtCapture': List.of(_filters.diagnostics),
          'calibrationTaps': snapshot['calibrationTaps']
        };
      });
      final path = work.path;
      unawaited(_store.render(work).then<void>((rendered) {
        if (mounted && _recent?.requestId == rendered.requestId)
          setState(() => _recent = rendered);
      }).catchError((Object _) {}));
      if (!mounted) return;
      _calibrationTaps.clear();
      if (path.isEmpty) {
        throw StateError('没有拿到照片路径');
      }
      if (widget.returnPhoto) {
        Navigator.of(context).pop(path);
      } else {
        ++_recentGeneration;
        setState(() {
          _capturing = false;
          _recent = work;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('照片已保存'), duration: Duration(seconds: 1)));
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _capturing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('拍照失败：${error.toString()}')),
      );
    } finally {
      if (mounted && _capturing) setState(() => _capturing = false);
      _drainRebind();
    }
  }

  Future<void> _changeControls(Future<void> Function() action,
      {bool switching = false,
      Map<String, dynamic>? Function()? zoomAcknowledgement}) async {
    if (_controlsBusy || _capturing || _starting) return;
    setState(() {
      _clearFocus();
      if (switching) _calibrationTaps.clear();
      _controlsBusy = true;
    });
    final generation = _cameraGeneration;
    final previousSession = _controls.capabilities['sessionId'];
    if (switching) {
      _vision.beginBinding(reason: 'lensSwitch');
      _beginWait('正在切换镜头');
    }
    if (zoomAcknowledgement != null) _vision.beginGeometryChange();
    var applied = false;
    try {
      if (switching) await _filters.flush();
      await action();
      applied = true;
      if (switching) {
        await _loadFilterChoices();
        await _filters.restore();
      }
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('相机控件操作失败：$error')));
    } finally {
      if (mounted && generation == _cameraGeneration) {
        _syncVisionCamera();
        if (switching) {
          final id = _controls.capabilities['sessionId'];
          // A failed switch can still have rebound the original lens.
          if (id == previousSession) {
            _vision.stop();
          } else {
            _vision.confirmSession(id);
            _vision.timeline?.note('preview', 'lensSwitchFirstFrameConfirmed');
          }
        }
        if (zoomAcknowledgement != null) {
          final ack = zoomAcknowledgement();
          final floor = ack?['visionGeometryFloor'];
          _vision.finishGeometryChange(
            applied: applied && ack?['visionZoomChanged'] != false,
            nativeFloor: floor is int ? floor : null,
          );
        }
      }
      if (switching) _endWait();
      if (mounted) setState(() => _controlsBusy = false);
      _drainRebind();
    }
  }

  bool get _controlsEnabled =>
      !_filters.comparing &&
      !_starting &&
      !_rebindPending &&
      !_rebinding &&
      !_capturing &&
      !_controlsBusy &&
      _error == null;

  Widget _compactButton(
          {required Widget child,
          required VoidCallback? onPressed,
          String? tooltip}) =>
      Material(
          color: Colors.black45,
          borderRadius: BorderRadius.circular(24),
          child: tooltip == null
              ? TextButton(onPressed: onPressed, child: child)
              : IconButton(
                  tooltip: tooltip,
                  onPressed: onPressed,
                  icon: child,
                  color: Colors.white,
                  disabledColor: Colors.white38));

  void _toggleControl(String name) => setState(() {
        _filtersOpen = false;
        _expandedControl = _expandedControl == name ? null : name;
      });

  Future<void> _changeZoom(double value) {
    Map<String, dynamic>? ack;
    return _changeControls(
      () => _controls.apply(
          newZoom: value, onAcknowledged: (value) => ack = value),
      zoomAcknowledgement:
          (value - _controls.zoom).abs() > 0.000001 ? () => ack : null,
    );
  }

  Widget _slider() {
    final zoom = _expandedControl == 'zoom';
    return Material(
        color: Colors.black54,
        borderRadius: BorderRadius.circular(16),
        child: Slider(
          value: zoom ? _controls.zoom : _controls.exposure.toDouble(),
          min: zoom ? _controls.minZoom : _controls.minExposure.toDouble(),
          max: zoom ? _controls.maxZoom : _controls.maxExposure.toDouble(),
          divisions: !zoom && _controls.maxExposure > _controls.minExposure
              ? _controls.maxExposure - _controls.minExposure
              : null,
          onChanged: !_controlsEnabled ||
                  (zoom
                      ? _controls.maxZoom <= _controls.minZoom
                      : _controls.maxExposure <= _controls.minExposure)
              ? null
              : zoom
                  ? _changeZoom
                  : (value) => _changeControls(
                      () => _controls.apply(newExposure: value.round())),
        ));
  }

  @override
  void dispose() {
    _filters.removeListener(_filterChanged);
    _filters.cancelComparison();
    ++_cameraGeneration;
    if (widget.filterController == null) _filters.dispose();
    _focusTimer?.cancel();
    _waitTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_cancelCameraEvents());
    _vision.dispose();
    _visionOptions.dispose();
    unawaited(CameraBridge.stop().catchError((Object _) {}));
    super.dispose();
  }

  Future<void> _openAnalysis() async {
    if (widget.analysisBuilder == null) return;
    await _openSecondary(widget.analysisBuilder!);
  }

  Future<void> _openSecondary(WidgetBuilder builder) async {
    _filters.cancelComparison();
    if (_inAnalysis || _capturing || _controlsBusy || _starting || _rebinding)
      return;
    setState(() => _controlsBusy = true);
    // Keep AndroidView attached until its final filter write and native GL stop finish.
    try {
      await _filters.flush();
      if (!mounted) return;
      ++_cameraGeneration;
      _vision.stop(reason: 'secondaryPage');
      await _cancelCameraEvents();
      await CameraBridge.stop();
    } catch (error) {
      if (mounted) {
        setState(() => _controlsBusy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('相机暂停失败，请重试：$error')));
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      _clearFocus();
      _inAnalysis = true;
      _previewAttached = false;
      _started = false;
      _starting = true;
      _controlsBusy = false;
    });
    await Navigator.of(context).push(MaterialPageRoute(builder: builder));
    if (!mounted) return;
    setState(() {
      _inAnalysis = false;
      _starting = true;
      _error = null;
      _permissionGranted = false;
      ++_viewEpoch;
    });
    await _requestPermission(request: false);
    await _restoreRecent();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildBody(),
            ShotGuidanceOverlay(
              guidance: widget.shotGuidance,
              enabled: GuidanceAdmission.formalEnabled,
              visible: _permissionGranted &&
                  !_inAnalysis &&
                  !_background &&
                  _controlsEnabled &&
                  !_visionOpen &&
                  !_visionCalibrationOpen &&
                  !_filtersOpen &&
                  _expandedControl == null &&
                  !_filterFallback &&
                  !_filters.showingOriginal &&
                  _waitMessage == null,
            ),
          ],
        ),
      ),
    );
  }

  Map<String, Object?> _overlayDiagnostics() {
    final view = _previewLayout.currentContext?.findRenderObject();
    final size = view is RenderBox && view.hasSize ? view.size : null;
    final geometry = _vision.geometry;
    final options = _visionOptions.value;
    final projection = size == null
        ? null
        : VisionOverlayScene.project(
            sessionId: _vision.sessionId,
            geometry: geometry,
            result: _vision.result,
            size: size,
            dpr: MediaQuery.devicePixelRatioOf(context),
            options: options,
            display: _stabilizer.displayFor(_vision.result),
          );
    List<double> edges(Rect rect) =>
        [rect.left, rect.top, rect.right, rect.bottom];
    return {
      'options': options.toJson(),
      'stability': _stabilizer.diagnostics(_vision.result),
      'previewLogicalSize': size == null ? null : [size.width, size.height],
      'previewSizePx': geometry == null
          ? null
          : [geometry.previewSizePx.width, geometry.previewSizePx.height],
      'geometryId': projection == null ? null : geometry?.geometryId,
      'visibleLogicalRect':
          projection == null ? null : edges(projection.visible),
      'drawnSubjectCount': projection?.subjects.length ?? 0,
      'drawnPointCount': options.points
          ? projection?.subjects.fold<int>(
                  0, (count, subject) => count + subject.points.length) ??
              0
          : 0,
      'subjects': projection?.subjects
          .map((subject) => {
                'box': subject.box == null ? null : edges(subject.box!),
                'boxSource':
                    subject.box == null ? null : subject.boxSource?.name,
                'points': subject.points.map(
                    (name, offset) => MapEntry(name, [offset.dx, offset.dy])),
                'boneCount': subject.bones.length,
              })
          .toList(),
    };
  }

  Widget _visionPanel() => Positioned.fill(
        top: 58,
        bottom: 112,
        left: 12,
        right: 12,
        child: LayoutBuilder(builder: (context, constraints) {
          final dockLeft = _orientation == Orientation.landscape &&
              constraints.maxWidth >= 426;
          final width = dockLeft
              ? ((constraints.maxWidth - 218) / 2).clamp(0.0, 250.0)
              : (constraints.maxWidth - 104).clamp(0.0, 350.0);
          return Padding(
            padding: EdgeInsets.only(bottom: dockLeft ? 0 : 88),
            child: Align(
              alignment: dockLeft ? Alignment.topLeft : Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width, maxHeight: 285),
                child: VisionDiagnosticsPanel(
                  controller: _vision,
                  overlayOptions: _visionOptions,
                  overlayDiagnostics: _overlayDiagnostics,
                  onCalibration: _openVisionCalibration,
                  onClose: () => setState(() => _visionOpen = false),
                  lens: _controls.lens,
                  aspectRatio: _controls.aspectRatio,
                ),
              ),
            ),
          );
        }),
      );

  Widget _buildBody() {
    final viewEpoch = _viewEpoch;
    if (_inAnalysis) return const SizedBox.expand();
    if (_error != null && !_permissionGranted) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.no_photography_outlined,
                  color: Colors.white54, size: 42),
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

    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
            child: AspectRatio(
                aspectRatio: _orientation == Orientation.landscape
                    ? (_controls.aspectRatio == '1:1'
                        ? 1
                        : _controls.aspectRatio == '16:9'
                            ? 16 / 9
                            : 4 / 3)
                    : (_controls.aspectRatio == '1:1'
                        ? 1
                        : _controls.aspectRatio == '16:9'
                            ? 9 / 16
                            : 3 / 4),
                child:
                    Stack(key: _previewLayout, fit: StackFit.expand, children: [
                  AndroidView(
                    key: ValueKey('camera-preview-$viewEpoch'),
                    viewType: 'guangji/camera_preview',
                    onPlatformViewCreated: (_) {
                      if (!mounted || viewEpoch != _viewEpoch || _inAnalysis)
                        return;
                      _previewAttached = true;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && !_rebinding) _startCamera();
                      });
                    },
                  ),
                  if (kDebugMode && !_visionCalibrationOpen)
                    Positioned.fill(
                        child: VisionPoseOverlay(
                            controller: _vision,
                            options: _visionOptions,
                            stabilizer: _stabilizer)),
                  Positioned.fill(
                      child: LayoutBuilder(
                          builder: (context, constraints) => GestureDetector(
                                key: const ValueKey('preview-focus-surface'),
                                behavior: HitTestBehavior.opaque,
                                onTapUp: (details) => _focusAt(
                                    details.localPosition, constraints.biggest),
                                onLongPressStart: (_) {
                                  if (!_controlsEnabled ||
                                      _filters.selectedId == 'original') return;
                                  _clearFocus();
                                  unawaited(_filters
                                      .beginComparison()
                                      .catchError((Object error) {
                                    if (mounted)
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(SnackBar(
                                              content: Text('原色对比失败：$error')));
                                    return _filters.endComparison();
                                  }));
                                },
                                onLongPressEnd: (_) =>
                                    unawaited(_filters.endComparison()),
                                onLongPressCancel: () =>
                                    unawaited(_filters.endComparison()),
                                onLongPressMoveUpdate: (details) {
                                  if (!constraints.biggest
                                      .contains(details.localPosition))
                                    unawaited(_filters.endComparison());
                                },
                                child: const SizedBox.expand(),
                              ))),
                  if (_filters.showingOriginal)
                    const Positioned(
                        top: 12,
                        left: 0,
                        right: 0,
                        child: IgnorePointer(
                            child: Center(
                                child: Text('原图',
                                    style: TextStyle(color: Colors.white))))),
                  if (_focusPoint != null)
                    Positioned(
                        left: _focusPoint!.dx - 24,
                        top: _focusPoint!.dy - 24,
                        child: IgnorePointer(
                            child: Semantics(
                                label: '已点选对焦位置',
                                child: Container(
                                  key: const ValueKey('focus-selection'),
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                      border: Border.all(
                                          color: Colors.white, width: 2)),
                                )))),
                ]))),
        Positioned(
            top: 64,
            right: 12,
            child: _compactButton(
                onPressed: _controlsEnabled
                    ? () => _rebind(_controls.aspectRatio == '4:3'
                        ? '1:1'
                        : _controls.aspectRatio == '1:1'
                            ? '16:9'
                            : '4:3')
                    : null,
                child: Text(_controls.aspectRatio,
                    style: const TextStyle(color: Colors.white)))),
        if (kDebugMode)
          Positioned(
              top: 112,
              right: 12,
              child: _compactButton(
                  tooltip: '复制点按坐标',
                  onPressed: _copyTaps,
                  child: const Icon(Icons.content_copy))),
        if (kDebugMode)
          Positioned(
              top: 8,
              left: 68,
              child: _compactButton(
                  tooltip: 'AI视觉诊断',
                  onPressed: () => setState(() => _visionOpen = !_visionOpen),
                  child: const Icon(Icons.monitor_heart_outlined))),
        if (kDebugMode && _visionOpen) _visionPanel(),
        if (kDebugMode)
          Positioned(
              top: 17,
              left: 120,
              right: 112,
              child: ValueListenableBuilder(
                  valueListenable: _visionOptions,
                  builder: (_, options, __) => options.compact
                      ? VisionCompactDiagnostics(controller: _vision)
                      : const SizedBox.shrink())),
        Positioned(
            top: 8,
            left: 12,
            child: _compactButton(
                tooltip: _controls.hasFlash ? '闪光灯 ${_controls.flash}' : '无闪光灯',
                onPressed: _controlsEnabled && _controls.hasFlash
                    ? () => _changeControls(() => _controls.apply(
                        newFlash: _controls.flash == 'off'
                            ? 'on'
                            : _controls.flash == 'on'
                                ? 'auto'
                                : 'off'))
                    : null,
                child: Icon(_controls.flash == 'on'
                    ? Icons.flash_on
                    : _controls.flash == 'auto'
                        ? Icons.flash_auto
                        : Icons.flash_off))),
        if (widget.analysisBuilder != null)
          Positioned(
              top: 8,
              right: 12,
              child: _compactButton(
                  onPressed:
                      _capturing || _inAnalysis || _controlsBusy || _starting
                          ? null
                          : _openAnalysis,
                  child: const Text('照片分析',
                      style: TextStyle(color: Colors.white)))),
        Positioned(
            right: 16,
            bottom: 48,
            child: _compactButton(
                tooltip: '切换镜头',
                onPressed: _controlsEnabled
                    ? () =>
                        _changeControls(_controls.switchLens, switching: true)
                    : null,
                child: const Icon(Icons.flip_camera_android))),
        Positioned(
            bottom: 140,
            left: 0,
            right: 0,
            child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _compactButton(
                      onPressed: _controlsEnabled
                          ? () => _toggleControl('zoom')
                          : null,
                      child: Text('${_controls.zoom.toStringAsFixed(1)}×',
                          style: const TextStyle(color: Colors.white))),
                  const SizedBox(width: 12),
                  _compactButton(
                      tooltip: '滤镜',
                      onPressed: _controlsEnabled
                          ? () => setState(() {
                                _filtersOpen = !_filtersOpen;
                                if (_filtersOpen) _loadFilterChoices();
                                _expandedControl = null;
                              })
                          : null,
                      child: const Icon(Icons.filter_vintage_outlined)),
                  const SizedBox(width: 8),
                  _compactButton(
                      tooltip: '曝光',
                      onPressed: _controlsEnabled
                          ? () => _toggleControl('exposure')
                          : null,
                      child: const Icon(Icons.exposure)),
                ])),
        if (_expandedControl != null)
          Positioned(bottom: 196, left: 48, right: 48, child: _slider()),
        if (_filterFallback)
          Positioned(
              top: 160,
              left: 100,
              right: 100,
              child: TextButton(
                  onPressed: _controlsEnabled ? () => _rebind() : null,
                  child: const Text('重试实时滤镜'))),
        if (_filtersOpen)
          Positioned(
              bottom: 192,
              left: 12,
              right: 12,
              child: FilterPanel(
                  controller: _filters,
                  thumbnail: _recent?.path,
                  enabled: _controlsEnabled)),
        if (_error != null)
          Center(
              child: Card(
                  child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(_error!, textAlign: TextAlign.center),
              FilledButton(
                  onPressed: _startCamera, child: const Text('重试启动相机')),
            ]),
          ))),
        if (_waitMessage != null && _error == null)
          Positioned(
            top: 64,
            left: 12,
            right: 12,
            child: _statusBar(),
          ),
        Positioned(
          left: 16,
          bottom: 48,
          child: Tooltip(
            message: _recent == null ? '相册' : '最近一张照片',
            child: InkWell(
              onTap: _capturing ? null : _openRecent,
              child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                      width: 56,
                      height: 56,
                      child: _recent == null
                          ? const ColoredBox(
                              color: Colors.white10,
                              child: Icon(Icons.photo_library_outlined,
                                  color: Colors.white))
                          : WorkThumbnail(work: _recent!, store: _store))),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 32,
          child: Center(
            child: FloatingActionButton.large(
              tooltip: '拍照',
              onPressed: _starting ||
                      _filters.comparing ||
                      _rebindPending ||
                      _rebinding ||
                      _capturing ||
                      _controlsBusy ||
                      _error != null
                  ? null
                  : _capture,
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

  Widget _statusBar() {
    final text = _waitMessage!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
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
