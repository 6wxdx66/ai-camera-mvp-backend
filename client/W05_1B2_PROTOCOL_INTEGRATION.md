# W05.1-B2 跨端协议定版

在 A 分支 `codex/a-w023-calibration`、基线 `fc000552692a137924f80c7e5e4fc010679b0790` 上保留 B1 的 15 项工作区变更。B 来源及选择性应用见 [B1 报告](W05_1B1_NATIVE_INTEGRATION.md)。B2 的运行逻辑变更限于独立 Dart 协议解析器，未更改 B1 原生运行行为、CameraX、模型依赖或生产相机页面。正式接口见 [视觉事件协议 v1](W05_VISION_CONTRACT_V1.md)。

## 改动和覆盖

- `lib/vision/vision_event_parser.dart` 将 `partial` 收紧为至少一个有有效点或独立 `detector` 框的主体。`poseDerived` 框没有点时无法作为证据。保留 `ok` 空主体及通用多人解析。`keypointNames` 的既有数组校验维持，空数组通过，`null` 拒绝。成功结果依旧强制非负有限 `inferenceMs`。
- 14 条早期草案夹具均兼容，原文件未改。`VisionWireFixtureTest.kt` 将 B1 的实际 Kotlin publisher 夹具从 7 条增至 19 条，保留原 7 条，追加停止、加载、后摄、完整单人、几何代次、序号快照和初始化失败。`test/native_vision_protocol_test.dart` 读取同一文件，验证两个方向的矩阵、17 点、诊断字段缺失兼容、带/不带耗时的失败、无人、部分结果、`skipped` 和合法帧号缺号。快照样例验证结构和发放序号，实际重新订阅时的相机行为待真机。
- `test/vision_event_parser_test.dart` 补空/无效姿态 `partial`、预留独立框、能力空数组/null、成功缺耗时、负值/NaN/Infinity、无效点带坐标。既有用例继续覆盖未知版本、旧相机事件、非法几何、时序边界与 `StandardMessageCodec`。跨端测试用于验证出线数据，可选字段缺失保持未知。没有发现 B1 实际出线数据存在新增阻塞性不兼容。

## W05.2 接入准备

目前 `lib/native/camera_bridge.dart` 提供共享 EventChannel，`lib/camera/camera_preview_page.dart` 在相机启动后订阅，原回调处理 `previewRecovering`、`previewRecovered`、`filterPreviewUnavailable`。后续复用这一份订阅，在现有恢复分支归位后分派 `vision.*` 给独立状态管理。使用启动返回的能力 `sessionId`、页面代次及恢复事件确认当前会话，重订阅接收原生 state/geometry 快照。切镜、画幅、旋转、离页或进入后台立即清理旧显示。变焦开始时清除旧结果，等待原生新 `geometryId`，只展示与当前会话和几何匹配的结果。若变焦归于原值且没有新几何，依据后续实机行为确认恢复规则。

分开记录每会话 `eventSeq`、每个有效几何的最后 `frameId`，丢弃重复、过期及乱序结果。帧号缺号单独统计。用 Dart 侧单调接收时间计算滚动实收频率，并单独展示原生 `inferenceMs` 和端到端诊断。`ready`、首次成功推理和检测到有效人体分别记录。无人、错误、停止或超时应清理图层，`skipped` 不延长旧结果有效期。切回前台等新会话结果。

后续默认隐藏的 debug 面板可显示模型状态、是否收到首次成功结果、主体及有效点数量、推理耗时及实收频率、镜头/画幅/镜像、`sessionId`/`geometryId`/`frameId` 和最近错误码。复制脱敏 JSON 时保留协议数字和错误码，省略图像、文件路径和个人信息。本轮仅在文档中记录，尚无生产视觉订阅、诊断面板和引导叠层。

B 后续需提供同设备的原生首次真实推理事件、三画幅和前摄镜像的标定记录、短边误差及性能样例。若实际裁切与 FILL_CENTER 推算有差异，先回传真实 PreviewView 变换、尺寸和会话样本，再一起确认调整。W05.2 可从跨端定版协议开始，设备效果与 ≤3% 指标仍待专项验收。

## 电脑端验证

`flutter pub get` 获取成功，`flutter analyze` 无问题，`flutter test` 全量 147/147。`gradlew.bat :app:testDebugUnitTest` 全量 73/73，零失败、零跳过，B 的 7 项及实际 Kotlin 夹具一致性测试均通过。Gradle 仍报告既有弃用警告。日志在 `calibration/builds/w051-b2-*.log`。

本轮仅改独立解析逻辑、测试和交接，无需重新打包。保留 `calibration/builds/w051-b1-debug.apk`，本轮实测 SHA-256 `4FCA95EEDB2441040EADB368C733AFEEA91B8C067221CA22432838E5131EC655`，与原交付一致。
