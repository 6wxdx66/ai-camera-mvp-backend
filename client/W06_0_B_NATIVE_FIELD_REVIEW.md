# W06.0 B 侧原生证据字段确认回执

**A 分支** `codex/a-w023-calibration`；**本次实际取得的提交** `35c63a3c06eefc2e1815a0142072e4de1af60e4c`。本次只做只读核对：**未修改 Kotlin、未生成 APK、未做真机复测**。文档基于该提交的 [W05 视觉协议 v1](W05_VISION_CONTRACT_V1.md)、[W06.0 准入说明](W06_0_GUIDANCE_ADMISSION.md) 和 [W06.0A 证据说明](W06_0A_GUIDANCE_EVIDENCE.md)；未伪造真机数据。

## 结论摘要

| 问题 | 结论 | 关键限制 |
| --- | --- | --- |
| 1. frameReceivedAtMs | 是，同一视觉帧的 `elapsedRealtime()` 收帧时间 | 采点在 `VisionRuntime.onImage`，不是 `FrameAnalyzer.analyze` 入口；被准入拒绝的帧没有该事件的 frameId |
| 2. crop+rotation 推导转正宽高 | 可以，与当前 ML Kit 输入 Bitmap 一致 | `uprightCropSizePx` 目前由 A 推导，未作为 v1 字段发布 |
| 3. 17 点真实 inFrameLikelihood | 回调内可取，包含低于 0.5 的点；当前事件未发布 | 只对 ML Kit 返回的非 null PoseLandmark 有值；当前低值点被直接丢弃 |
| 4. Debug 低值点原始坐标 | 可行，但需新增 Debug 诊断字段；当前不能导出 | 缺失点与低值点在当前 v1 都表现为 valid=false；全无效帧连 subjects 都没有 |
| 5. sessionId/geometryId/frameId 同帧绑定 | 可以 | frameId 只给通过单槽位准入的帧；旧几何/旧输入形状结果被丢弃；必须在同一回调采集 |
| 6. 前摄镜像与人体左右 | 模型输入不镜像，左右始终按解剖学；只镜像显示矩阵 | 不要按屏幕左右交换 left/right；A 用原生 toPreviewPx 绘制 |

## 一、逐项确认

### 1. frameReceivedAtMs

**结论：是当前视觉分析帧的 Android `elapsedRealtime()` 收帧时间，但语义是“视觉管线收到 ImageProxy”，不是“CameraX Analyzer 回调入口”。**

- `VisionRuntime.onImage(ImageProxy)` 在 [VisionRuntime.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt) 第 200 行进入；第 203 行取 `receivedAt = SystemClock.elapsedRealtime()`，第 204–207 行读取同一 ImageProxy 的 cropRect 和 rotation。
- 该值在 `PendingFrame.receivedAtMs` 中保存（第 103–113、256–266 行），结果发布时写入 `frameReceivedAtMs`（第 436–444 行）。
- 调用来源是 [FrameAnalyzer.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/FrameAnalyzer.kt) 第 77–80 行；FrameAnalyzer 在入口先取过一次 `now`（第 25 行），但 500 ms 亮度采样后才调用视觉回调。因此 `frameReceivedAtMs` 不包含 CameraX Analyzer 入口前的极短时间差，但对应同一帧、同一 ImageProxy。
- `receivedAt` 在第 208 行 `admission.tryAcquire()` 之前取得；准入失败的帧不分配 frameId、不产生 result，也不会进入证据。
- `capturedAtMs` 仍省略；没有传感器采集时基，不能把 analyzer 到达时间当作采集时间。
- **对 W06 的含义**：同会话内做 `nativeReceiveOffsetMs` 相对差值、与同一 frameId 关联是可行的；若要严格表示 Analyzer 入口时间，需要另加可选 `analysisReceivedAtMs`（由 FrameAnalyzer 传入），不要修改现有 `frameReceivedAtMs` 的含义。

### 2. analysisCropPx 与 rotationDegrees 推导模型输入转正宽高

**结论：可以准确推导；当前模型输入就是“裁切后顺时针转正”的 Bitmap，尺寸规则为 90°/270° 交换宽高。**

