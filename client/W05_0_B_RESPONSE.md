# W05.0 B 侧确认回执：原生视觉接口

**分支** `feat/w05-vision`；**原生代码提交** `d9b33840c1bd66b2bf07d703fd28c819372e7cdc`；**基线** `fc000552692a137924f80c7e5e4fc010679b0790`。

本回执按 [W05.0 接口契约草案](W05_0_VISION_CONTRACT_DRAFT.md) 实现 B 侧 Kotlin/CameraX 视觉发布端，并回答 [W05.0 请 B 确认](W05_0_B_CONFIRMATION.md) 的 7 项问题。A 侧 Dart 解析、相机页分派与叠层仍由 A 接入；B 未改 A 的 Dart 解析器。旧 `frame` 事件、滤镜、手动快门、相册链路未删除或改写。

## 当前验证状态（先说明限制）

- 已做：Kotlin 语法树静态检查通过；补充了 7 个纯 JVM 视觉契约测试（几何矩阵、镜像、旋转、非法输入、能力字段）。
- **未做**：当前环境没有 Flutter、Android SDK/Gradle 构建环境、adb 或已连接真机，因此**未编译、未安装 APK、未跑原生单测、未做真机联调、未截图**。不提供伪造的 APK 日志或“真机样例”。
- A 首次构建后请先回传 Gradle/编译结果；若 ML Kit 依赖解析、导入或权限有问题，B 按回传修正。

## 1. 模型与离线

- 模型：**ML Kit Pose Detection 18.0.0**（`com.google.mlkit:pose-detection:18.0.0`，非 accurate 变体）。
- 离线：使用 ML Kit 的 bundled 版本，代码与资源在构建期静态链接，运行时不需要下载模型。官方文档标注约增加 10.1 MB 应用体积，要求 Android API 23+；本应用 minSdk 为 24。
- 模型文件/打包：没有单独的 `.task/.tflite` 资源，也不写 `assets/models/`；模型随 Gradle 依赖打包。版本由 `build.gradle.kts` 固定，升级即改版本号。**独立模型文件 SHA 不适用；AAR 的 SHA-256 待 A 在依赖解析后记录。**
- 授权：按 Google ML Kit / Google APIs 官方条款使用；仓库不引入第三方人体模型文件。上线前请 A 复核最终许可和隐私声明。
- 人体数：**单人**。ML Kit Pose Detection 只返回最显著的一人；能力上报 `maxSubjects=1`、`poses=true`、`tracking=false`。若 A 要求多人（>1），需要换模型，不能把本能力伪装成多人。能力对象额外带 `modelName/modelVersion/offline` 诊断字段，A 解析器按未知字段忽略。
- 关键点：模型原始 33 点，B 只映射契约的 17 个统一名称；其余 16 点不发布。
- 运行时/预处理：CameraX 分析帧先按 `ImageProxy.cropRect` 裁切，再按 `imageInfo.rotationDegrees` 顺时针转正，得到 upright crop Bitmap，再交给 ML Kit；不在 B 侧做额外缩放，ML Kit 内部预处理不跨通道暴露。

## 2. 人体框与关键点

- 框来源：**姿态推导**（`boxSource=poseDerived`），没有独立人体检测器；因此**不提供 `detectionConfidence`**。
- 框规则：17 个映射点中至少 2 个有效点；取有效点最小/最大 x/y，四周留 0.04 归一化边距；宽高必须为正。少于 2 点或无法形成正面积框时省略 `box`/`boxSource`。框允许超出 `[0,1]`，A 裁掉屏外部分。
- 有效点条件：ML Kit 返回该 `PoseLandmark`，`inFrameLikelihood >= 0.5`，且像素坐标有限；映射后按输入 Bitmap 宽高归一化。ML Kit 未上报的点写入 `valid=false` 且不带 x/y；当前实现对 17 个名称都输出条目，未知/未映射名称不输出。
- 无效点：不补造坐标；有任一映射点无效时，结果 `status` 降为 `partial`（仍只带真实有效字段）。
- 名字映射（契约名 ← ML Kit 点）：

| 契约名称 | ML Kit `PoseLandmark` |
| --- | --- |
| nose | NOSE |
| leftEye | LEFT_EYE |
| rightEye | RIGHT_EYE |
| leftEar | LEFT_EAR |
| rightEar | RIGHT_EAR |
| leftShoulder | LEFT_SHOULDER |
| rightShoulder | RIGHT_SHOULDER |
| leftElbow | LEFT_ELBOW |
| rightElbow | RIGHT_ELBOW |
| leftWrist | LEFT_WRIST |
| rightWrist | RIGHT_WRIST |
| leftHip | LEFT_HIP |
| rightHip | RIGHT_HIP |
| leftKnee | LEFT_KNEE |
| rightKnee | RIGHT_KNEE |
| leftAnkle | LEFT_ANKLE |
| rightAnkle | RIGHT_ANKLE |

- 未映射：眼睛内外角、左右嘴角、手指、脚跟、脚趾等；深度/三维坐标不发布。左右为人体解剖学左右，不随前摄镜像交换。

