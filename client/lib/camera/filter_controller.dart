import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import '../native/camera_bridge.dart';

class FilterChoice {
  const FilterChoice(this.id, this.name, this.available, this.recipe,
      {this.thumbnail});
  final String id;
  final String name;
  final bool available;
  final Map<String, dynamic> recipe;
  final String? thumbnail;
}

const cameraFilters = [
  FilterChoice(
      'original',
      '原色',
      true,
      {
        'id': 'original',
        'strength': 0.0,
        'saturation': 1.0,
        'contrast': 1.0,
        'warmth': 0.0,
        'version': 1
      },
      thumbnail: 'assets/filters/neutral_thumbnail.png'),
  FilterChoice(
      'film',
      '胶片',
      false,
      {
        'id': 'film',
        'strength': 0.65,
        'version': 1,
      },
      thumbnail: 'assets/filters/thumbnails/film.png'),
  FilterChoice(
      'ccd',
      'CCD',
      false,
      {
        'id': 'ccd',
        'strength': 0.60,
        'version': 1,
      },
      thumbnail: 'assets/filters/thumbnails/ccd.png'),
  FilterChoice(
      'instant',
      '拍立得',
      false,
      {
        'id': 'instant',
        'strength': 0.70,
        'version': 1,
      },
      thumbnail: 'assets/filters/thumbnails/instant.png'),
];