- `VisionRuntime.onImage` 从同一个 ImageProxy 保存 `InputShape(image.width, image.height, crop.left, crop.top, crop.right, crop.bottom, image.imageInfo.rotationDegrees)`（第 205–207 行）。
- [VisionRuntime.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt) 第 563–581 行 `uprightCropBitmap` 先按 cropRect 裁切，再用 rotationDegrees 构造 Matrix 旋转；`InputImage.fromBitmap(frame.bitmap, 0)` 在第 400 行使用该 Bitmap，第 111–112 行保存实际 `imageWidth/imageHeight`。
- [VisionGeometry.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionGeometry.kt) 第 65–68 行使用同一规则：`uprightWidth = rotation in {90,270} ? (right-left) : ...`，`uprightHeight` 同理。几何事件中的 `analysisCropPx`、`rotationDegrees`、`space` 均来自这一帧。
- `drainLatest` 第 362–366 行和执行时的 `isCurrent` 第 486–490 行会比较 `inputShape`、preview stamp、geometryId 和递增 frameId；裁剪/旋转/几何已变更的旧帧不会进入当前结果。
- `uprightCropSizePx` 当前**不是 v1 原生字段**，但 A 的 [guidance_evidence_recorder.dart](lib/vision/guidance_evidence_recorder.dart) 第 273–282 行已经按相同公式推导。若 A 希望减少双端推导，可在 Debug 诊断对象中增加可选的 `uprightCropSizePx`；生产 v1 无需改。
- 限制：该结论只覆盖分析 ImageProxy 到 ML Kit 输入的链路，不涉及保存 JPEG 的裁切、EXIF 和拍照矩阵；两者仍是独立链路。

### 3. 17 个关键点的真实 inFrameLikelihood

**结论：ML Kit 回调内可以取得 17 个映射点的原始 inFrameLikelihood，包括低于 0.5 的点；当前生产事件不发布，当前代码只把它用于有效性门槛。**

- [VisionRuntime.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt) 第 540–561 行 `keypoints()` 对 17 个名称逐个 `pose.getPoseLandmark(type)`；第 552 行读取 `landmark.inFrameLikelihood >= 0.5f`。这一行已经能在回调中访问原始值。
- 低于 0.5 的点如果 ML Kit 返回了 PoseLandmark，仍然可以取得 `inFrameLikelihood` 和 `position`；当前代码在第 554–558 行只保存通过门槛的点，低于门槛的值随后被丢弃。
- 没有返回 PoseLandmark（`getPoseLandmark(type) == null`）时，没有该点的 likelihood 和坐标；没有 `pose` 或 `allPoseLandmarks` 为空时，整个结果没有可用的原始点。
- [VisionProtocol.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionProtocol.kt) 第 127–150 行 `poseResult` 只输出 `valid=true` 的 x/y；第 133–134 行将未通过点写为 `valid=false` 且无坐标。通过门槛的 likelihood 也没有进入事件。
- [W05_VISION_CONTRACT_V1.md](W05_VISION_CONTRACT_V1.md) 第 33 行明确：`confidence`/`visibility` 当前原生均省略，内部 `inFrameLikelihood >= 0.5` 只用于点有效性判断。
- `inFrameLikelihood` 是 ML Kit 对“点在画幅内”的点级估计，不是坐标置信度，也不能替代遮挡可见度；不得将 `valid`、`confidence` 或姿态推导框反推为这个值。

### 4. 低于阈值的原始坐标、缺失点与无效点

**结论：回调内可以取得低值点的原始坐标；当前事件无法导出。需要在 Debug 下增加独立诊断字段，建议不要改动生产 v1 keypoint 的 `valid=false` 语义。**

当前 `valid=false` 实际混合了三种情况，A 侧无法区分：

| 情况 | 当前原生表现 | 是否可取原始数据 |
| --- | --- | --- |
| 没有该 PoseLandmark / 无姿态 | 有点对象时为 `valid=false` 且无 x/y；全无有效点时结果为 `ok`、`subjects=[]` | 不可取 likelihood/坐标 |
| 有点但 `inFrameLikelihood < 0.5` | `valid=false` 且无 x/y（若该帧至少有一个有效点，仍保留点对象） | 回调可取真实 likelihood 和原始 position |
| 有点但 position 非有限/为空 | `valid=false` 且无 x/y | likelihood 可能可取；不得伪造坐标 |

