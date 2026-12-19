import 'dart:async';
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
  FilterChoice('original', '原色', true, {
    'id': 'original',
    'strength': 0.0,
    'saturation': 1.0,
    'contrast': 1.0,
    'warmth': 0.0,
    'version': 1
  }, thumbnail: 'assets/filters/neutral_thumbnail.png'),
  FilterChoice('film', '胶片', false, {
    'id': 'film',
    'strength': 0.65,
    'version': 1,
  }, thumbnail: 'assets/filters/thumbnails/film.png'),
  FilterChoice('ccd', 'CCD', false, {
    'id': 'ccd',
    'strength': 0.60,
    'version': 1,
  }, thumbnail: 'assets/filters/thumbnails/ccd.png'),
  FilterChoice('instant', '拍立得', false, {
    'id': 'instant',
    'strength': 0.70,
    'version': 1,
  }, thumbnail: 'assets/filters/thumbnails/instant.png'),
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
  Future<void>? _runner;
  Timer? _timer;
  bool _disposed = false;
  int _revision = 0;
  String? error;
  double? _draftPercent;
  bool synchronized = true;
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
    if (!next.any((f) => f.id == oldSelected && f.available)) {
      _accepted = Map.of(next.first.recipe);
      _wanted = Map.of(_accepted);
      _runner ??= _drain();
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
    if (selectedId == 'original') return;
    _revision++;
    _draftPercent = value.clamp(0, 100).toDouble();
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 150), () {
      _timer = null;
      _queue({..._accepted, 'strength': _draftPercent! / 100});
    });
    _notify();
  }

  Future<void> flush() async {
    if (_timer != null) {
      _timer!.cancel();
      _timer = null;
      _queue({..._accepted, 'strength': _draftPercent! / 100});
    }
    while (_runner != null) {
      await _runner;
    }
  }

  void _queue(Map<String, dynamic> recipe) {
    _revision++;
    _wanted = recipe;
    error = null;
    _runner ??= _drain();
    _notify();
  }

  Future<void> _drain() async {
    // Start asynchronously so _runner is assigned even with a synchronous test double.
    await Future<void>.value();
    while (_wanted != null && !_disposed) {
      final recipe = _wanted!;
      _wanted = null;
      final revision = _revision;
      try {
        final result = await _apply(recipe);
        if (result['id'] != recipe['id'] ||
            result['strength'] is! num ||
            !(result['strength'] as num).isFinite ||
            (result['strength'] as num) < 0 ||
            (result['strength'] as num) > 1) {
          throw StateError('原生没有确认滤镜配方');
        }
        if (revision == _revision) {
          _accepted = Map.of(result);
          error = null;
          _draftPercent = null;
          synchronized = true;
        }
      } catch (_) {
        if (revision == _revision) {
          try {
            final restored = await _apply(Map.of(_accepted));
            if (restored['id'] != _accepted['id'] ||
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
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _wanted = null;
    _timer?.cancel();
    super.dispose();
  }
}

/// 把原生能力表转成 A 侧条目；只有 ready && previewSupported 才可点。
List<FilterChoice> filterChoicesFromCapabilities(
    List<Map<String, dynamic>> capabilities) {
  final choices = capabilities.map((raw) {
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
  }).where((choice) => choice.id.isNotEmpty).toList();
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