/// Serialized native writes; only the latest acknowledged request becomes selected.
class FilterController extends ChangeNotifier {
  FilterController(
      {List<FilterChoice> choices = cameraFilters,
      Future<Map<String, dynamic>> Function(Map<String, dynamic>)? apply})
      : choices = List.of(choices),
        _apply = apply ?? CameraBridge.setFilter;
  List<FilterChoice> choices;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) _apply;
  Map<String, dynamic> _accepted = Map.of(cameraFilters.first.recipe);
  Map<String, dynamic>? _wanted;
  Map<String, dynamic>? _intent;
  String? _inFlightId;
  Future<void>? _runner;
  Timer? _timer;
  bool _disposed = false;
  int _revision = 0;
  String? error;
  double? _draftPercent;
  bool synchronized = true;
  bool comparing = false;
  bool showingOriginal = false;
  bool _endingCompare = false;
  int _compareEpoch = 0;
  Future<void>? _compareWork;
  Map<String, dynamic>? _compareRecipe;
  Future<void> beginComparison() async {
    if (comparing || selectedId == 'original') return;
    comparing = true;
    _compareRecipe = null;
    final epoch = ++_compareEpoch;
    _notify();
    _compareWork = () async {
      await flush();
      if (epoch != _compareEpoch) return;
      _compareRecipe = Map.of(_accepted);
      final result = await _apply(Map.of(cameraFilters.first.recipe));
      if (epoch != _compareEpoch) return;
      if (!_confirmed(result, cameraFilters.first.recipe))
        throw StateError('原色预览未确认');
      showingOriginal = true;
      _notify();
    }();
    await _compareWork;
  }

  Future<void> endComparison() async {
    if (!comparing || _endingCompare) return;
    _endingCompare = true;
    final epoch = _compareEpoch;
    try {
      try {
        await _compareWork;
      } catch (_) {}
      if (epoch != _compareEpoch) return;
      final recipe = _compareRecipe ?? Map.of(_accepted);
      final restored = await _apply(recipe);
      if (epoch != _compareEpoch) return;
      if (!_confirmed(restored, recipe) ||
          restored['version'] != recipe['version'] ||
          ((restored['strength'] as num) - (recipe['strength'] as num)).abs() >
              0.00001) throw StateError('滤镜恢复未确认');
      _accepted = Map.of(restored);
      _intent = Map.of(_accepted);
      synchronized = true;
      error = null;
    } catch (failure) {
      if (epoch == _compareEpoch) {
        synchronized = false;
        error = '对比结束后滤镜恢复失败，请重选滤镜';
      }
    } finally {
      if (epoch == _compareEpoch) {
        comparing = false;
        showingOriginal = false;
        _endingCompare = false;
        _notify();
      }
    }
  }

  void cancelComparison() {
    if (!comparing) return;
    ++_compareEpoch;
    comparing = false;
    showingOriginal = false;
    _endingCompare = false;
    synchronized = false;
    _notify();
  }

  final List<Map<String, dynamic>> diagnostics = [];
  void _record(String code, Map<String, dynamic> values) {
    if (!kDebugMode) return;
    if (diagnostics.length >= 32) diagnostics.removeAt(0);
    diagnostics.add({
      'time': DateTime.now().toUtc().toIso8601String(),
      'code': code,
      ...values
    });
  }

  Map<String, dynamic> get accepted => Map.unmodifiable(_accepted);
  String get selectedId => _accepted['id'] as String;
  double get percent =>
      _draftPercent ?? ((_accepted['strength'] as num).toDouble() * 100);
  bool get applying => _runner != null || _timer != null;
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void updateChoices(List<FilterChoice> next) {
    if (next.isEmpty || _disposed) return;
    final oldSelected = selectedId;
    choices = List.of(next);
    bool allowed(String? id) =>
        id == null || next.any((f) => f.id == id && f.available);
    if (!allowed(oldSelected) ||
        !allowed(_wanted?['id'] as String?) ||
        !allowed(_inFlightId)) {
      _timer?.cancel();
      _timer = null;
      _draftPercent = null;
      _queue(Map.of(cameraFilters.first.recipe));
    }
    _notify();
  }

  void select(String id) {
    final option = choices.where((f) => f.id == id).firstOrNull;
    if (option == null || !option.available) return;
    _timer?.cancel();
    _timer = null;
    _draftPercent = null;
    _queue(Map.of(option.recipe));
  }

  void setPercent(double value) {
    final target = _intent ?? _accepted;
    if (target['id'] == 'original') return;
    _revision++;
    _draftPercent = value.clamp(0, 100).toDouble();
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 150), () {
      _timer = null;
      _queue({...(_intent ?? _accepted), 'strength': _draftPercent! / 100});
    });
    _notify();
  }

  Future<void> flush() async {
    while (_timer != null || _runner != null) {
      if (_timer != null) {
        _timer!.cancel();
        _timer = null;
        _queue({...(_intent ?? _accepted), 'strength': _draftPercent! / 100});
      }
      final running = _runner;
      if (running != null) await running;
    }
  }

  /// Rebind the accepted full recipe, including user strength, without selecting defaults.
  Future<void> restore() async {
    await flush();
    _queue(Map.of(_accepted));
    await flush();
  }

  Future<void> restoreRecipe(Map<String, dynamic> recipe) async {
    await flush();
    if (!choices.any((c) => c.id == recipe['id'] && c.available)) return;
    _queue(Map.of(recipe));
    await flush();
  }

  Future<Map<String, dynamic>> shutterRecipe() async {
    if (comparing) throw StateError('请松开原色对比，等待滤镜恢复后拍照');
    await flush();
    if (!synchronized || error != null) {
      throw StateError(error ?? '滤镜尚未确认，请重试后拍照');
    }
    return Map<String, dynamic>.from(_accepted);
  }

  void _queue(Map<String, dynamic> recipe) {
    _record(
        'FILTER_REQUEST', {'id': recipe['id'], 'strength': recipe['strength']});
    _revision++;
    _wanted = recipe;
    _intent = Map.of(recipe);
    error = null;
    _runner ??= _drain();
    _notify();
  }

  bool _confirmed(Map<String, dynamic> result, Map<String, dynamic> recipe) =>
      result['id'] == recipe['id'] &&
      result['applied'] == true &&
      result['version'] is num &&
      result['applySequence'] is num &&
      result['lastValid'] is Map &&
      (recipe['id'] == 'original' || result['previewApplied'] == true) &&
      result['strength'] is num &&
      (result['strength'] as num).isFinite &&
      (result['strength'] as num) >= 0 &&
      (result['strength'] as num) <= 1;

  Future<void> _drain() async {
    // Start asynchronously so _runner is assigned even with a synchronous test double.
    await Future<void>.value();
    while (_wanted != null && !_disposed) {
      final recipe = _wanted!;
      _inFlightId = recipe['id'] as String;
      _wanted = null;
      final revision = _revision;
      try {
        final result = await _apply(recipe);
        if (!_confirmed(result, recipe)) {
          throw StateError('原生没有确认滤镜配方');
        }
        if (revision == _revision) {
          _record('FILTER_CONFIRMED', result);
          _accepted = Map.of(result);
          _intent = Map.of(_accepted);
          error = null;
          _draftPercent = null;
          synchronized = true;
        }
      } catch (failure) {
        _record('FILTER_FAILURE', {
          'reason': failure.toString(),
          if (failure is PlatformException) 'details': failure.details,
          'id': recipe['id'],
          'strength': recipe['strength']
        });
        if (revision == _revision) {
          final details = failure is PlatformException && failure.details is Map
              ? failure.details as Map
              : null;
          final nativeLast = details?['lastValid'];
          if (details?['preservedLastValid'] == true &&
              nativeLast is Map &&
              choices.any((choice) => choice.id == nativeLast['id']) &&
              nativeLast['strength'] is num &&
              (nativeLast['strength'] as num).isFinite &&
              (nativeLast['strength'] as num) >= 0 &&
              (nativeLast['strength'] as num) <= 1) {
            _accepted = Map<String, dynamic>.from(nativeLast);
            _intent = Map.of(_accepted);
            synchronized = true;
            error =
                '${failure is PlatformException ? failure.code : 'FILTER_APPLY_FAILED'}：滤镜未应用，已保留原生有效状态';
            _draftPercent = null;
            _notify();
            continue;
          }
          try {
            final restored = await _apply(Map.of(_accepted));
            if (!_confirmed(restored, _accepted) ||
                restored['strength'] != _accepted['strength'])
              throw StateError('恢复未确认');
            synchronized = true;
          } catch (_) {
            synchronized = false;
            error = '滤镜恢复未确认，请重新打开相机';
          }
          error ??= '滤镜应用失败，已恢复上次状态';
          _draftPercent = null;
        }
      }
      _notify();
    }
    _runner = null;
    _inFlightId = null;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    cancelComparison();
    _wanted = null;
    _timer?.cancel();
    super.dispose();
  }
}

