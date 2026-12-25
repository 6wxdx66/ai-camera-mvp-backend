# W05.1-B1 原生人体姿态集成

## 来源和边界

A 分支为 `codex/a-w023-calibration`，开始时工作区及暂存区干净。A HEAD 与双方实际共同祖先均为 `fc000552692a137924f80c7e5e4fc010679b0790`。

B 分支 `feat/w05-vision` 的原生代码为 `d9b33840c1bd66b2bf07d703fd28c819372e7cdc`，随后补交回执的 `2741228f81db9f7333e1165ca8b8147d79d0ca8e` 是本轮核实的远程分支末端。从已启用且可连通的 Windows 代理获取该分支，核对两笔提交的完整差异后，用 `git apply --check` 预检再将增量应用到 A 工作区。HEAD 和暂存区保持原样。本地文字及 Word 回执用于交叉核查，仓库中的 Word 采用 B 分支已提交版本。

B 的 10 个路径涉及 Gradle、相机桥接和分析、视觉模型与测试、两份回执。A 的 Dart 解析器、相机页、拍摄及作品业务层没有文件改动。共用相机会话和分析执行器已运行回归单测，滤镜及作品主流程的真机表现由 B 在本包上补验。

## 依赖和打包证据

B 在 Gradle 声明 `com.google.mlkit:pose-detection:18.0.0`。经同一代理访问 Google Maven，`18.0.0` 官方 POM 返回 HTTP 404，`18.0.0-beta5` 返回 HTTP 200。官方版本索引仅列出后者。Gradle `dependencyInsight` 和 `debugRuntimeClasspath` 实际解析到官方基础版 `18.0.0-beta5`。能力状态里的 `modelVersion` 也使用该版本。基础版模型为 bundled，要求 API 23 起，当前 APK 为 minSdk 24、compile/targetSdk 36，已有 CameraX 1.4.1。依赖、Java 17、Flutter、SDK 与缓存沿用 D 盘路径。联网代理仅用于本轮进程。 [官方 Android 文档](https://developers.google.com/ml-kit/vision/pose-detection/android) · [官方 Maven 版本索引](https://dl.google.com/dl/android/maven2/com/google/mlkit/pose-detection/maven-metadata.xml)

| `debugRuntimeClasspath` 中的组件 | 缓存 AAR SHA-256 |
| --- | --- |
| `com.google.mlkit:pose-detection:18.0.0-beta5` | `976ff6f893eedbfa4d33cd86e7c4612c173f2c2fb9c62b3c5c28cac424803029` |
| `com.google.mlkit:pose-detection-common:18.0.0-beta5` | `6120f222f3fb2424a5d79a7184195ddb0fec6529caebd2b06069e91b3350c7b5` |
| `com.google.mlkit:acceleration:16.0.0-beta2` | `a3ec31706c4c6c25fc45dba69df3449884296b7fc84c348085eb3c135e1b86a6` |
| `com.google.mlkit:mediapipe-internal:17.0.0-beta10` | `88bf3602a302b860b675d00dd4cd52a4f9d0c0fa3709ca87baa5c167be811c1b` |

其他实际解析项包括 ML Kit `common:18.11.0`、`vision-common:17.3.0`、`vision-interfaces:16.3.0`，Play Services `base:18.5.0`、`basement:18.4.0`、`tasks:18.2.0`，ODML `image:1.0.0-beta1`，以及 DataTransport、Firebase components 和 encoders。`mediapipe-internal` 是官方 ML Kit 的传递运行库。完整版本见 [依赖树](calibration/builds/w051-b1-runtime-classpath.log) 和 [版本解析日志](calibration/builds/w051-b1-deps.log)。

APK 中 `assets/mlkit_pose/` 的 `pose_landmark_detector_lite_f16_inf.tflite`（2,813,968 字节）和 `pose_person_detector_f16.tflite`（2,962,288 字节）均有 TFLite 文件标记，字节与 Gradle 下载的官方 AAR 完全一致。`pose_tracking_graph.binarypb` 等图资源和 GPU 兼容表也通过字节校验，并确认三个 ABI 均包含 ML Kit 传递运行库 `libxeno_native.so`。包内同时核对了原色缩略图、滤镜目录及胶片、CCD、拍立得的三份 17³ LUT 和缩略图。模型随包提供，荣耀手机的飞行模式首次推理仍需实测。 [资源检查](calibration/builds/w051-b1-assets.log)

## 实现核查与修复

- `VisionRuntime` 使用基础 Pose Detection 的 `STREAM_MODE`，每个结果最多一个主体。33 个模型点映射为固定的 17 个发布名称，前摄也保持人体解剖学左右名称。`inFrameLikelihood ≥ 0.5` 及坐标有限性只用于判定点是否有效。位置置信度、检测置信度、可见度、遮挡信息和跨帧跟踪 ID 保留未知。
- 0 个有效点发 `ok` 和空 `subjects`。1 个有效点发 `partial`，有一个主体且省略框。至少 2 个有效点用各轴极值加 0.04 归一化边距形成 `poseDerived` 框。17 点全有效且均在画面内时才报告带主体的 `ok`，其余为 `partial`。框只能反映已见关键点的覆盖范围，尤其近景、遮挡或两点距离很小时，无法代表完整人体边界。
- B 的 analyzer 回调原先读取控制器中的可变运行时，重绑时旧帧可能进入新会话。现在每个 analyzer 在绑定成功后捕获自己的运行时。视图布局、attach 和该相机的 zoom LiveData 在主线程更新不可变几何快照，分析线程读取快照。发布结果时还核对该快照、几何版本和已发帧号。旧会话或过时几何的结果直接失效。
- 原先每份预处理 Bitmap 各自排队到主线程，主线程变忙时可积压。现在分析线程一次只留一个可替换的最新等待 Bitmap，主线程合并 drain 通知，每个运行时最多一个 ML Kit 任务。替换或停止时释放待处理 Bitmap，成功、失败或取消时由完成回调释放在途 Bitmap；停止时先取消视图和变焦观察，推理在途时由完成回调接手关闭 detector。旧会话迟到只清理，不发结果。若 SDK 任务一直未完成，其输入与客户端仍由旧任务持有；快速切镜时旧任务与新会话可短暂重叠，需真机观察。
- 只接受默认 CameraX YUV 分析格式，使用 CameraX 1.4.1 `ImageProxy.toBitmap()` 处理 planes 的 stride；核对缓冲区大小和有效裁切，再裁切及旋转，转换中间 Bitmap 在替换或异常时释放。大图准备在分析线程，模型推理由 ML Kit 异步执行。`FrameAnalyzer` 的 `finally` 是 `ImageProxy` 唯一关闭点，正常与异常均走该路径。每 150 ms 最多尝试一次视觉取样，每 500 ms 左右单独发送原有亮度和亮度极差。视觉预处理失败发生在当帧亮度计算后；原手动拍照、预览和滤镜恢复仍走既有通路。视觉和 GL 工作者没有新增同步等待，实际 CPU、首帧耗时和热态竞争待设备测量。 [CameraX ImageProxy API](https://developer.android.com/reference/androidx/camera/core/ImageProxy#toBitmap())
- `ready` 表示客户端初始化成功，首次真实推理由首个成功结果证明。修正桥接 `Runnable` 及 Kotlin 非空调用，保持既有滤镜事件投递路径。订阅时先交付已有滤镜恢复事件，再发送当前 `vision.state` 和已建立的 `vision.geometry` 快照，按会话发放新的 `eventSeq`。

## 事件和坐标

保持原 `guangji/camera/events`。视觉使用 v1 `vision.state`、`vision.geometry`、`vision.result`，沿用 `sessionId`、每会话 `eventSeq`、`geometryId` 和 `frameId`。接收、完成、发布时间均使用 `elapsedRealtime`。`capturedAtMs` 可选，本端省略；`inferenceMs` 含任务提交到完成回调开始之间的时间，不代表精确 GPU 执行时间。

| 核对项 | 原生实际行为与 Dart 兼容性 |
| --- | --- |
| `keypointNames` | `ready` 能力内为非空的 17 名称数组，符合现有 Dart 解析。加载和停止状态不带能力。 |
| `partial` | 至少有一个含有效点的主体。A 草案解析器目前也接受空数组，这是待 B2 收紧的语义差异。 |
| `inferenceMs` | `ok` 与 `partial` 均返回非负有限值，符合现有 Dart 解析。 |
| `skipped` | 契约与两端测试保留该状态，省略 `subjects` 和 `inferenceMs`。本版本用 `frameId` 的间隔表示被替换的待处理帧，避免更晚的跳过事件使仍可用的在途结果失效。这与 B 回执中逐帧发送 `skipped` 的描述有差异。 |
| `inferenceFailed` | 带 `error`，且不带主体。失败可由 `PREPROCESS_FAILED` 或 `INFERENCE_FAILED` 区分。预处理失败不填推理耗时。 |
| 点与框可选项 | 无效点省略 x/y；有框才带 `boxSource`。置信、遮挡、跟踪字段缺失时 Dart 接受。能力里的 `modelName`、`modelVersion`、`offline` 属诊断字段，现有 Dart 解析器忽略。 |
| Kotlin 实际出线验证 | JVM 调用实际 `VisionEventPublisher` 生成确定性 JSON 并校验固定夹具，现有 Dart 解析器读入 7 条样例。夹具覆盖 ready、geometry、无人、单点、双点、skipped、inferenceFailed，仅供测试。 |

`analysisCropPx` 是 `ImageProxy.cropRect` 在分析缓冲区中的 LTRB 像素矩形。点是未镜像、裁切转正后的 `upright_crop_normalized`，矩阵按行存储、乘列向量，映射到 PreviewView 本地物理像素。原生用共同 ViewPort、帧上的旋转、实际视图宽高及 FILL_CENTER 计算。当前 `contentRectPx` 按全视图处理，前摄镜像只在矩阵施加一次，当前镜像约定需设备确认。布局、zoomRatio、裁切、旋转或相机重绑会更新几何或会话。变焦值进入签名，无法仅凭此在电脑端证明该快照与每个传感器帧完全同步。

| 600×800 转正裁切 → 1080×1920 PreviewView | 行优先矩阵 | `(0.25, 0.5)` 的期望和单测结果 |
| --- | --- | --- |
| 后摄 | `[1440,0,-180, 0,1920,0, 0,0,1]` | `(180,960)` |
| 前摄 | `[-1440,0,1260, 0,1920,0, 0,0,1]` | `(900,960)` |

## 文件清单

- 依赖和相机接入：`android/app/build.gradle.kts`、`camera/CameraBridge.kt`、`camera/CameraController.kt`、`camera/FrameAnalyzer.kt`。
- Kotlin 视觉：`vision/VisionGeometry.kt`、`vision/VisionProtocol.kt`、`vision/VisionRuntime.kt`。它们与相机类均在 `android/app/src/main/kotlin/com/guangji/photoguide/`。
- 契约验证：`android/app/src/test/kotlin/com/guangji/photoguide/vision/VisionContractTest.kt`、同目录的 `VisionWireFixtureTest.kt`、`test/fixtures/w05_b1_native_events.json`、`test/native_vision_protocol_test.dart`。
- 交接：`W05_0_B_RESPONSE.md`、仓库根目录下 `docs/W05_0_视觉接口确认回执_A.docx`、本报告、`HANDOFF_A.md`。

## 电脑端结果和交付

| 检查 | 实际结果 |
| --- | --- |
| `flutter pub get` | 成功。 [日志](calibration/builds/w051-b1-pub.log) |
| `flutter analyze` | 无问题。 [日志](calibration/builds/w051-b1-analyze.log) |
| `flutter test` | 142/142，通过。含现有 141 项与跨端夹具测试。 [日志](calibration/builds/w051-b1-flutter-test.log) |
| `gradlew.bat :app:testDebugUnitTest` | 73/73，通过，0 跳过。B 的 `VisionContractTest` 7/7，另加 2 项发布与有效点语义测试，原有 64 项保留。Gradle 仍提示旧特性在 Gradle 10 的兼容性。 [日志](calibration/builds/w051-b1-native.log) · [JUnit 统计](calibration/builds/w051-b1-native-counts.log) |
| `flutter build apk --debug` | 成功，独立包 `calibration/builds/w051-b1-debug.apk`。 [构建日志](calibration/builds/w051-b1-build.log) |
| `aapt`、`apksigner` | `com.guangji.photoguide`，`versionName=0.1.0`，`versionCode=1`。Android Debug v2 签名通过，与第四周包证书相同，证书 SHA-256 `2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1`。 [检查日志](calibration/builds/w051-b1-signature.log) |

APK 为 **229,954,135 字节**，比第四周包 191,053,753 字节增加 38,900,382 字节。该差额是两个含多个 ABI 的 debug APK 的实测总体差额。第四周包摘要仍与交付记录一致。

新包 SHA-256 为 `4FCA95EEDB2441040EADB368C733AFEEA91B8C067221CA22432838E5131EC655`。

## 给 B 的真机复测

1. 在荣耀 X50i+ 上用同签名 APK 更新安装，保留已有作品。飞行模式首次启动，在无人、单人及部分遮挡下采集去隐私的 `state`、`geometry` 和首个成功 `result`。可在 Android Studio 调试器的 `VisionRuntime.startInference` 完成回调或桥接处检查原生事件。本包的 Flutter 页面尚未消费视觉事件或绘制引导框。请分别回传 `ready` 到首个成功推理的耗时、持续推理频率和任何初始化或 YUV 转换错误码。
2. 切前后摄、三画幅、横竖屏和不同变焦，用标尺核对方向、前摄镜像、解剖学左右、有效区域及旧几何失效。误差仍以预览有效区域短边的 3% 为专项目标，单独记录模型定位偏差与几何误差。
3. 连续切镜、前后台、旋转和相册返回，观察旧 `sessionId` 是否停止发布，反复操作后检查内存和发热。带实时滤镜连续拍摄、回看、导出，关注预览首帧和快门响应。若存在稳定复现，请提供机型、画幅、镜头、变焦、会话和相应事件，便于定位。
4. B2 请双方确认单人和缺失置信字段、非空 `partial` 的解析规则、帧缺号表示丢弃、重订阅和几何筛选。若 B 的设备数据指出 FILL_CENTER/前摄假设与真实 PreviewView 有偏差，由 B 补实测变换或修正映射。电脑端编译及协议验证已具备开展 B2 的条件，真实推理、三画幅和坐标精度尚待真机。
