# W05.0 实时视觉接口契约草案

**A 侧草案，待 B 核对后定版。** 基于 `cf8a40e780678218ac88dd67e9f7a4e16f13a931`。范围为 Android 人体框、姿态关键点及其预览定位。检测置信度、可见度及几何误差属于技术指标。V12 产品评分、按分数自动拍摄、视频和大模型接入留在本阶段范围之外。

## 已有接口与缺口

| 位置 | 当前真实行为 | W05.0 草案用途 |
| --- | --- | --- |
| [CameraController](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt)、[CameraPreviewView](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraPreviewView.kt) | Preview、ImageCapture、ImageAnalysis 共用 ViewPort、target rotation；分析单线程、KEEP_ONLY_LATEST；PreviewView 为 COMPATIBLE / FILL_CENTER | 复用分析用例、PreviewView、相机 sessionId、现有启动与重绑。B 补每帧分析几何与失效边界 |
| [FrameAnalyzer](android/app/src/main/kotlin/com/guangji/photoguide/camera/FrameAnalyzer.kt) | 默认间隔 500 ms，每 8 行和 8 列采样第一平面。普通 Map 含字符串 `type=frame`、`source=camera`、`scene=unknown`，整数 `brightness` 和 `contrast` 范围 0–255，`width/height` 是缓冲区像素，`timestampMs` 是 elapsedRealtime 毫秒的分析时刻，`subjects=[]`。finally 关闭代理 | 保持旧消息，`contrast` 是亮度极差。普通帧没有会话、帧号、采集时刻、裁切、旋转、镜像或真实识别 |
| [CameraBridge Kotlin](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraBridge.kt)、[CameraBridge Dart](lib/native/camera_bridge.dart) | `guangji/camera` 管命令，`guangji/camera/events` 在主线程转发 Map。预览恢复与滤镜回退有独立标记。启动能力含 sessionId 等 | 复用两个通道；新增类型独立分派，现有事件和错误语义继续有效 |
| [Flutter 取景](lib/camera/camera_preview_page.dart) | AndroidView 与选点框在实际预览局部 Stack。generation、会话检查、停止及订阅回收已存在。监听器现阶段只消费预览恢复和滤镜回退 | A 增加独立的解析与视觉状态，叠层用 IgnorePointer；点按对焦仍经 PreviewView meteringPointFactory |
| [CaptureGeometry](android/app/src/main/kotlin/com/guangji/photoguide/camera/CaptureGeometry.kt)、[Android 依赖](android/app/build.gradle.kts) | 拍照回执的矩阵描述 JPEG 与预览。CameraX 为 1.4.1。仓库未发现人体模型或识别运行时 | 识别需要独立分析帧映射与真实模型。当前尚无人体框、关键点或分数输出 |

沿用 [视觉准备核查](W05_VISION_READINESS.md) 和 [W02.3-R1 校准记录](calibration/W02_3_R1.md)。后摄三画幅横竖尺寸有历史回执，前摄六组与短边误差仍待测。

## 通道、字段和默认值

复用 EventChannel，保持一个订阅及同一分派入口。视觉消息使用 `vision.state`、`vision.geometry`、`vision.result`，不重定义旧 `frame`。状态仅在变化时发，几何仅在版本变化时发。B 在同一个串行发布点按几何先于结果的顺序送达。订阅恢复时发布当前状态与几何快照。旧 Flutter 按原逻辑处理预览及滤镜标记，新 Flutter 遇未知类型或版本忽略该视觉消息。任何视觉异常只影响视觉状态。

以下均为拟新增字段，除明示 A 生成的本地状态外，由 B 发布、A 消费。必填字段缺失、类型不符、数值非有限或越界时，丢弃该视觉消息并记录诊断。可选字段缺失或 null 表示未知或不支持，A 不推断。整数经 StandardMessageCodec Int/Long 传输。

