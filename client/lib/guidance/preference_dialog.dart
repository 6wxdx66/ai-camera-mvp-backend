import 'package:flutter/material.dart';

import 'guidance_models.dart';

/// 拍后 1 轮偏好对话。
///
/// MVP 不做开放式 LLM 聊天，只问两个可执行的问题：
/// 半身/全身、居中/留白。答案存本地，下次重排方案。
Future<PreferenceProfile?> showPreferenceDialog(
  BuildContext context,
  PreferenceProfile current, {
  String? reason,
}) {
  var body = current.body;
  var framing = current.framing;
  var askAfterCapture = current.askAfterCapture;

  return showDialog<PreferenceProfile>(
    context: context,
    barrierDismissible: false,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text('下次想怎么拍？'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (reason != null && reason.isNotEmpty) ...[
                    Text(
                      reason,
                      style: const TextStyle(fontSize: 12, color: Colors.black54),
                    ),
                    const SizedBox(height: 12),
                  ],
                  const Text(
                    '这张不满意没关系。告诉我下次更想要哪种，我会把方案排在前面。',
                    style: TextStyle(fontSize: 13, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  const Text('1. 人物大小', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('半身特写'),
                        selected: body == BodyPreference.halfBody,
                        onSelected: (_) => setState(() => body = BodyPreference.halfBody),
                      ),
                      ChoiceChip(
                        label: const Text('保留环境的全身'),
                        selected: body == BodyPreference.fullBody,
                        onSelected: (_) => setState(() => body = BodyPreference.fullBody),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text('2. 人物位置', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('居中稳一点'),
                        selected: framing == FramingPreference.centered,
                        onSelected: (_) => setState(() => framing = FramingPreference.centered),
                      ),
                      ChoiceChip(
                        label: const Text('侧一点留白'),
                        selected: framing == FramingPreference.negativeSpace,
                        onSelected: (_) => setState(() => framing = FramingPreference.negativeSpace),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: askAfterCapture,
                    onChanged: (value) => setState(() => askAfterCapture = value),
                    title: const Text('每次拍完都问一下', style: TextStyle(fontSize: 13)),
                    subtitle: const Text('不想被打扰可以关掉', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('跳过'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.pop(
                    context,
                    PreferenceProfile(
                      body: body,
                      framing: framing,
                      askAfterCapture: askAfterCapture,
                    ),
                  );
                },
                child: const Text('记住偏好'),
              ),
            ],
          );
        },
      );
    },
  );
}
