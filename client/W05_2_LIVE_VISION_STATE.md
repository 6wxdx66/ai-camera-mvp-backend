# W05.2 取景页实时视觉状态

基线为 `codex/a-w023-calibration` 的 `24b3f782db2cd170025e02e9a6b567c955cf56e7`，初始工作区干净。沿用 [视觉协议 v1](W05_VISION_CONTRACT_V1.md)、ML Kit Pose Detection 基础版 `18.0.0-beta5` 及 B1 模型资产。生产取景页本轮开始消费真实事件，诊断面板只在 Debug 构建显示入口。

## 事件与资源管理

- `camera_preview_page.dart` 在调用 `start` 前启动原有 `guangji/camera/events` 的单一订阅。视觉事件走 `vision_event_parser.dart`，原亮度 `frame`、预览恢复和滤镜回退走原通路。错格式、未知版本、原生通道错误均不会触发相机重启或限制快门。
- `vision_session_controller.dart` 对启动、镜头切换和原生恢复进行握手，在确认相机能力中的 `sessionId` 前暂存最多 64 条已解析消息，并保留本地接收时间。订阅仍支持 Kotlin `onListen` 当前状态和几何快照；确认后只采纳正确会话，并排除重复或逆序 `eventSeq`、旧 `geometryId` 与旧 `frameId`。几何版本变更清理当前结果，快照同一几何并不会清除当前结果。`skipped` 有独立状态，不推进有效推理帧水位或续期。
- 切镜、变更画幅、旋转、相册或照片分析、进入后台会立即清除相关视觉状态，并沿用相机原有停止和重绑。前后台和原地重绑保留页面的一个订阅，后台直接忽略消息。次级页面释放订阅以兼容该页面再次打开相机，退出取景页也释放订阅及计时器。
- 变焦开始隐藏当前结果。原生 `CameraController.setControls` 在调用 CameraX 变焦前记录已发布几何的水位，双边用现有控制回执中的 `visionGeometryFloor` 与 `visionZoomChanged` 来排除已在途的旧几何及识别同值操作。两字段仅增加在既有变焦方法的回执，视觉 v1、CameraX 绑定、模型与滤镜管线沿用原实现。真实设备的 zoomState 和传感器帧同步精度仍由后续设备标定测定。

## 有效期及统计

`ready` 只表示模型客户端已初始化。收到 `ok` / `partial` 才证明完成真实成功推理，其中 `ok` + 空主体显示「分析成功，无人」，有效主体和关键点数来自实际结果。明确无人或推理失败立即清旧结果。结果总有效期初值 450 ms，约为原生 150 ms 目标取样间隔的三倍。用原生 `emittedAtMs - frameReceivedAtMs` 扣除已知原生耗时，再扣除已知 Dart 握手等待，剩余时间由可测试的计时器到期清理。Dart 使用单调 `Stopwatch` 记录收包，不和 Android 单调时钟直接相减；精确通道排队、采集时间及真实预览 FPS 目前未知。

耗时来自成功结果的 `inferenceMs`。最近 3 秒、最多 40 个成功结果用于均值及实际 Flutter 接收频率，按窗口首尾接收时间算 Hz。接收频率和 CameraX 目标间隔、取景刷新率及 GPU 执行时间是独立指标。模型首次成功时间、最近有效帧号、畸形、版本不支持、过期/顺序及原生明确失败分开记录。帧号缺口不会增加推理失败数。

## 诊断操作和内容

点击快门页左上角闪光灯旁的脉搏图标「AI视觉诊断」。面板位于现有控件之间，可滚动，从右上角 × 或再次点击图标关闭。只有面板监听高频视觉数据，取景 AndroidView、快门及各控制不会随视觉数据重建。关闭面板后不留手势层或面板刷新计时器。

「复制视觉诊断」生成单份可解析 JSON。包含版本/构建阶段、镜头/画幅、会话、状态和能力、当前几何及匹配结果、推导框和有效点、首次成功的时间、耗时及接收频率、计数与时基。没有当前有效结果时为 `null`，首次成功字段只保留时间和编号。只从解析后的字段构造 JSON，省略错误详情、原始事件、图像、照片路径和设备标识。校准坐标复制及拍摄 metadata 仍走原入口，视觉诊断只写剪贴板。

手机验收见 [给 B 的设备清单](W05_2_B_DEVICE_CHECK.md)。本阶段验证视觉接收、状态和诊断；设备推理结果、热态性能，以及需要人体绘制之后才能实际核对的坐标误差待后续回传。

## 电脑端验证与交付

| 命令或检查 | 实际结果 |
| --- | --- |
| `flutter pub get` | 成功。 [日志](calibration/builds/w052-pub.log) |
| `flutter analyze` | 无问题。 [日志](calibration/builds/w052-analyze.log) |
| `flutter test` | 全量 154/154，通过。5 项新增状态测试和 2 项新增相机组件测试。 [全量日志](calibration/builds/w052-test.log) · [专项日志](calibration/builds/w052-focused.log) |
| `gradlew.bat :app:testDebugUnitTest` | 73/73，通过，零失败和跳过。Gradle 提示现有弃用事项。 [日志](calibration/builds/w052-native.log) |
| `flutter build apk --debug` | 成功。此包附 `--dart-define=APP_VERSION=0.1.0+1` 供诊断。 [构建日志](calibration/builds/w052-build.log) |
| `aapt`、`apksigner` | `com.guangji.photoguide`，`versionName=0.1.0`，`versionCode=1`。Android Debug v2 签名通过，与 B1 同一证书。 [签名日志](calibration/builds/w052-signature.log) |
| 包内资源 | 两个 TFLite 与 B1 和官方 AAR 逐字节一致；四种滤镜缩略图、三种正式 LUT 及目录验证通过。 [资源日志](calibration/builds/w052-assets.log) |

测例覆盖启动回执前事件、模型状态、首次无人、有人、部分点、离场、失败恢复、定时过期、旧绑定和旧几何、帧缺号、跳帧、快照、变焦回执水位、镜头切换、滤镜恢复、同一订阅和 AndroidView 不重复创建。现有回归覆盖画幅旋转、前后台及相册返回、拍照保存和滤镜行为。视觉平台消息均由测试替身或现有 Kotlin 契约夹具提供，首次真实推理和真实检测结果由 B 在手机确认。

安装包 [w052-debug.apk](calibration/builds/w052-debug.apk) 为 257,533,111 字节，SHA-256 `12C0ECAB9C8D922CA7ED7F300D7F3F9C84DB5D10E113CA3F999B202BD4F5731B`。B1 原包摘要保持一致。相对 B1，APK 增加约 27.6 MB，ZIP 项压缩尺寸总和只增加 46,348 字节，主要差额来自 ZIP 项之间的空区。未覆盖 B1 安装包。
