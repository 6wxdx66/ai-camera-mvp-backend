# Domain 约定

这一层放客户端与原生层共享的业务字段和规则 ID，避免 UI 里散落字符串。

## 场景

`portrait` / `landscape` / `food` / `pet` / `unknown`

## 构图规则

- `portrait_third_left`
- `portrait_third_right`
- `landscape_horizon_low`
- `food_center`

配置在 `assets/rules/composition_rules.json`。

## 历史评分实验

V12 已取消产品打分。以下公式保留用于理解已弃用的原生实验及历史单测。

```text
P = max(0, 1 - d / 0.35)
M = min(最小边距 / 0.05, 1)
H = max(0, 1 - |横滚角| / 12°)
score = round(100 × (0.60P + 0.25M + 0.15H))
```

缺必要主体时 score 为 null，不返回 0 分。

## 滤镜

滤镜 ID 与 `assets/filters/filters.json`、
`lib/local_mock.dart`、后端 `recommended_filters` 保持一致。

## 原生事件

Flutter 通过 `lib/native/camera_bridge.dart` 接 CameraX；
规则计算以 Kotlin `vision/` 为 source of truth。