| 适用 | 字段 | 类型、约束与用途 |
| --- | --- | --- |
| 全部 | `type`, `version`, `sessionId` | 必填字符串、整数、非空字符串，版本草案为 1。sessionId 复用 CameraController 原生会话 ID |
| 全部 | `eventSeq`, `emittedAtMs` | 必填非负整数。每会话统一递增消息序号；发送时 Android elapsedRealtime 的毫秒值 |
| 状态 | `state` | 必填枚举 `uninitialized/loading/ready/unsupported/initFailed/stopped` |
| 状态 | `capabilities`, `error` | ready 必带能力对象；失败带错误对象。其他状态可以省略 |
| 几何、结果 | `geometryId` | 必填非负整数，同会话内递增。绑定、区域、镜像、画幅、旋转、变焦实际映射变化时更新 |
| 几何 | `lens`, `aspectRatio` | 必填字符串 `back/front` 和 `4:3/1:1/16:9`，沿用现有含义 |
| 几何 | `analysisSizePx`, `analysisCropPx` | 必填 `[w,h]` 正整数对和 `[left,top,right,bottom]` 整数数组。裁切矩形是缓冲区内非空的半开区间 |
| 几何 | `rotationDegrees`, `space`, `previewMirrored` | 必填 `0/90/180/270`、固定 `upright_crop_normalized`、布尔。旋转为缓冲区裁切后转正的顺时针角度，镜像表示实际显示方向 |
| 几何 | `previewSizePx`, `contentRectPx`, `toPreviewPx` | 必填 PreviewView 正整数尺寸、View 内可见内容 LTRB（物理像素，有限数），及下节 9 个有限矩阵元素 |
| 结果 | `frameId`, `frameReceivedAtMs`, `completedAtMs` | 必填非负整数。frameId 按会话和分析接收顺序递增，允许缺号。接收与完成为 elapsedRealtime 毫秒，满足接收≤完成≤发送 |
| 结果 | `capturedAtMs` | 可选非负整数。仅当 B 核实传感器时基或可靠换算到同一 elapsedRealtime 毫秒后提供，采集≤接收；否则省略。不拿 analyzer 到达时间冒充采集 |
| 结果 | `status`, `subjects`, `inferenceMs`, `error` | status 必填 `ok/partial/skipped/inferenceFailed`。ok/partial 必带 subjects，其他状态省略；已实际推理时提供非负有限毫秒耗时，失败可选耗时、必带 error。耗时量模型执行，端到端另算 |

能力对象必带 `maxSubjects`（正整数上限）、`poses`（布尔）、`keypointNames`（字符串列表，可空列表）、`boxSources`（下述枚举列表）、`tracking`（布尔）。模型名称、离线支持、运行时和预处理参数由 B 确认，勿从枚举推断模型已具备能力。错误对象含必填 `code`（稳定非空字符串）及可选 `retryable`（布尔）和 `detail`（诊断用简短字符串，无文件路径和个人资料）。置信度在 B 能清楚解释尺度时提供，A 不跨不同模型直接比较。

## 人体与关键点

| 字段 | 类型与规则 |
| --- | --- |
| `subjectId` | 必填非空字符串，只在当前帧内唯一 |
| `trackingId` | 可选字符串，同会话内才有语义。没有真实跟踪时省略 |
| `box`, `boxSource` | 可选成对提供。框为当前 space 的 LTRB，有界有限数，宽高正；允许超出 [0,1] 表达实际出界，绘制时裁掉。来源为 `detector` 或 `poseDerived`；无法可靠得到区域时省略 |
| `detectionConfidence` | 可选 [0,1] 数值，仅记录独立人体检测的本义分值。姿态点推导框不能编造该字段 |
| `keypoints` | 必填数组，可为空。名称同人体内唯一。仅已知能力映射到统一名称 |
| `occlusion`, `qualityFlags` | 可选。前者 `partial/none` 仅在可验证时提供，缺失表示未知；后者字符串数组，初版可用 `truncatedByCrop`，新增枚举双方确认。缺点不能自动判遮挡 |

