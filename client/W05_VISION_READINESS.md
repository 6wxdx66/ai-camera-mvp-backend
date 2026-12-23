# W05 视觉识别准备核查

本文记录 W04.3c 时 A 分支上的真实实现及待确认接口，模型选型留给正式第五周方案。V12 取消产品评分、依分数自动拍摄、视频 AI 指导及本阶段的大模型接入。

## 现有原生链路

- [CameraController.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt) 将 Preview、ImageCapture、ImageAnalysis 绑定到同一 UseCaseGroup，使用实际 PreviewView 的宽高和同一 target rotation 建立 ViewPort，切镜与旋转时可重绑。分析在单线程执行器运行，使用 `STRATEGY_KEEP_ONLY_LATEST`。释放会话时清除 analyzer 并关闭执行器。
- [FrameAnalyzer.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/FrameAnalyzer.kt) 已从 CameraX 取得实时 ImageProxy。以第一平面的 row/pixel stride，每 8 行、8 列抽取亮度样本。返回整数均值及最大减最小的亮度极差。采样遍历缓冲区图像宽高，当前未按 `cropRect` 裁出显示区。默认节流间隔 500 ms，理论消息频率最多约 2 次/秒，首帧、缺帧、调度或设备负载会影响实际速率。分析回调和上报频率是不同指标，设备速率尚未实测。
- `scene` 恒为 `unknown`，`subjects` 恒为空数组。没有真实人体检测、姿态关键点、主体框、置信度或场景分类。已跟踪的客户端资源及原生资产目录中未发现可复用识别模型，应用依赖中也未发现 ML Kit、MediaPipe、TFLite 或 ONNX 等识别运行时。现有 LUT 是滤镜资源。[Android 依赖](android/app/build.gradle.kts)
- 当前同步处理通过 `finally` 关闭 ImageProxy，包含节流提前返回和异常路径。最新帧策略控制 CameraX 队列，新增异步队列仍需单独限流。可接入的前提是明确代理所有权及释放时机；建议用限量复制或明确的异步持有与归还协议，限制在途任务并丢弃过期结果。新任务需要绑定会话代次、停止时作废，避免旧执行器或已发往主线程的事件污染新镜头。目前普通帧事件本身没有代次字段。不要在主线程跑推理，也不要把 500 ms 当作新模型的目标帧率。

## 通道与 Flutter 接入

[CameraBridge.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraBridge.kt) 经主线程转发 EventChannel `guangji/camera/events`。普通帧包含 `type=frame`、`source=camera`、`brightness`、`contrast`、`width`、`height`、`scene`、`subjects`、`timestampMs`。时间采用开机后 elapsedRealtime，单位毫秒。帧消息没有 cropRect、rotationDegrees、镜头、sessionId、frameId 或坐标变换。通道也传送预览恢复与滤镜降级等带独立字段的状态事件。MethodChannel `guangji/camera` 已承载启停、拍照、控制和滤镜等指令，当前没有人体识别专用调用。

[camera_bridge.dart](lib/native/camera_bridge.dart) 目前将事件映射为 Map。[camera_preview_page.dart](lib/camera/camera_preview_page.dart) 按页面代次订阅，当前监听器只消费预览恢复和滤镜回退，普通帧不驱动 UI。页面有启停、销毁和恢复处理。AndroidView 位于实际预览区域内的 Stack，已有不拦截手势的点选框叠层，后续可在同一预览边界内加入引导层。须保留控件命中区域、单击对焦和长按原色的行为，优先让视觉层不参与手势命中。

## 坐标与校准

- Flutter 点按把有效预览局部偏移归一化，再由原生乘 PreviewView 尺寸交给 meteringPointFactory。PreviewView 使用 FILL_CENTER。现有点框坐标属于预览局部空间。
- 拍照回执提供源裁切、旋转、原始及转正 JPEG 尺寸和 EXIF。 [CaptureGeometry.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CaptureGeometry.kt) 用 EXIF 变换与 FILL_CENTER 拟合构造 JPEG 像素至预览像素矩阵及逆变换，前摄预览模型含镜像。来源比例不一致时不返回可用的来源模型。现有矩阵描述**拍照**，不能直接当作识别帧到预览的矩阵。
- 需要明确区分分析缓冲区、分析裁切区、模型输入内容区、转正图和实际预览画面。明确框和点的坐标原点、单位、归一化基准、旋转和镜像由谁应用，保持只转换一次。后摄三画幅横竖输出尺寸有历史通过记录，前摄六组和预览短边误差 ≤3% 尚待专项验收。EXIF 0 保持未知。

## 交接清单

| 责任 | 准备内容 |
| --- | --- |
| B | 设计真实检测与关键点的原生来源，提供分析帧的 cropRect、尺寸、旋转、镜头、镜像和映射。提供模型输入规格、关键点命名与置信度语义、无结果和故障行为、会话与任务资源释放、延迟和丢帧统计 |
| A | 准备 Dart 的帧事件、主体框与关键点数据模型、能力和空状态、会话过滤、坐标变换及纯函数测试。在现有预览 Stack 规划独立显示层，复用生命周期。使用明确标注的测试夹具验证解析与绘制 |
| 双方 | 确认事件版本与消息类型、会话/帧 ID、时钟与单位、候选主体及置信度、坐标基准和变换归属、启停及能力查询、节流与丢帧、空帧/错误、过期和离页处理。以上均属待议，不是已实现接口 |

无设备可做：接口与纯数据模型设计、契约夹具解析、防过期状态测试、矩阵及叠层测试和构建。Android 真机必须验证：真实识别准确度、前后摄与镜像、横竖三画幅、映射精度、人物进出和遮挡、帧率/延迟/功耗、ImageProxy 释放、连拍/切镜/旋转/前后台及持续运行。B 的设备结果应记录分辨率、设备、帧时序及误差，并区分识别误差和坐标映射误差。
