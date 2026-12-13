import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

import 'camera/camera_preview_page.dart';
import 'local_mock.dart';
import 'works/work_store.dart';
import 'works/work_review_page.dart';

/// 默认离线 Mock：不需要服务器、不需要网络。
/// 以后接真实 AI 时，把这里改成 false，并配置下面的 API_BASE。
const bool kUseLocalMock = true;

/// 只有 kUseLocalMock=false 时才会用到这个地址。
/// 隧道地址会变，App 右上角设置里可以直接改，不用重新打包。
const String kDefaultApiBase = String.fromEnvironment(
  'API_BASE',
  defaultValue: 'https://2540355eaa530a0e-175-2-39-134.serveousercontent.com',
);

/// 运行时使用的后端地址，设置里改了之后立刻生效。
String apiBase = kDefaultApiBase;

void main() {
  runApp(const PhotoGuideApp());
}

class PhotoGuideApp extends StatelessWidget {
  const PhotoGuideApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '旅行人像拍摄指导',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF2E6B5E),
        scaffoldBackgroundColor: const Color(0xFFF7F6F2),
      ),
      home: defaultTargetPlatform == TargetPlatform.android && !kIsWeb
          ? CameraPreviewPage(
              returnPhoto: false, analysisBuilder: (_) => const HomePage())
          : const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ImagePicker _picker = ImagePicker();

  File? _before;
  File? _after;
  AnalyzeResult? _beforeResult;
  AnalyzeResult? _afterResult;
  CompareResult? _compare;
  bool _loading = false;
  String? _error;

  Future<void> _pick(bool after) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('拍照'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;

    final picked = await _picker.pickImage(
      source: source,
      imageQuality: 85,
      maxWidth: 1600,
    );
    if (picked == null || !mounted) return;

    setState(() {
      final file = File(picked.path);
      if (after) {
        _after = file;
        _afterResult = null;
        _compare = null;
      } else {
        _before = file;
        _beforeResult = null;
        _after = null;
        _afterResult = null;
        _compare = null;
      }
      _error = null;
    });
  }

  Future<void> _captureWithCameraX(bool after) async {
    if (!Platform.isAndroid) return;
    final path = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const CameraPreviewPage()),
    );
    if (path == null || path.isEmpty || !mounted) return;
    setState(() {
      final file = File(path);
      if (after) {
        _after = file;
        _afterResult = null;
        _compare = null;
      } else {
        _before = file;
        _beforeResult = null;
        _after = null;
        _afterResult = null;
        _compare = null;
      }
      _error = null;
    });
  }

  Future<void> _openLatestWork() async {
    try {
      final works = await WorkStore.instance.load();
      if (!mounted) return;
      if (works.isEmpty) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('还没有已保存作品')));
        return;
      }
      await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => WorkReviewPage(work: works.first)));
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('读取作品失败：$error')));
    }
  }

  Future<void> _analyze(bool after) async {
    final file = after ? _after : _before;
    if (file == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await Api.analyze(file);
      if (!mounted) return;
      setState(() {
        if (after) {
          _afterResult = result;
        } else {
          _beforeResult = result;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _comparePhotos() async {
    if (_before == null || _after == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await Api.compare(_before!, _after!);
      if (!mounted) return;
      setState(() => _compare = result);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _cleanError(e));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _cleanError(Object e) => e.toString().replaceFirst('Exception: ', '');

  Future<void> _editServer() async {
    final controller = TextEditingController(text: apiBase);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('服务器地址'),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            hintText: 'https://....lhr.life',
            helperText: '隧道换了地址就在这里改，不用重新装 App。',
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );

    if (value == null || value.isEmpty) return;
    setState(() {
      apiBase =
          value.endsWith('/') ? value.substring(0, value.length - 1) : value;
      _beforeResult = null;
      _afterResult = null;
      _compare = null;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('旅行人像拍摄指导'),
        centerTitle: false,
        actions: [
          IconButton(
            tooltip: '最近作品',
            icon: const Icon(Icons.photo_outlined),
            onPressed: _openLatestWork,
          ),
          if (!kUseLocalMock)
            IconButton(
              tooltip: '设置服务器地址',
              icon: const Icon(Icons.settings_outlined),
              onPressed: _editServer,
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            kUseLocalMock
                ? '离线演示模式：不需要服务器，拍完直接看建议。'
                : '先拍一张，看看哪里可以调；照着建议再拍一张，对比前后。',
            style: const TextStyle(
              fontSize: 13,
              color: Colors.black54,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 12),
          _photoCard(
              title: '调整前', file: _before, result: _beforeResult, after: false),
          const SizedBox(height: 16),
          _photoCard(
              title: '调整后', file: _after, result: _afterResult, after: true),
          const SizedBox(height: 16),
          if (_before != null && _after != null)
            FilledButton.icon(
              onPressed: _loading ? null : _comparePhotos,
              icon: const Icon(Icons.compare_arrows),
              label: const Text('看看前后差别'),
            ),
          if (_compare != null) ...[
            const SizedBox(height: 16),
            _compareCard(_compare!),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            _errorBox(_error!),
          ],
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 16),
              child: LinearProgressIndicator(),
            ),
        ],
      ),
    );
  }

  Widget _photoCard({
    required String title,
    required File? file,
    required AnalyzeResult? result,
    required bool after,
  }) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Colors.black12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                if (result != null) _scoreChip(result.score),
              ],
            ),
            const SizedBox(height: 10),
            if (file == null)
              _placeholder()
            else
              PhotoWithOverlay(file: file, result: result),
            if (result != null && result.sceneLabel.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(
                    Icons.landscape_outlined,
                    size: 16,
                    color: Color(0xFF2E6B5E),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '场景：${result.sceneLabel}',
                    style: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF2E6B5E),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _loading ? null : () => _pick(after),
                    icon: const Icon(Icons.photo_camera_outlined, size: 18),
                    label: const Text('拍照/相册'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    onPressed: (_loading || file == null)
                        ? null
                        : () => _analyze(after),
                    icon: const Icon(Icons.search, size: 18),
                    label: const Text('分析'),
                  ),
                ),
              ],
            ),
            if (Platform.isAndroid)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed:
                        _loading ? null : () => _captureWithCameraX(after),
                    icon: const Icon(Icons.camera_alt_outlined, size: 18),
                    label: const Text('CameraX 实拍（原生）'),
                  ),
                ),
              ),
            if (result != null) ...[
              const SizedBox(height: 12),
              Text(
                result.summary,
                style: const TextStyle(fontSize: 13, height: 1.45),
              ),
              if (result.issues.isNotEmpty) ...[
                const SizedBox(height: 8),
                ...result.issues.map(_issueTile),
              ],
              if (result.suggestions.isNotEmpty) ...[
                const SizedBox(height: 10),
                ...result.suggestions.asMap().entries.map(
                      (entry) => _suggestionTile(entry.key + 1, entry.value),
                    ),
              ],
              if (result.explanation != null) ...[
                const SizedBox(height: 10),
                _explanationCard(result.explanation!),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _placeholder() {
    return AspectRatio(
      aspectRatio: 3 / 4,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black12,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.image_outlined, size: 38, color: Colors.black26),
              SizedBox(height: 8),
              Text('还没有照片',
                  style: TextStyle(fontSize: 13, color: Colors.black38)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _scoreChip(int score) {
    final color = score >= 85
        ? Colors.green
        : score >= 70
            ? Colors.orange
            : Colors.red;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        '$score 分',
        style:
            TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _issueTile(Issue issue) {
    final color = switch (issue.level) {
      'high' => Colors.redAccent,
      'low' => Colors.orange,
      _ => Colors.amber.shade800,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text.rich(
              TextSpan(
                style: const TextStyle(
                    fontSize: 13, color: Colors.black87, height: 1.45),
                children: [
                  TextSpan(
                    text: '${issue.title}：',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  TextSpan(text: issue.detail),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _suggestionTile(int index, Suggestion suggestion) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF5F2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 10,
            backgroundColor: const Color(0xFF2E6B5E),
            child: Text(
              '$index',
              style: const TextStyle(fontSize: 11, color: Colors.white),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              suggestion.text,
              style: const TextStyle(fontSize: 13, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }

  Widget _explanationCard(ExplanationCard explanation) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFF2F6F4),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        leading: const Icon(
          Icons.lightbulb_outline,
          size: 20,
          color: Color(0xFF2E6B5E),
        ),
        title: Text(
          explanation.title,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Color(0xFF1E4D43),
          ),
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(
            explanation.summary,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.black54,
              height: 1.4,
            ),
          ),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              explanation.detailContent,
              style: const TextStyle(
                fontSize: 13,
                color: Colors.black87,
                height: 1.55,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _compareCard(CompareResult result) {
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Colors.black12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '对比结果',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              '调整前 ${result.scoreBefore} 分，调整后 ${result.scoreAfter} 分',
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            const SizedBox(height: 8),
            ...result.improvements.map(
              (text) => Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.check_circle,
                        size: 16, color: Colors.green),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(text,
                          style: const TextStyle(fontSize: 13, height: 1.4)),
                    ),
                  ],
                ),
              ),
            ),
            if (result.imageUrl.isNotEmpty) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  '$apiBase${result.imageUrl}',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _errorBox(String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFFDECEA),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.error_outline, size: 18, color: Colors.redAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                  fontSize: 13, color: Colors.redAccent, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

class PhotoWithOverlay extends StatelessWidget {
  const PhotoWithOverlay({super.key, required this.file, this.result});

  final File file;
  final AnalyzeResult? result;

  @override
  Widget build(BuildContext context) {
    final result = this.result;
    final aspect =
        (result == null || result.imageWidth <= 0 || result.imageHeight <= 0)
            ? 3 / 4
            : result.imageWidth / result.imageHeight;

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: AspectRatio(
        aspectRatio: aspect,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.file(file, fit: BoxFit.cover),
            if (result != null) CustomPaint(painter: _OverlayPainter(result)),
          ],
        ),
      ),
    );
  }
}

class _OverlayPainter extends CustomPainter {
  _OverlayPainter(this.result);

  final AnalyzeResult result;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = Colors.white70
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final dx = size.width * i / 3;
      final dy = size.height * i / 3;
      canvas.drawLine(Offset(dx, 0), Offset(dx, size.height), grid);
      canvas.drawLine(Offset(0, dy), Offset(size.width, dy), grid);
    }

    final face = result.face;
    if (face != null) {
      final rect = Rect.fromLTWH(
        face.x * size.width,
        face.y * size.height,
        face.w * size.width,
        face.h * size.height,
      );
      final box = Paint()
        ..color = Colors.amber
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5;
      canvas.drawRect(rect, box);
    }
  }

  @override
  bool shouldRepaint(covariant _OverlayPainter oldDelegate) {
    return oldDelegate.result != result;
  }
}

class AnalyzeResult {
  AnalyzeResult({
    required this.score,
    required this.issues,
    required this.suggestions,
    required this.summary,
    required this.sceneLabel,
    required this.explanation,
    required this.face,
    required this.imageWidth,
    required this.imageHeight,
    required this.imageUrl,
  });

  final int score;
  final List<Issue> issues;
  final List<Suggestion> suggestions;
  final String summary;
  final String sceneLabel;
  final ExplanationCard? explanation;
  final FaceBox? face;
  final int imageWidth;
  final int imageHeight;
  final String imageUrl;

  factory AnalyzeResult.fromJson(Map<String, dynamic> json) {
    final overlay = (json['overlay'] as Map?)?.cast<String, dynamic>() ?? {};
    final faceJson = (overlay['face'] as Map?)?.cast<String, dynamic>();
    return AnalyzeResult(
      score: (json['score'] as num?)?.toInt() ?? 0,
      summary: json['summary'] as String? ?? '',
      sceneLabel:
          json['scene_label'] as String? ?? json['scene'] as String? ?? '',
      explanation: json['explanation'] is Map
          ? ExplanationCard.fromJson(
              (json['explanation'] as Map).cast<String, dynamic>(),
            )
          : null,
      issues: ((json['issues'] as List?) ?? [])
          .whereType<Map>()
          .map((item) => Issue.fromJson(item.cast<String, dynamic>()))
          .toList(),
      suggestions: ((json['suggestions'] as List?) ?? [])
          .whereType<Map>()
          .map((item) => Suggestion.fromJson(item.cast<String, dynamic>()))
          .toList(),
      face: faceJson == null ? null : FaceBox.fromJson(faceJson),
      imageWidth: (overlay['image_width'] as num?)?.toInt() ?? 3,
      imageHeight: (overlay['image_height'] as num?)?.toInt() ?? 4,
      imageUrl: json['image_url'] as String? ?? '',
    );
  }
}

class ExplanationCard {
  ExplanationCard({
    required this.title,
    required this.summary,
    required this.detailContent,
  });

  final String title;
  final String summary;
  final String detailContent;

  factory ExplanationCard.fromJson(Map<String, dynamic> json) {
    return ExplanationCard(
      title: json['title']?.toString() ?? '',
      summary: json['summary']?.toString() ?? '',
      detailContent: json['detail_content']?.toString() ?? '',
    );
  }
}

class Issue {
  Issue({
    required this.code,
    required this.level,
    required this.title,
    required this.detail,
  });

  final String code;
  final String level;
  final String title;
  final String detail;

  factory Issue.fromJson(Map<String, dynamic> json) {
    return Issue(
      code: json['code']?.toString() ?? '',
      level: json['level']?.toString() ?? 'medium',
      title: json['title']?.toString() ?? '',
      detail: json['detail']?.toString() ?? '',
    );
  }
}

class Suggestion {
  Suggestion({required this.action, required this.text});

  final String action;
  final String text;

  factory Suggestion.fromJson(Map<String, dynamic> json) {
    return Suggestion(
      action: json['action']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
    );
  }
}

class FaceBox {
  FaceBox({required this.x, required this.y, required this.w, required this.h});

  final double x;
  final double y;
  final double w;
  final double h;

  factory FaceBox.fromJson(Map<String, dynamic> json) {
    return FaceBox(
      x: (json['x'] as num?)?.toDouble() ?? 0,
      y: (json['y'] as num?)?.toDouble() ?? 0,
      w: (json['w'] as num?)?.toDouble() ?? 0,
      h: (json['h'] as num?)?.toDouble() ?? 0,
    );
  }
}

class CompareResult {
  CompareResult({
    required this.scoreBefore,
    required this.scoreAfter,
    required this.improvements,
    required this.imageUrl,
  });

  final int scoreBefore;
  final int scoreAfter;
  final List<String> improvements;
  final String imageUrl;

  factory CompareResult.fromJson(Map<String, dynamic> json) {
    return CompareResult(
      scoreBefore: (json['score_before'] as num?)?.toInt() ?? 0,
      scoreAfter: (json['score_after'] as num?)?.toInt() ?? 0,
      improvements: ((json['improvements'] as List?) ?? [])
          .map((item) => item.toString())
          .toList(),
      imageUrl: json['image_url'] as String? ?? '',
    );
  }
}

class Api {
  static Future<AnalyzeResult> analyze(File file) async {
    // 离线模式：直接读本地 mock，不发任何网络请求。
    if (kUseLocalMock) {
      final data = await LocalMock.analyze();
      return AnalyzeResult.fromJson(data);
    }

    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$apiBase/api/analyze'),
    );
    request.fields['scene'] = 'portrait';
    request.files.add(await http.MultipartFile.fromPath('file', file.path));
    final data = await _send(request);
    return AnalyzeResult.fromJson(data);
  }

  static Future<CompareResult> compare(File before, File after) async {
    if (kUseLocalMock) {
      final data = await LocalMock.compare();
      return CompareResult.fromJson(data);
    }

    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$apiBase/api/compare'),
    );
    request.files.add(await http.MultipartFile.fromPath('before', before.path));
    request.files.add(await http.MultipartFile.fromPath('after', after.path));
    final data = await _send(request);
    return CompareResult.fromJson(data);
  }

  static Future<Map<String, dynamic>> _send(
      http.MultipartRequest request) async {
    final streamed = await request.send().timeout(const Duration(seconds: 45));
    final response = await http.Response.fromStream(streamed);
    final body = utf8.decode(response.bodyBytes);

    if (response.statusCode != 200) {
      var message = '请求失败（${response.statusCode}）';
      try {
        final data = jsonDecode(body);
        if (data is Map && data['detail'] != null) {
          message = data['detail'].toString();
        }
      } catch (_) {
        // 后端返回的不是 JSON，就用默认提示
      }
      throw Exception(message);
    }

    return jsonDecode(body) as Map<String, dynamic>;
  }
}