## 3. 置信度语义

| 项目 | 是否提供 | 语义/处理 |
| --- | --- | --- |
| 人体检测置信度 | 否 | ML Kit Pose 不暴露独立人体检测分值；框由姿态点推导，不能编造 `detectionConfidence`。 |
| 单点置信度 | 仅 inFrameLikelihood | ML Kit 提供每点 `inFrameLikelihood`（0..1，点是否在画面内的置信度）；没有坐标位置置信度；当前不把它冒充契约的 `confidence`。 |
| 可见度 | 否 | 不提供 `visibility`；`inFrameLikelihood` 不等于遮挡可见度，未写入该字段。 |
| 遮挡 | 未知 | 不提供 `occlusion`；缺失表示未知。 |
| 跨帧 ID | 否 | ML Kit STREAM_MODE 内部会跟踪最显著的一人，但不暴露稳定 ID；不提供 `trackingId`，能力 `tracking=false`。 |
| 有效点阈值 | 是 | 仅用 `inFrameLikelihood >= 0.5` 和有限性决定 `valid`；已按契约范围 [0,1] 使用，阈值可联调。 |

如果 A 希望把 `inFrameLikelihood` 作为诊断用 `confidence` 或 `visibility` 发布，请先在契约中明确该字段实际语义；B 再按确认结果调整，当前不误标。

## 4. 坐标与几何

- 坐标空间：**unmirrored upright crop normalized**（`space=upright_crop_normalized`）。模型输入就是裁切、转正后的 Bitmap；输出像素除以该 Bitmap 宽高后得到 [0,1] 坐标。前摄不把模型输入镜像，`previewMirrored=true` 只作用于显示矩阵，左右名称保持解剖学左右。
- 几何字段：`analysisSizePx` 是 CameraX 缓冲区尺寸；`analysisCropPx` 是 `ImageProxy.cropRect` 的 `[left,top,right,bottom]`；`rotationDegrees` 是该裁切转正的顺时针角度；`lens`/`aspectRatio` 来自启动配置；`previewSizePx` 是 PreviewView 物理尺寸；`contentRectPx` 当前为 PreviewView 全幅（应用固定 COMPATIBLE / FILL_CENTER，无外部黑边）；`previewMirrored` 前摄为 true。
- 矩阵：`toPreviewPx` 为行优先 3×3。B 用 upright crop 的宽高对 PreviewView 做 FILL_CENTER，再叠加前摄横镜像；.25 等连续坐标的夹具与契约一致。已加纯测试：
  - 后摄 600×800 → 1080×1920：`[1440,0,-180, 0,1920,0, 0,0,1]`，(.25,.5)→(180,960)；
  - 前摄同上：`[-1440,0,1260, 0,1920,0, 0,0,1]`，(.25,.5)→(900,960)；
  - 裁切 100×200 顺时针 90°、View 800×400：`[800,0,0, 0,400,0, 0,0,1]`。
- 失效/重新可用：几何签名由 lens、aspectRatio、analysis 尺寸、crop、rotation、PreviewView 尺寸、镜像和 zoom 共同决定；任一变化 `geometryId` 递增并重发 `vision.geometry`。几何变化时旧在途结果丢弃；旧待处理帧若已不是当前几何也丢弃，避免把旧坐标画到新矩阵。横竖屏、切镜、画幅切换会走现有 CameraX 重绑/新会话；换镜后会发新 sessionId 和 state/geometry。变焦由 CameraController 的 zoomState 进入签名。
- 误差：矩阵按当前 CameraX crop/rotation 和 PreviewView FILL_CENTER 计算；**真机几何误差、前摄六组、三画幅、旋转与变焦尚未验收**。有效预览短边 ≤3% 的目标仍待 A/B 在真机复测；模型误检/关键点误差另记，不能用几何合格替代。

## 5. 事件、ID 与时序