/// 把原生能力表转成 A 侧条目；只有 ready && previewSupported 才可点。
List<FilterChoice> filterChoicesFromCapabilities(
    List<Map<String, dynamic>> capabilities) {
  final choices = capabilities
      .map((raw) {
        final id = raw['id']?.toString() ?? '';
        final preview = raw['ready'] == true && raw['previewSupported'] == true;
        final strength = (raw['defaultStrength'] as num?)?.toDouble() ?? 0;
        return FilterChoice(
          id,
          raw['name']?.toString() ?? id,
          id == 'original' || preview,
          {
            'id': id,
            'strength': strength,
            'version': (raw['version'] as num?)?.toInt() ?? 1,
          },
          thumbnail: raw['thumbnail']?.toString(),
        );
      })
      .where((choice) => choice.id.isNotEmpty)
      .toList();
  if (choices.isEmpty) return cameraFilters;
  if (!choices.any((choice) => choice.id == 'original')) {
    choices.insert(0, cameraFilters.first);
  }
  return choices;
}

/// 从原生查询能力；查询失败时只保留原色可用，不凭猜测解锁其他滤镜。
Future<List<FilterChoice>> loadNativeFilterChoices() async {
  try {
    return filterChoicesFromCapabilities(
        await CameraBridge.getFilterCapabilities());
  } catch (_) {
    return cameraFilters;
  }
}