- 当前 `poseResult` 第 128–150 行：只要有至少一个有效点就输出 17 个点名；没有有效点则直接 `ok` + 空主体（第 130 行）。所以“全点低于阈值”的帧在现有事件里连 keypoints 数组都没有，不能作为错误资格确认的证据。
- [W06.0A 证据说明](W06_0A_GUIDANCE_EVIDENCE.md) 第 57 行也明确：当前生产 v1 未发布 `inFrameLikelihood`，不能由 `valid`/`confidence`/`visibility`/姿态框代替。
- A 的 [guidance_evidence_recorder.dart](lib/vision/guidance_evidence_recorder.dart) 第 250–298 行当前只从单个 subject 取有效点，导出字段只有 `name/valid/x/y`；第 289–295 行未包含 likelihood 或低值点坐标。

**建议的 Debug 诊断结构（待 A/B 确认，不是当前实现）**：在一帧 `vision.result` 的根对象增加一个仅 Debug/显式开启时才出现的可选 `debug` 对象，17 点独立于点对象，避免破坏 v1 parser 对 `valid=false` 不带 x/y 的约束，也能覆盖全无效/无 subject 帧：

```json
"debug": {
  "points": [
    {"name": "nose", "valid": true, "x": 0.51, "y": 0.22, "inFrameLikelihood": 0.97, "pointState": "valid"},
    {"name": "leftEar", "valid": false, "x": 0.49, "y": 0.26, "inFrameLikelihood": 0.31, "pointState": "belowThreshold"},
    {"name": "rightEar", "valid": false, "inFrameLikelihood": null, "pointState": "missing"}
  ]
}
```

- `x/y` 与生产坐标同为 upright crop 归一化、未镜像空间；只在原始 position 有限时出现，允许超出 [0,1]。`valid=false` 的 Debug 坐标也不用于生产 v1 主体。
- `inFrameLikelihood` 是 ML Kit 原值（0..1）；建议使用这个名称，不要占用已有的 `confidence`/`visibility` 语义。
- `pointState` 建议为 `valid / belowThreshold / missing / invalidPosition`，让“未返回”和“返回但低于门槛”可直接区分；如果双方确认不需要，也可只保留 likelihood + position 的存在性。
- **Debug 开关与生命周期**：候选方案是 Debug 构建或由 A 的 Debug 时间线显式开启；开启时每帧视觉结果附带该对象，A 只保留触发附近的有界快照，不写日志/不自动保存/不上传图像。若只在触发瞬间由 B 临时读，前几帧贡献证据不可得，因此要在触发前也带出数据，或由 B 维护额外有界环形缓冲；当前代码两者都没有。
- **建议**：Debug 模式显式开启、结果根级 `debug`、B 在同一个 ML Kit 回调内构建；A 扩展 parser/evidence recorder/export；生产 v1 事件保持不变。

### 5. 用 sessionId、geometryId、frameId 绑定同一帧

**结论：可以；现有 v1 已经有完整的同帧标识，新证据应放在同一 `vision.result` 发布批次中。**

- `sessionId` 在 [CameraController.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt) 第 292–303 行每次相机绑定生成并传入 `VisionRuntime`；`activeSessionId` 第 105 行可查询。换镜、重绑会进入新 session。
- `frameId` 在 [VisionRuntime.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt) 第 212 行、`admission.tryAcquire()` 之后按视觉接收顺序递增；第 438 行写入 result。允许缺号。
- `geometryId` 由 `ensureGeometry` 第 372–382 行在当前几何签名变化时递增；第 437 行 result 使用 `frame.geometry.geometryId`。
- 第 103–113 行 PendingFrame 同时保存 frameId、frameReceivedAtMs、geometry、previewStamp、inputShape；第 433–444 行用同一对象发布；第 486–490 行 `isCurrent` 同时检查 session、preview stamp、input shape、geometryId 和 frameId 递增。
- **限制**：frameId 只分配给通过单槽位准入的帧；准入忙、输入与当前 shape 不一致、几何变更或旧 session 的帧不会被发布，因此不会出现在证据中。`frameReceivedAtMs` 在准入前取得，但只有被接纳帧才有 frameId。调试证据若需要这些被丢弃帧，必须另加采集路径，当前没有。
- A 用 native `sessionId` 在内存中映射 `sessionAlias`、导出时移除原生 UUID 的做法可行；B 无需在导出文件中提供别名。`sessionAlias + geometryId + frameId` 可作为导出键，`nativeReceiveOffsetMs` 用同一会话首个 `frameReceivedAtMs` 相减，时钟只在原生 elapsedRealtime 内计算。
- **新增字段的绑定要求**：在 `startInference` 完成回调的同一 `frame` 对象上构建 debug，和 `publisher.result` 一次发出；不要另起线程、另发事件或按时间戳二次匹配。

