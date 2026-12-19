import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'work_store.dart';

class WorkReviewPage extends StatelessWidget {
  const WorkReviewPage({super.key, required this.work});
  final SavedWork work;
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
    return '$name · $percent · $applied\n当前显示：原片 · $shortId';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('原图回看'),
              if (kDebugMode)
                Text(
                    '${work.metadata?["aspectRatio"] ?? "旧照片"} ${((work.metadata?["captureContext"] as Map?)?["orientation"]) ?? "方向未知"}\n${work.requestId}',
                    style: const TextStyle(fontSize: 10))
            ]),
            actions: [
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
                      data['missingFields'] = fields
                          .where((key) => !data.containsKey(key))
                          .toList();
                      await Clipboard.setData(ClipboardData(
                          text: const JsonEncoder.withIndent('  ')
                              .convert(data)));
                      if (context.mounted)
                        ScaffoldMessenger.of(context)
                            .showSnackBar(const SnackBar(content: Text('已复制')));
                    })
            ]),
        body: Column(children: [
          if (kDebugMode)
            Padding(
                padding: const EdgeInsets.all(8),
                child: Text(_filterSummary,
                    key: const ValueKey('photo-filter-summary'),
                    textAlign: TextAlign.center)),
          Expanded(
              child: Center(
                  child: InteractiveViewer(
                      child: Image.file(
            File(work.path),
            errorBuilder: (_, __, ___) => const Text('原图无法打开'),
          )))),
        ]),
      );
}
