# W05 视觉事件协议 v1

本文件是 W05.1-B2 定版接口。[W05.0 草案](W05_0_VISION_CONTRACT_DRAFT.md)和 [B 原始回执](W05_0_B_RESPONSE.md)保留历史。当前运行端使用 APK 内置的 ML Kit Pose Detection 基础版 `18.0.0-beta5`、`STREAM_MODE`，单人 `maxSubjects=1`，33 个模型点映射到 17 个契约名称，`tracking=false`。主体列表和通用 Dart 模型支持多人。来源及打包证据见 [B1 接入报告](W05_1B1_NATIVE_INTEGRATION.md)。

## 通道和字段

复用 `guangji/camera/events`。视觉事件由 `type` 精确分派，原 `frame`、预览恢复及滤镜回退继续走已有业务。下表「必填」均拒绝缺失和 `null`，可选字段省略或为 `null` 时按未知处理。字符串非空，除特别说明外，整数非负，数值须有限。

| 消息 | 字段 | 类型、条件和语义 |
| --- | --- | --- |
| 全部视觉 | `type` | 必填字符串，`vision.state`、`vision.geometry` 或 `vision.result` |
| 全部视觉 | `version`、`sessionId` | 必填整数 `1`、非空字符串。重绑可生成新会话 |
| 全部视觉 | `eventSeq`、`emittedAtMs` | 必填整数。序号按会话随发布递增，从 1 开始。时间为原生 `elapsedRealtime` 毫秒 |
| state | `state` | 必填枚举 `loading`、`ready`、`initFailed`、`stopped`；v1 同时保留 `uninitialized`、`unsupported`，当前运行端不发后二者。`ready` 表示客户端创建成功 |
| state | `capabilities`、`error` | 对象。`ready` 必带能力，`initFailed` 必带错误，其他状态按真实信息选填 |
| capabilities | `maxSubjects`、`poses`、`tracking` | 必填整数 ≥1、布尔值、布尔值 |
| capabilities | `keypointNames`、`boxSources` | 必填数组，可为空。前者为名称字符串，后者为 `poseDerived` / `detector` 枚举。原生还附带 `modelName`、`modelVersion`、`offline` 诊断扩展，当前 Dart 忽略 |
| geometry、result | `geometryId` | 必填整数，当前原生从 1 开始。只在同一会话内关联 |
| geometry | `lens`、`aspectRatio` | 必填字符串枚举，`back` / `front`，以及 `4:3` / `1:1` / `16:9` |
| geometry | `analysisSizePx`、`previewSizePx` | 必填 `[width,height]`，正整数物理像素 |
| geometry | `analysisCropPx`、`contentRectPx` | 必填 `[left,top,right,bottom]`，正面积且在对应尺寸内。前者为分析缓冲区整数像素，后者为 PreviewView 本地有限数值物理像素 |
| geometry | `rotationDegrees`、`space`、`previewMirrored` | 必填整数 `0/90/180/270`，字符串 `upright_crop_normalized`，布尔值 |
| geometry | `toPreviewPx` | 必填 9 个有限数值，行优先 3×3 矩阵，末行不能全为零 |
| result | `frameId` | 必填整数，当前原生从 1 开始。是分析帧标识，允许缺号，如 101 → 104 → 109 |
| result | `capturedAtMs`、`frameReceivedAtMs`、`completedAtMs` | 整数毫秒，后两项必填；采集时间可选，当前原生省略。顺序为采集（若存在）≤ 接收 ≤ 完成 ≤ 发布，各值使用同一 `elapsedRealtime` 时基。接收时间不能代用采集时间 |
| result | `status`、`subjects` | 枚举必填。`ok`、`partial` 必带主体数组；`ok` 的 `[]` 是成功且无人；`partial` 必有有效检测证据；其余状态省略主体 |
| result | `inferenceMs`、`error` | 耗时为非负有限毫秒数，`ok` / `partial` 必填；`inferenceFailed` / `skipped` 没有可测耗时时省略，不能补固定 0。`inferenceFailed` 必带错误对象，其他状态选填 |
| error | `code`、`retryable`、`detail` | `code` 为必填字符串，后两项为可选布尔值、字符串。当前使用 `MODEL_INIT_FAILED`、`PREPROCESS_FAILED`、`INFERENCE_FAILED` |
| subject | `subjectId`、`keypoints` | 必填字符串、关键点对象数组。帧内 `subjectId`、主体内点名分别唯一。`subjectId` 没有跨帧跟踪语义 |
| subject | `box`、`boxSource` | 可选且成对出现。框为归一化 `[left,top,right,bottom]`、有限数值且正面积，允许超出画面，由绘制端裁切；来源为 `poseDerived` 或 `detector` |
| subject | `trackingId`、`detectionConfidence`、`occlusion`、`qualityFlags` | 可选字符串、有限 `[0,1]` 数值、`partial/none`、字符串数组。当前原生可发 `truncatedByCrop`，其余保持未知 |
| keypoint | `name`、`valid`、`x`、`y` | 名称字符串和布尔值必填。`valid=true` 时 x/y 为必填有限数值，允许超出画面；`false` 时省略坐标，解析拒绝附带非空坐标 |
| keypoint | `confidence`、`visibility` | 可选有限 `[0,1]` 数值，当前原生均省略。内部 `inFrameLikelihood ≥ 0.5` 仅用于点有效性判断 |