### 6. 前摄镜像与人体自身左右

**结论：模型输入不镜像，关键点始终按人体解剖学左右；前摄只镜像显示预览。**

- [VisionRuntime.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt) 第 563–581 行只裁切和旋转，不镜像；第 400 行将未镜像 Bitmap 交给 ML Kit。
- 第 588–606 行的 17 个映射直接使用 `PoseLandmark.LEFT_EYE`、`LEFT_SHOULDER`、`LEFT_HIP` 等常量；第 540–561 行不交换 left/right。`VisionProtocol.keypointNames` 第 19–29 行也与解剖学名称一致。
- 第 225 行计算 `previewMirrored = lens == "front"`；[VisionGeometry.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionGeometry.kt) 第 76–77 行把镜像放进 `toPreviewPx`。A 的绘制使用该矩阵；`leftShoulder` 仍是人物自身左肩，不能因前摄显示改成屏幕左侧。
- 现有 W05 v1 和 A 的 `VisionKeypoint` 注释也声明名称独立于预览显示方向；坐标空间固定为未镜像的 upright crop。

## 二、已有字段与新增需求

### 已有 v1 字段（可直接复用）

`sessionId`、`geometryId`、`frameId`、`frameReceivedAtMs`、`emittedAtMs`、`analysisSizePx`、`analysisCropPx`、`rotationDegrees`、`space`、`previewMirrored`、`toPreviewPx`、`status`、`subjects[].keypoints[].name/valid/x/y`。

- `uprightCropSizePx`：可由 `analysisCropPx` + `rotationDegrees` 推导；A 已实现。
- `frameReceivedAtMs` 与 `completedAtMs`/`emittedAtMs` 同用 elapsedRealtime；`capturedAtMs` 仍未发布。
- 生产 v1 的 `keypoints` 不发布 likelihood；`confidence`/`visibility` 也不会被 B 用来冒充 likelihood。

### 需要新增（建议仅 Debug）

| 字段 | 位置 | 用途/语义 |
| --- | --- | --- |
| `debug.points[17]` | `vision.result` 根对象，可选 | 17 个映射点的原始诊断数据；全无效帧也可存在 |
| `debug.points[].inFrameLikelihood` | 每点，可选/null | ML Kit 原值 0..1；只有 PoseLandmark 存在时有值 |
| `debug.points[].x/y` | 每点，可选/null | 原始 position 归一化到 upright crop；低值点也可有，允许出界 |
| `debug.points[].pointState` | 每点 | `valid` / `belowThreshold` / `missing` / `invalidPosition` |
| `uprightCropSizePx` | Debug 可选或继续由 A 推导 | 公式已确认；加字段只减少重复推导 |
| `analysisReceivedAtMs` | 仅在需要 Analyzer 入口时间时可选 | 当前 `frameReceivedAtMs` 不是入口时间；需要 FrameAnalyzer 传入的 `now` |

- A 侧需要同步改：`vision_event.dart` 增加诊断字段（可选）、`vision_event_parser.dart` 解析（不能让生产 keypoint 的 valid=false 接受 x/y）、`guidance_evidence_recorder.dart` 从 debug 读取、`vision_diagnostic_export.dart` 与测试；当前 A 的 [W06.0A 证据](W06_0A_GUIDANCE_EVIDENCE.md) 和 [记录器](lib/vision/guidance_evidence_recorder.dart) 还没有这些字段。
- 不建议直接把 below-threshold 的 x/y 塞进生产 `keypoints[].valid=false`：现有 `vision_event_parser.dart` 第 240–254 行会拒绝 valid=false 携带 x/y，且 [W05_VISION_CONTRACT_V1.md](W05_VISION_CONTRACT_V1.md) 第 32 行明确该约束。

## 三、实现限制（需要 A 共同确认）