关键点的必填字段为 `name` 和布尔 `valid`。有效点必带有限的 `x/y`，无效点省略坐标，整项缺失表示模型未上报该点。允许有效点在 [0,1] 之外，A 裁去屏外内容，勿补造关节。可选 `confidence` 和 `visibility` 分别是可信度与可见度的 [0,1] 数值，两者独立。B 映射模型序号到统一名称：`nose`，`leftEye/rightEye`，`leftEar/rightEar`，`leftShoulder/rightShoulder`，`leftElbow/rightElbow`，`leftWrist/rightWrist`，`leftHip/rightHip`，`leftKnee/rightKnee`，`leftAnkle/rightAnkle`。左右指人体解剖学左右，不随前摄显示交换。未知扩展名可安全忽略；深度和三维坐标留作版本化扩展。

## 坐标及手算夹具

1. B 记录 CameraX 分析缓冲区尺寸、cropRect 和 rotationDegrees。先把模型输出逆变换回分析画面，消除预处理缩放、留边或裁切，再明确裁切、顺时针转正。若模型输入已在此空间，仅撤销实际做过的预处理。模型输入张量或模型序号不跨通道。
2. B 在转正分析有效裁切区用其宽高归一化，左上 (0,0)，右下边界 (1,1)，X 向右、Y 向下。转正 90°/270° 交换裁切后的宽高。本空间固定为未镜像的人体坐标。B 从实际 CameraX/PreviewView 映射生成矩阵，将传感器公共区域、FILL_CENTER 和显示镜像纳入一次。矩阵不可靠时暂停坐标输出。拍照 JPEG 的裁切、EXIF 和矩阵是另一链路。
3. `toPreviewPx=[m00,m01,m02,m10,m11,m12,m20,m21,m22]` 按行存放，以列向量 `M × [u,v,1]ᵀ` 并除以齐次分量得到 PreviewView 本地物理像素。四角都变换后再取框，裁到 `contentRectPx`。A 按 AndroidView **本地**逻辑宽高分别除以 `previewSizePx` 做像素换算，直接绘制在该局部 Stack；如需全屏点，再叠加 View 原点一次。比例已包含 DPR，勿再除 DPR。View 尺寸或 geometryId 不匹配时清除旧层，等待新几何。

以下仅为可复算的协议夹具，均为二维仿射，末行 `0,0,1`。表中物理坐标采用边界连续值，整数像素采样另作说明。

| 夹具 | 变换与预期 |
| --- | --- |
| 后摄竖屏 FILL_CENTER | 转正裁切 600×800 到全幅 1080×1920，统一缩放 2.4，X 中心超裁 180。矩阵前两行 `[1440,0,-180] [0,1920,0]`，(.25,.5)→(180,960) |
| 前摄镜像 | 同上显示时横镜像一次，前两行 `[-1440,0,1260] [0,1920,0]`，(.25,.5)→(900,960)。关键点名称保持解剖左右 |
| 横屏旋转 | 原始 100×200 裁切，顺时针 90° 后宽 200、高 100。原始归一化点 (.2,.75)→(.25,.2)；View 800×400 时矩阵前两行 `[800,0,0] [0,400,0]`，最终 (200,80) |
| 外部留黑 | View 1200×1000，实际内容 `[100,0,1100,1000]`。前两行 `[1000,0,100] [0,1000,0]`，(.25,.5)→(350,500)。若局部逻辑尺寸 400×333⅓，则绘在 (116⅔,166⅔)，两边黑区不参与绘制 |

使用独立已知点或固定机位标尺记录预览上的实测参考，以有效可见区域短边归一化最大定位误差，目标 ≤3%。分别验前后摄、三画幅、横竖屏、镜像和不同变焦。模型误检率与关键点误差另测，不能用几何合格替代识别准确率。

## 实时行为及异常