- 通道：沿用 `guangji/camera/events`，新增 `vision.state`、`vision.geometry`、`vision.result`，不重定义旧 `frame`；旧亮度仍按 500 ms 独立上报。
- ID 生成：`sessionId` 在 CameraController 绑定新相机会话时生成，沿用到视觉状态；`geometryId` 在 VisionRuntime 内随几何签名递增；`frameId` 按视觉帧接收顺序递增（允许缺号）；`eventSeq` 每会话统一递增。重订阅时 snapshot 使用新的 eventSeq。
- 时钟：`frameReceivedAtMs` 在分析线程收到视觉帧时取 `elapsedRealtime`；`completedAtMs` 在推理/失败完成时取同一时钟；`emittedAtMs` 在事件发布时取同一时钟；满足接收 ≤ 完成 ≤ 发送。**不提供 `capturedAtMs`**：当前没有核实的传感器时基到 elapsedRealtime 的换算，不拿 analyzer 到达时间冒充采集时间。
- 频率/背压：FrameAnalyzer 每 150 ms 触发一次视觉（约 6.7 次/秒，目标仍可能受模型实际速度限制）；每会话最多一个在途推理和一个可替换的最新待处理样本。替换 pending 时会对被替换帧发 `skipped`（不带 subjects/inferenceMs）；几何已过期的样本直接丢弃。实际热态频率/丢帧未测。
- 空帧/结果：ML Kit 成功但无人 → `status=ok`、`subjects=[]`；有人但部分点无效或无法成框 → `partial`；推理任务失败/预处理失败 → `inferenceFailed` + `error`（`INFERENCE_FAILED` / `PREPROCESS_FAILED`）；客户端初始化失败 → state `initFailed` + `MODEL_INIT_FAILED`。
- 顺序：VisionRuntime 在分析线程复制 Bitmap，后续几何/结果都在主线程串行发布；几何先于同一帧结果。CameraBridge 对主线程事件直接转发，避免重复排队打乱顺序。
- 重新订阅：`CameraBridge.onListen` 调 `CameraController.visionSnapshot()`，发送当前 state 和当前 geometry 快照；若还没有几何（例如首次绑定刚完成）只发 state，待首帧再发 geometry。
- 与 A 解析器的边界：A 的 W05_1A 解析器在非 ok/partial 状态拒绝 subjects（本实现已省略）；completedAtMs≤emittedAtMs、analysisCrop 在 analysisSize 内、box 与 boxSource 成对、valid=false 不带 x/y 等规则本实现均按现有解析器约束输出。A 需把解析/分派接到相机页后才能真正显示。

## 6. 资源与回归

- 预加载：不随应用启动预加载；在相机绑定、sessionId 建立后创建 `PoseDetector`，发送 state loading→ready。若 A 需要在进入取景页前预加载，需另立任务。
- 执行器：CameraX ImageAnalysis 单线程执行 FrameAnalyzer；Bitmap 复制/裁切/旋转在分析线程；ML Kit 推理异步；事件发布、geometry/result 顺序和 PoseDetector 生命周期在主线程。
- ImageProxy：FrameAnalyzer 在 finally 关闭；VisionRuntime 在回调返回前复制成 Bitmap，之后不持有 ImageProxy。Bitmap 由 VisionRuntime 在成功/失败/停止时回收；pending 替换也回收。
- 在途：最多 1 个 ML Kit Task；最多 1 个 pending Bitmap。几何/会话过期、停止或离页时旧结果丢弃；停止时关闭 PoseDetector，迟到任务不发布。
- 停止/离页：CameraController 的 stopInternal、生命周期 onStop、dispose 都会停止 VisionRuntime；state 发 `stopped`，detector close。视觉异常只影响视觉状态，不影响预览、滤镜、手动拍照或相册。
- 回归：旧 `frame`、滤镜/GL 回退、手动快门和相册逻辑未改；CameraBridge 仅调整主线程转发与 onListen snapshot。A 需在真机上核对预览帧率、滤镜 FIFO、快门响应和模型/CPU 占用；这些当前未测。
- 已知限制：单人体；不提供 confidence/visibility/occlusion/trackingId；ML Kit 的 HUD 与滤镜同时占用相机管线时的热态性能未知；AAR 模型体积/哈希待构建记录。

## 7. 对接安排

- 原生分支：`feat/w05-vision`。首个真实数据可联调提交点：`d9b33840c1bd66b2bf07d703fd28c819372e7cdc`（以上代码；文档提交紧随其后）。
- 设备：B 当前环境无 adb/设备，无法先做荣耀 X50i+ 真机样例；请 A 在目标机安装/运行并回传去隐私的 `vision.state/geometry/result` 样例、APK 构建日志和首帧信息。横屏复测已确认通过，前摄六组、三画幅、旋转、变焦仍需补验。
- A 需要接入的部分：把 W05_1A 的 Dart 解析器接到 `CameraBridge.events`，增加会话/几何/状态过滤、视觉叠层（IgnorePointer）、过期清层与旧层隐藏；A 现有相机页尚未消费视觉事件。B 未改 Dart 解析器/相机页。
- 请 A 先确认三点：1) 单人 `maxSubjects=1` 是否满足 W05；2) 不提供 confidence/visibility 且 `tracking=false` 是否接受（如需要，B 可在契约定义后再补字段）；3) ML Kit bundled 模型及条款是否可作为 W05 的最终选型。确认后 B 再按 A 回传补齐真机样例、性能数字和可能的矩阵校正。
- 隐私：模型在设备上运行；B 只上报状态、几何、框/关键点坐标和诊断码，不上传图像、文件、个人资料；错误 detail 已限短、无路径。

## 参考

- A 契约草案：[W05_0_VISION_CONTRACT_DRAFT.md](W05_0_VISION_CONTRACT_DRAFT.md)
- A 确认问题：[W05_0_B_CONFIRMATION.md](W05_0_B_CONFIRMATION.md)
- A 解析器/夹具：[W05_1A_VISION_MODELS.md](W05_1A_VISION_MODELS.md)
- ML Kit Pose Detection 文档：https://developers.google.com/ml-kit/vision/pose-detection/android
