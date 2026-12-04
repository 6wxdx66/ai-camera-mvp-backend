# 端侧模型目录

把通过许可检查的 TFLite 模型放在这里，并在 `pubspec.yaml` 中保留
`assets/models/` 目录。

建议命名：

- `scene_classifier.tflite`：输入 224x224 RGB，输出五类
  `portrait/landscape/food/pet/unknown`
- `pose_landmark.tflite`：输入人体框，输出 17 或 33 个关键点
- `subject_detector.tflite`：主体/人脸框

必须同时记录：

- 模型版本、来源、许可证
- 输入尺寸、归一化方式、输出标签顺序
- 校验值（SHA-256）
- 校准集与验证集结果

没有模型时，Flutter 端的离线 Mock 仍然可以完整演示；原生实时场景识别
会返回 `unknown`，不会伪造置信度。