- 只有权限、前台取景页、相机绑定成功、可用预览几何和模型 ready 齐备时开始推理。停机、权限撤销、画幅/旋转/变焦变换、切镜、进相册/编辑器、后台或销毁时立即隐藏旧层。B 停止接收、使旧任务失效，新的会话或几何确认后再恢复。收到变更命令时 A 提前清层，等待原生确认新几何；失败后由 B 重新确认当前有效几何。
- 每会话至多一个在途推理和一个可替换的最新待处理样本。B 可先复制必要区域后在 finally 关 ImageProxy。若确需异步持有，仅允许单一明确所有者并覆盖成功、错误、取消、超时和退出。硬件挂起不要靠提前释放仍在读取的缓冲区解决。推理及格式转换避开 UI/GL 线程，并在实机核对预览帧率、滤镜和快门响应。
- 原生先拒绝旧会话/旧几何和乱序返回，再发事件。A 再核对当前 sessionId、geometryId、递增 eventSeq 和 frameId，旧结果不得推进当前会话计数。超过有效期的消息不画，计时到期也清层。初期建议从帧接收到绘制最多约 300 ms，待 B 实测调整。B 先使用同钟剔除老结果；若要覆盖通道排队，建议同一 MethodChannel 的拟议快照返回 nativeNowMs，A 用本地单调时间往返窗口估计时钟差及误差上界，失败或约定未确认时只保证接收前的原生年龄加本地停留时间，不能宣称端到端达到该预算。
- 预览 FPS 由 CameraX/设备决定；推理暂建议从 5–10 次/秒起测，视觉消息上限可从 5–10 次/秒且不高于实际推理起测。Flutter 对最新有效结果按需刷新，可合并同一显示帧。旧亮度的 500 ms 继续独立，适合慢变化提示，约 2 Hz 对连续站位引导易抖动和滞后。上述值是联调候选，均待实测。
- 状态：uninitialized/loading/unsupported/initFailed/stopped 隐藏引导，ready 静候当前几何和帧。ok 加 [] 表示成功且无人，立即清层；ok 加主体绘制。partial 只绘制真实有效字段；skipped 不刷新年龄；inferenceFailed 按错误降级清层，可退避重试；expired 由 A 或 B 本地丢弃并清层，通常不需要发新类型。加载失败单独报告，不改变相机就绪、滤镜、手动快门或相册。

## JSON 协议夹具

下列对象构成文档示例数组，坐标和时间为合成数据。旧会话对象放最后，用于模拟延迟送达。

