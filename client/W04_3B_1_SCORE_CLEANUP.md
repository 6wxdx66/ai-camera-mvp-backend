# W04.3b-1 评分清理

开始时 A 分支 `codex/a-w023-calibration` 工作区干净，HEAD 为 `a37b24882d3872a48a1a7dd7d1f6c267995b74e7`。共同祖先为 `a99ca3ca162b537ccdfb841ba89fec86a9af9c1a`。本地已取得 B 的 `bdaddf57ca2529038b8b2ab28ad28dcb5c7a652f` 和 `eb32e2d12c0a40291a5b0968111fbc50bbb643a7`。前者包含三个 Kotlin 文件的清理，后者仅新增原生对接回执。双方的变更路径无重叠。

对 B 相对共同祖先的完整增量运行 `git apply --check`，随后将其应用到工作区，包含二进制 Word 回执。此方式保留了 B 的全部四个文件增量，无合并提交。B 回执中较早记录的环境阻塞保留为历史。

## 本阶段行为

- `FrameAnalyzer.kt` 停止发出 `score`。其他帧字段保留。Flutter 相机监听处理预览恢复状态，不读取该字段，旧事件中的空值或数值会被忽略。
- `ShutterGate.kt` 和 `CompositionScorer.kt` 按 B 方案标为弃用。源码搜索确认无生产调用，历史算法测试保留。手动拍照仍走原有 CameraX 快门路径。光线、场景置信度、坐标及其他技术字段保留。
- `lib/main.dart` 删除照片分析的分数徽章、等级颜色、分数模型及旧分差对比请求。前后照片可直接对照，两边各自可选图、拍照、分析和查看非评分建议。旧联网分析的四种已知分级摘要前缀会被剥离，保留后续建议。小屏测试还验证了建议卡，背景由 Material 绘制以保留展开时的点击效果。
- `lib/local_mock.dart` 移除随机评分和虚构的“改善”对比，保留明确标记的离线演示建议。独立后端 `main.py` 仍向旧客户端提供评分、等级和旧对比接口，本轮保留后端源码及部署。Flutter 默认离线，旧联网分析只取非评分字段。
- 旧作品中的任意 metadata 继续按原结构读取。旧评分字段不会参加索引、原片／成片选取和渲染。无需批量迁移。历史报告、弃用模块和历史测试保留原有内容。

## 修改文件与验证范围

原生修改为 `FrameAnalyzer.kt`、`ShutterGate.kt`、`CompositionScorer.kt`，新增 B 的 `docs/W04_3_原生对接回执_A.docx`。Flutter 修改为 `client/lib/main.dart`、`client/lib/local_mock.dart`。新增 `client/test/score_cleanup_test.dart`，扩展 `camera_preview_page_test.dart`、`work_store_test.dart`。文档更新为 `client/README.md`、`client/android/README.md`、`client/lib/domain/README.md`、`client/HANDOFF_A.md` 和本报告。

新增三个测试覆盖离线 Mock、历史模型兼容以及 360×720 的选图、前后照片分析和建议展示。既有手动连拍测试加入无评分、空评分及数值评分三种帧消息。作品重载用例加入历史评分和独立成片。滤镜、组合编辑、相册、导出、生命周期用例保留。

## 后续事项（只读核查）

1. 编辑页工具可裁剪和调曝光、对比度、饱和度，当前没有拍后重新选择滤镜或调滤镜强度的独立入口。
2. 裁剪边界分别转为整数，正方形可能因取整相差 1 像素。
3. 重复编辑的正式渲染始终从作品原片开始，拍立得白边在一次渲染流程中添加一次。真机尚需用同一作品重复编辑复核。
4. 草稿按作品 ID 命名并校验归属。已有隔离测试保留，异常中断后的实际设备表现仍可补验。
5. 调试 APK 的取景点按坐标与回看数据复制入口受 `kDebugMode` 控制。是否进一步收纳调试入口留待后续审视。

本阶段保留 W04.3a-R1 已验收的导出主流程及其未测项目。

## 电脑端验证及安装包

| 检查 | 实际结果 |
| --- | --- |
| `flutter pub get` | 成功。依赖锁文件无变更。 |
| `flutter analyze` | 无问题。 |
| `flutter test` | 104/104 通过，比基线增加 3 项。 |
| `gradlew.bat :app:testDebugUnitTest --rerun` | 59/59 通过，0 失败、0 错误、0 跳过。 |
| `flutter build apk --debug --no-pub` | 成功。依赖已在本轮单独获取。 |
| APK 资源 | `film`、`ccd`、`instant` 各 17³ 组数据。包内 LUT、对应缩略图和滤镜目录与源码逐字节一致，LUT 摘要与目录匹配。 |
| APK 签名 | Android Debug v2 验证通过，与 W04.3a-R1 使用同一签名证书。 |

- 安装包为 `D:\ai-camera-mvp-backend\client\calibration\builds\w043b-1-debug.apk`，包名 `com.guangji.photoguide`，版本 `0.1.0 (1)`，minSdk 24，compileSdk 和 targetSdk 均为 36。
- APK SHA-256 为 `EAB2424CCD522BA59BC59EBCFF7455E586FA45DEF9750A1E825D090C8750411B`。签名证书 SHA-256 为 `2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1`。
- 上版 `w043a-r1-debug.apk` 的 SHA-256 仍为 `AD40FC5EC49E1914CEE673C718AA9A0C8227328EC7719FA6A877BF1039AF1458`。验证日志位于同目录的 `w043b-1-*.log`。

## B 真机复测

在荣耀 X50i+（Android 14）上覆盖安装 `w043b-1-debug.apk`，保留已有应用数据。先确认冷启动直接取景，手动连续拍照，切一次镜头和画幅，并验证滤镜及自定义强度。进入“照片分析”，分别给调整前、调整后选图或拍照并分析，确认两张照片和建议可见，页面无分数、评分徽章或分差，返回后预览可继续拍摄。打开一张旧作品及一张新作品，确认原片和成片可切换，再保存草稿、生成正式成片，验证保存原片、保存成片及同时保存两张。最后切到后台再返回，确认预览恢复。安装与设备表现待 B 实测。