1. **无法回溯**：C3 的五次误确认没有保留原始 likelihood/坐标；本次不能补出历史证据，只能覆盖后续触发。
2. **无点位则无值**：ML Kit 未返回某个 PoseLandmark 时，不能取得其 likelihood 或坐标；不能用前后帧、整帧置信度或姿态框补造。
3. **不是可见度**：`inFrameLikelihood` 只表示模型对“点在画幅内”的估计，不是遮挡、可见度、坐标可信度或人体检测置信度。
4. **无采集时基**：`capturedAtMs` 仍无法可靠发布；`frameReceivedAtMs` 是视觉分析收帧，不是相机曝光/传感器采集时间。
5. **帧号覆盖范围**：frameId 只覆盖通过准入并发布的视觉帧；被准入拒绝的帧无 frameId/result。若要诊断这些帧，当前没有通道，需要额外调试采集策略。
6. **内存/性能边界**：建议只保留 17 点小数、有限 Debug 帧；不保存图像、不做逐帧文件 I/O、不上传。B 当前没有 Debug 环形缓冲；如果 A 要求触发前更早的帧，需要 B 新增有界 native 缓冲或改为持续 Debug 结果带出。
7. **隐私**：Debug 证据只应保留去隐私点集、几何、时间关联和必要状态；不写日志、不自动存储，导出由用户主动触发。B 不在导出文件中提供原生 UUID。

## 四、代码位置索引（35c63a3）

| 主题 | 位置 |
| --- | --- |
| 视觉收帧时间、frameId、准入 | `client/android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt:200-212` |
| 裁切/转正、模型输入 | `VisionRuntime.kt:563-581`、`:400`；`VisionGeometry.kt:65-68` |
| 17 点映射、inFrameLikelihood 门槛 | `VisionRuntime.kt:540-561`（第 552 行为门槛） |
| 生产点输出、valid=false 无坐标 | `VisionProtocol.kt:127-150` |
| geometryId、旧几何/旧帧保护 | `VisionRuntime.kt:362-382,486-490` |
| sessionId 生成/传入 | `CameraController.kt:292-303`；`CameraController.kt:105` |
| 前摄镜像 | `VisionRuntime.kt:225`；`VisionGeometry.kt:76-77` |
| A 当前证据字段 | `client/lib/vision/guidance_evidence_recorder.dart:250-298` |
| A 当前 keypoint parser | `client/lib/vision/vision_event_parser.dart:240-254` |
| A 当前事件模型 | `client/lib/vision/vision_event.dart:131-196` |
| W06.0A 当前限制 | `client/W06_0A_GUIDANCE_EVIDENCE.md:55-57` |
| W05 v1 字段约束 | `client/W05_VISION_CONTRACT_V1.md:24-33,45-47` |

## 五、对接建议

1. **先定字段，不先改 Kotlin**：确认 Debug 诊断对象放在 result 根级，还是新增独立 Debug 事件；当前建议根级可选 `debug`，与同一 result 保持 frame 绑定，且不破坏 v1 parser。
2. **确认 Debug 开启方式**：A 希望由 Debug 构建固定开启，还是由 Debug 时间线通过命令显式开启；若需要触发前贡献帧，B 必须持续带出（或维护有界环形缓冲）。
3. **确认点状态语义**：缺失、低于门槛、坐标非有限是否需要单独的 `pointState`；若不需要，至少用 `inFrameLikelihood` 和 x/y 是否存在区分。
4. **A 侧接入**：先扩展 keypoint/event/parser/evidence recorder，再在 Debug 时间线验证全无效帧、低值点和缺失点；B 后续按确认的字段实现。生产 v1 的 `valid=false` 无坐标约束不变。
5. **下一步**：A 确认字段与开关后，B 再做 W06 原生实现和最小真机证据回传；本轮不修改 Kotlin，也不声称已有真机样本。

## 参考

- [W05 视觉协议 v1](W05_VISION_CONTRACT_V1.md)
- [W06.0 引导准入](W06_0_GUIDANCE_ADMISSION.md)
- [W06.0A 证据](W06_0A_GUIDANCE_EVIDENCE.md)
- [W06 开发交接](W06_DEVELOPER_HANDOFF.md)
- 本次分支：`codex/a-w023-calibration`，实际提交 `35c63a3c06eefc2e1815a0142072e4de1af60e4c`