```json
[
  {"type":"vision.state","version":1,"sessionId":"back-1","eventSeq":1,"emittedAtMs":1000,"state":"loading"},
  {"type":"vision.state","version":1,"sessionId":"back-1","eventSeq":2,"emittedAtMs":1050,"state":"ready","capabilities":{"maxSubjects":2,"poses":true,"keypointNames":["nose","leftEye"],"boxSources":["detector","poseDerived"],"tracking":false}},
  {"type":"vision.geometry","version":1,"sessionId":"back-1","eventSeq":3,"emittedAtMs":1060,"geometryId":1,"lens":"back","aspectRatio":"4:3","analysisSizePx":[800,600],"analysisCropPx":[0,0,800,600],"rotationDegrees":90,"space":"upright_crop_normalized","previewMirrored":false,"previewSizePx":[1080,1440],"contentRectPx":[0,0,1080,1440],"toPreviewPx":[1080,0,0,0,1440,0,0,0,1]},
  {"type":"vision.result","version":1,"sessionId":"back-1","eventSeq":4,"emittedAtMs":1120,"geometryId":1,"frameId":1,"frameReceivedAtMs":1080,"completedAtMs":1119,"inferenceMs":35,"status":"ok","subjects":[{"subjectId":"person-1","box":[0.2,0.15,0.7,0.92],"boxSource":"detector","detectionConfidence":0.91,"keypoints":[{"name":"nose","valid":true,"x":0.45,"y":0.26}]}]},
  {"type":"vision.result","version":1,"sessionId":"back-1","eventSeq":5,"emittedAtMs":1240,"geometryId":1,"frameId":2,"frameReceivedAtMs":1200,"completedAtMs":1239,"inferenceMs":34,"status":"ok","subjects":[{"subjectId":"left","box":[0.12,0.2,0.42,0.8],"boxSource":"detector","keypoints":[]},{"subjectId":"right","box":[0.55,0.3,0.88,0.9],"boxSource":"poseDerived","keypoints":[{"name":"nose","valid":true,"x":0.7,"y":0.4}]}]},
  {"type":"vision.result","version":1,"sessionId":"back-1","eventSeq":6,"emittedAtMs":1360,"geometryId":1,"frameId":3,"frameReceivedAtMs":1320,"completedAtMs":1359,"inferenceMs":35,"status":"ok","subjects":[]},
  {"type":"vision.result","version":1,"sessionId":"back-1","eventSeq":7,"emittedAtMs":1480,"geometryId":1,"frameId":4,"frameReceivedAtMs":1440,"completedAtMs":1479,"inferenceMs":35,"status":"partial","subjects":[{"subjectId":"person-1","keypoints":[{"name":"nose","valid":true,"x":0.43,"y":0.21,"visibility":0.78},{"name":"leftEye","valid":false}]}]},
  {"type":"vision.result","version":1,"sessionId":"back-1","eventSeq":8,"emittedAtMs":1580,"geometryId":1,"frameId":5,"frameReceivedAtMs":1540,"completedAtMs":1579,"status":"inferenceFailed","error":{"code":"INFERENCE_FAILED","retryable":true}},
  {"type":"vision.state","version":1,"sessionId":"front-2","eventSeq":1,"emittedAtMs":1700,"state":"ready","capabilities":{"maxSubjects":1,"poses":true,"keypointNames":["nose"],"boxSources":["poseDerived"],"tracking":false}},
  {"type":"vision.geometry","version":1,"sessionId":"front-2","eventSeq":2,"emittedAtMs":1710,"geometryId":1,"lens":"front","aspectRatio":"4:3","analysisSizePx":[800,600],"analysisCropPx":[0,0,800,600],"rotationDegrees":90,"space":"upright_crop_normalized","previewMirrored":true,"previewSizePx":[1080,1440],"contentRectPx":[0,0,1080,1440],"toPreviewPx":[-1080,0,1080,0,1440,0,0,0,1]},
  {"type":"vision.result","version":1,"sessionId":"front-2","eventSeq":3,"emittedAtMs":1770,"geometryId":1,"frameId":1,"frameReceivedAtMs":1730,"completedAtMs":1769,"inferenceMs":35,"status":"partial","subjects":[{"subjectId":"person-1","keypoints":[{"name":"nose","valid":true,"x":0.25,"y":0.5}]}]},
  {"type":"vision.result","version":1,"sessionId":"back-1","eventSeq":9,"emittedAtMs":1630,"geometryId":1,"frameId":6,"frameReceivedAtMs":1590,"completedAtMs":1629,"inferenceMs":35,"status":"ok","subjects":[]}
]
```

前摄鼻点应落 (810,720) 物理像素；最后一条即使帧号更大也因旧会话丢弃。将当前会话的一条结果延迟到超出约定 TTL 再交给 A，期望清层且不刷新有效时间。以下是两种状态分支的额外独立夹具，A 不当作连续消息处理。

```json
[
  {"type":"vision.state","version":1,"sessionId":"unsupported-example","eventSeq":1,"emittedAtMs":2000,"state":"unsupported"},
  {"type":"vision.state","version":1,"sessionId":"load-error-example","eventSeq":1,"emittedAtMs":2000,"state":"initFailed","error":{"code":"MODEL_INIT_FAILED","retryable":true}}
]
```

## 职责与验收

| A 可提前做的工作（后续获准后） | B 需确认与提供 | 双方定版点 |
| --- | --- | --- |
| 类型化解析、未知字段兼容、空/过期状态、会话与几何筛选、矩阵/叠层纯测试和联调 APK。用静态夹具验证，不接入运行时假结果 | 模型与离线资源、单/多人、点名映射及分值语义；采集/接收钟、真实帧几何和矩阵；线程所有权、启停取消、回执及性能 | 商定协议版本、支持的能力、采集时基和 TTL、能力快照/重订阅、变焦确认及 geometryId 切换、发布顺序与背压 |

电脑自动化覆盖 JSON 合法/异常字段、前摄镜像和边界样例、框四角变换、未知关键点、空帧、停机后迟到、乱序和变焦/旋转切换。B 真机验收记录设备、镜头、画幅、方向、实际 preview 尺寸、独立点和误差，以及冷启动、恢复、模型失败、连续拍摄、滤镜、热态帧率、延迟、丢帧和资源释放。第五周验收前以双方确认的测试包和契约版本为依据。
