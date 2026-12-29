# 光迹 Android 第六周开发交接

## 接手基线

目标为本仓库的 Android 单端 Flutter 应用。A 分支为 `codex/a-w023-calibration`，进入新会话先检查分支、HEAD、工作区、暂存区，再读 [交接历史](HANDOFF_A.md) 和 [第五周正式结项](W05_FINAL_ACCEPTANCE.md)。最近经过构建和真人复验的业务基线是 C1 `80843dab47f841e117c22d63ee0af85630909eb6`。本交接只提出后续计划。A 负责 Flutter、交互、状态与集成归档；B 负责 Kotlin／CameraX、原生证据接口和真机回执，双方共同确认坐标、时效、API 字段及产品降级。

| 阶段 | 已实现与验收边界 |
| --- | --- |
| W01 | Android 工程、默认实时取景、连续拍照、最近原片回看与重启恢复有真机通过记录。 |
| W02 | 前后摄、闪光、曝光、变焦、点按对焦和三画幅；后摄画幅与回看诊断已有迭代。JPEG 对齐、旋转和前摄专项保留历史未验，不能被 W05 的分析到预览验收替代。 |
| W03 | 原色／胶片／CCD／拍立得、强度与预览恢复、快门配方隔离、原色对比、成片及图库导出；主流程真机通过，预览与 JPEG 的精确色差仍待专项。 |
| W04 | 本地相册、非破坏性草稿、裁剪调色与拍后滤镜、原片和成片导出、异步回写及历史成片回收防护；w043b-3b 真机综合第 1–11 项通过，第 12 项未明确回传。产品评分已清理，历史后端不作新入口。 [第四周验收](W04_FINAL_ACCEPTANCE.md) |
| W05 | 原生姿态到取景调试层、12 组静态映射、连续资格及诊断、C1 性能改善已归档。正式引导关闭，构图建议、双圆引导和自动抓拍尚未实现。 [第五周验收](W05_FINAL_ACCEPTANCE.md) |

## 代码入口与数据流

- Flutter 从 [main.dart](lib/main.dart) 进入既有取景。相机操作和事件订阅通过 [camera_preview_page.dart](lib/camera/camera_preview_page.dart) 及 [camera_bridge.dart](lib/native/camera_bridge.dart)。作品、回看、导出和编辑沿用 [WorkStore](lib/works/work_store.dart) 与 [作品详情](lib/works/work_review_page.dart)。
- Kotlin [CameraController](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt) 绑定 CameraX 预览、拍照、分析。分析用 KEEP_ONLY_LATEST，FrameAnalyzer 在 finally 关闭 ImageProxy。C1 的 [VisionRuntime](android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt) 在转换前申请单槽位，取转正 crop，异步姿态回调后才释放 Bitmap，下一可用新帧可入槽。会话停止撤销旧资格，旧任务回调不进入新会话。 [C1 报告](W05_5C1_REALTIME_PERFORMANCE.md)
- APK 内置 ML Kit Pose Detection 基础版 `18.0.0-beta5`，STREAM_MODE，当前单人、17 点、原生 `inFrameLikelihood >= 0.5`。结果经 `guangji/camera/events` 发布 v1 `vision.state`、`vision.geometry`、`vision.result`。点为 upright crop 归一化坐标，使用 `toPreviewPx` 加实际预览布局比例，遵循原生前摄镜像约定。当前协议只传有效标记及坐标，主体框为姿态衍生，不是独立人体检测。 [协议](W05_VISION_CONTRACT_V1.md) · [坐标映射](lib/vision/vision_coordinate_mapper.dart)
- [解析器](lib/vision/vision_event_parser.dart) → [会话控制器](lib/vision/vision_session_controller.dart) 过滤旧会话、旧几何、乱序与过期 → [单帧判断](lib/vision/pose_validity.dart) → [跨帧资格](lib/vision/guidance_eligibility.dart)。450 ms 有效期，位置 ≥2 帧且 ≥220 ms，全身 ≥3 帧且 ≥300 ms。切镜、旋转、变焦几何变更、前后台与旧结果按现有生命周期隔离。RAW／EMA [调试叠层](lib/vision/vision_pose_overlay.dart) 与业务判断独立。不得直接把 `confirmed` 接到用户提示或拍照。
- Debug 面板可按轮次记录 T+，普通事件 240 条，关键事件 192 条，独立覆盖计数。复制完整、复制摘要及 Android 系统文档选择器保存 UTF-8 为三个入口。记录的是导出时保留窗口，原生与 Dart 时钟不直接相减，不保存图像。 [时间线](lib/vision/vision_timeline.dart) · [导出](lib/vision/vision_diagnostic_export.dart) · [Android 文档桥接](android/app/src/main/kotlin/com/guangji/photoguide/DebugVisionDocumentExport.kt)