### 姿态结果

契约名按 `nose`（`NOSE`），以及左右成对的 `Eye`、`Ear`、`Shoulder`、`Elbow`、`Wrist`、`Hip`、`Knee`、`Ankle` 排列，例如 `leftShoulder` 对应 `LEFT_SHOULDER`。左右始终按人体解剖学命名。

当前无有效点时发 `ok` 与空主体。单点发 `partial`，省略框；双点或更多取有效点最小/最大值，每侧加 0.04。17 点均有效且在画面内时发带主体的 `ok`，其余有点结果为 `partial`。框在遮挡、近景或点密集时只能代表点的覆盖范围。通用解析器要求 `partial` 至少有一个带有效点或独立 `detector` 框的主体。空列表、全无效点及单有 `poseDerived` 框均不足。独立检测框是预留语义，当前模型只发布姿态推导框。

`inferenceMs` 是提交模型任务到完成回调开始的耗时，含回调调度，区别于 GPU 执行时间及 `completedAtMs - frameReceivedAtMs`。限流或替换等待帧可产生帧号间隔，无需对应 `skipped`；合法 `skipped` 仍兼容。丢帧、推理失败应分别统计。重新订阅时原生依次发当前 state、已建立的 geometry，新的 `eventSeq` 可以携带相同 `geometryId`，不重放旧结果。若暂未建立几何，仅发 state。

## 坐标与分工

B 负责 `ImageProxy.cropRect` 有效区、按帧顺时针转正、共同 ViewPort、FILL_CENTER 和前摄显示镜像。关键点位于未镜像的转正裁切归一化空间，原点左上，x 向右、y 向下。计算 `p = toPreviewPx × [x,y,1]ᵀ`，用 `(p.x/p.w,p.y/p.w)` 得 PreviewView 本地物理像素。当前原生有效区使用 PreviewView 全幅。转正裁切 600×800 映射到 1080×1920 时，`(.25,.5)` 后摄为 `(180,960)`，前摄为 `(900,960)`。

A 后续将本地物理坐标按照实际 Flutter 预览布局转换一次为预览局部逻辑像素，再裁切和绘制。物理到逻辑的换算只做一次，旋转和镜像沿用原生矩阵。上述几何独立于保存 JPEG 的像素、裁切矩阵和 EXIF 方向。

## 兼容和真机验证

解析器忽略未知字段。未知 `vision.*` 类型和非视觉事件不进入已知视觉解析，已知类型的未知版本独立报告；已知 v1 类型中的非法必填字段报告字段路径。新增可选字段保持兼容；必填、坐标语义或状态枚举的破坏性调整需双方确认版本升级。基础解析器无状态，跨消息顺序、过期处理和 UI 用法属于 W05.2。

待 B 回传荣耀 X50i+ 的首次真实离线结果、无人/遮挡样例、前后摄三画幅/旋转/变焦时的真实几何、前摄镜像及 ≤3% 短边误差，以及连续运行、切镜和后台恢复性能。电脑端夹具只验证协议和数学样例。