## 验证与环境

从仓库的 `client` 运行 `flutter pub get`、`flutter analyze`、`flutter test`。Android JVM 全量从 `client/android` 运行 `.\gradlew.bat :app:testDebugUnitTest`。经授权需要打包时从 `client` 运行 `flutter build apk --debug --dart-define=VISION_BUILD_STAGE=<阶段>`，原始输出 `client/build/app/outputs/flutter-apk/app-debug.apk`，阶段包独立保存在 `client/calibration/builds`，用 SDK 的 aapt、apksigner 检查包名和 v2 证书。正式包名 `com.guangji.photoguide`。

Windows SDK、Flutter 和 JDK 使用 D 盘已有工具，安装／开发工具目录 `DevTools`，下载 `Downloads/Codex`，解压和工作临时文件 `DevTemp`（均相对 D 盘根目录）。配置 `JAVA_HOME`、`ANDROID_SDK_ROOT`、`PUB_CACHE`、`GRADLE_USER_HOME`、`TEMP` 指向已有 D 盘工具与缓存；Flutter/Dart 优先走已安装 SDK 的 bin。个人配置、签名密钥、原始诊断、录屏、照片、APK 和日志留在 Git 外。没有真机时可完成源码、Dart／JVM、APK 和签名核验，真人准确性、真实帧延迟和热态表现依赖真机。

## 建议新增 W06.0 作为前置阶段

V12 双人方案和 A/B 手册继续保留各自 06.1–06.3 编号。A 的 06.1 轻量提示、06.2 目标圆、06.3 可选姿势参考；B 的 06.1 可解释动作、06.2 稳定判断及降级、06.3 姿势和光线证据。W06.0 是基于 C3 证据提出的新前置建议，未实施，也不替换手册阶段。

1. 采用方案 C 加最小范围 A。A 单设消费侧位置／全身两条准入，默认关闭，跨帧确认只是候选证据。证据模糊、局部、过期或来源不匹配时撤下相应人体提示，继续手动拍照。全身降级到可靠半身时只保留适用的位置能力。离场、切镜、旋转、几何或会话变化需撤销，恢复按新证据重新确认。保留模型、阈值、EMA、矩阵和现有生命周期。自动快门关闭，第二模型与云端暂缓。
2. A 拟定消费者接口、开关和单测，按真机证据增加最小几何约束，避免用统一姿势比例误伤侧身、坐姿、远处或正常裁切。B 确认原生证据能否包含帧号、会话别名／几何号、原生取样单调时间、转正 crop 尺寸和方向、点名、归一化坐标、原生有效标记和真实 `inFrameLikelihood`，并核实面部、躯干和边缘证据的局限。几何量、分类原因和后续规则版本由消费端标记。字段是否可选及时间关联共同确认，不从布尔值推测概率。
3. 规则明确后才安排最小真机回传。用同机同条件记录正例（全身站立／举手、半身、侧身或坐姿、远处）和负例（下肢、朝地无人、离场重入），用 T+ 核对二类资格何时确认和撤销。仅回传触发时的少量脱敏证据与汇总，优先确认帧及前两帧，无需原始照片。目标为正常半身位置保留、局部不确认全身、朝地不确认两类、失效及时撤销，并与 C1 的正常轮新鲜频率及空窗对照。

## 待验边界

人体误放行为 P1，上线人体提示前关闭；自动拍摄若使用同一资格则为 P0 放行风险。历史 12 组 1.0×静态映射已通过，无需重复校准；真实姿态准确性、非 1.0×、多人、其他机型、长跑热态、动态跟随与 JPEG 独立校准均保留待验。W04 留存原片逐字节完整性、历史成片真实回收、双份原片空间、低存储或部分导出失败、旧 Android 权限和 GPU／JPEG 精确色差仍按原记录追踪。
