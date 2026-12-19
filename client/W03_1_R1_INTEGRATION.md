# W03.1-R1 原生实时滤镜接入（2026-12-19）

电脑端接入和打包完成；安装、实时视觉效果和 GPU 生命周期等待 B 真机确认。停在 W03.1-R1，不进入 W03.2。

## 提交关系与范围

开始时 A 分支 codex/a-w023-calibration 工作区干净，HEAD 为 d252e378006435ca4de830918487d5be9497f7b6。
确认该提交是 b017450 的祖先后，执行 git merge --ff-only b017450，成功快进到 b017450c096fd6195b428d8ba933913141caca3b。
完整纳入 B 的 e52e8ca、c280c61、636ae9d、64b7706、d2d5398、b017450 六个提交，包括早期正式资源、实时实现和 v2 对接文档。没有合并 main，没有推送。
本次 APK 使用上述 HEAD 加本报告列出的未提交接入修复；b017450 本身不包含这些后续本地修复。
已阅读 D:/QQFiles/W03_1_原生滤镜对接清单_A_v2.docx 和仓库三份要求的文档。

## 接入修复与文件

| 文件（相对 client） | 本轮修复 |
| --- | --- |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraBridge.kt | 修复 nullable renderedPath 写入 Map<String, Any> 的实际 Kotlin 编译错误；补齐顶层 strength；配方和预览应用标志按 requestId 固定；读取 controller 的有效配方；能力取决于实际 effect；暂存订阅前的滤镜回退事件。 |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt | GL 初始化/带 effect 绑定失败时用相同 ViewPort 和用例重新绑定原色；帧管线失败时清理旧会话并退回原色，回传新能力与恢复结果；禁用故障 effect，防止反复重试循环；原色在无 effect 时仍可确认。 |
| android/app/src/main/kotlin/com/guangji/photoguide/render/FilterPreviewEffect.kt | 等待 GL 初始化结果，失败关闭 processor 并交由原色回退。 |
| android/app/src/main/kotlin/com/guangji/photoguide/render/LutPreviewProcessor.kt | EGL config 明确支持 window+pbuffer；旧 Surface 完成回调只处理对应实例；销毁幂等并设置当前 context；shader 删除；GL 上传/绘帧检查；更新超时采用原子确认与回滚，防止超时请求之后悄悄生效；丢失 context 的关闭不抛出到线程。 |
| lib/camera/camera_preview_page.dart | 初始化、相机重绑后和重新打开滤镜栏时查询能力；查询序号防旧结果覆盖；重绑后重新确认选中滤镜；恢复事件刷新能力、session 和点按状态，恢复失败保留重试。 |
| lib/camera/filter_controller.dart | 校验 applied/previewApplied/applySequence/version/lastValid；失败使用原生 preservedLastValid/lastValid；无法确认恢复时保留未同步状态；能力撤销能覆盖在途选择；保留 150ms 防抖、串行最新请求、百分比换算。 |
| lib/camera/filter_panel.dart | 最近原片只用于原色，三种正式滤镜使用各自的正式缩略图。 |
| test/filter_controller_test.dart | 能力失败重查、非预览确认拒绝、原生 lastValid 恢复、能力撤销与在途请求、独立缩略图；更新替身为真实确认契约。 |
| test/camera_preview_page_test.dart | 更新原生确认替身，保留面板/滑杆不误触对焦、连续拍照等回归。 |
| test/work_store_test.dart | 两张照片的不同配方、强度、原片/空渲染路径及应用标志在持久化重载后仍逐张对应。 |
| android/app/src/test/kotlin/com/guangji/photoguide/render/FilterContractTest.kt | 新增 3 项：LUT 红轴最快与三线性插值、输入边界、正式目录默认配方。 |
| tool/verify_filter_assets.py | 原始字节 SHA-256、17³ 数量、有限数值、PNG、APK 打包字节一致性校验。 |

交接文档同步更新 HANDOFF_A.md、W03_1_FILTERS.md、W03_1_FILTER_NATIVE.md。
没有改动已有方向、裁切和对焦坐标公式；GL 使用 B 的 SurfaceOutput.updateTransformMatrix，不叠加 Flutter 镜像换算。
保留 B 的 PhotoRenderer，客户端本阶段不调用离线滤镜导出。

## 正式资源

| ID | 默认强度（原生 0..1） | LUT SHA-256 |
| --- | --- | --- |
| original | 0 | 无 LUT |
| film | 0.65 | 324ad15a223268de1d1f610dd9062d378e1c739d3f094efae103886e6fe71f87 |
| ccd | 0.60 | 17d269b8209816cfd839d6f39cf133255432d848b78a22ae62c21be462d1f4b9 |
| instant | 0.70 | 27663e6d6a7ab96c1307d6d2c2add4c347be67acded0281b52288b28347650d4 |

三个 assets/luts/*.cube 都是 17×17×17，各 4913 行有限 RGB 数值。原始文件 SHA-256 与 filters.json、Kotlin FilterCatalog、B v2 文档一致。
.gitattributes 的 -text 对三份 LUT 均生效，校验不进行换行符归一化。
pubspec.yaml 已声明 assets/filters/、assets/filters/thumbnails/、assets/luts/。
Flutter Image.asset 直接使用上述资源名；Kotlin 优先读取 flutter_assets/<资源名>，其次 Android 原生 assets。
最终 APK 中三个 LUT 和 film.png/ccd.png/instant.png 全部存在，且与工作区资源逐字节一致。详见 calibration/builds/w031-r1-assets.log。

只有原色在查询前可用；其他项必须 ready && previewSupported。查询失败保留原色，通过重新打开滤镜栏或重新启动会话再次查询。
强度 UI 0%..100%，发送原生 0..1；原色不显示强度条。成功显示必须有原生确认，非原色还要求 previewApplied=true。
FILTER_APPLY_FAILED/FILTER_NOT_READY/UNKNOWN_FILTER/INVALID_STRENGTH 使用共同 PlatformException 恢复路径。
保存原片及 requestId 对应的完整 filterRecipe；originalPath、renderedPath:null、recipeId/version、strength、filterAppliedToPreview、filterAppliedToCapture:false 均保留。回看原片没有滤镜属于本阶段预期。

## 电脑实测与日志

| 检查 | 实际结果 | 日志（calibration/builds/） |
| --- | --- | --- |
| flutter pub get | 成功；未升级依赖，提示有受现有约束限制的新版本 | w031-r1-pub.log |
| flutter test | 25/25 通过 | w031-r1-test.log |
| flutter analyze | No issues found | w031-r1-analyze.log |
| flutter build apk --debug | 成功，CameraX 1.4.1 的 CameraEffect/SurfaceProcessor 与 GL 实现编译通过 | w031-r1-build.log |
| :app:testDebugUnitTest（首次接入） | 19 项，18 通过、1 失败；新增滤镜 3/3 通过，几何 4/4 通过；后续修正见下文 | w031-r1-native-tests.log、w031-r1-native-summary.log |
| 源码/APK 资源检查 | 3 LUT + 3 独立缩略图完全匹配 | w031-r1-assets.log |
| apksigner verify --verbose --print-certs | exit 0，v2=true，Android Debug | w031-r1-signature.log |
| aapt dump badging | com.guangji.photoguide；0.1.0(1)；compile/target 36；min 24 | w031-r1-package.log |

首次接入时的原生失败：CompositionScorerTest.scoreIsClampedTo0To100，预期 100，实际 60。当时测试和 CompositionScorer 相对 A 的 d252e37 均未变化，原生任务返回 1。后续按用户要求检查 client/lib/domain/README.md 的正式评分约定，确认生产算法符合规则，错误在该测试的满分预期：满幅主体且 roll=90° 得到 P=1、M=0、H=0，总分应为 60。

### 遗留测试修正复验（2026-12-19）

本轮仅修改 CompositionScorerTest.kt 和交接文档，没有改动生产评分算法或前轮未提交的滤镜联调源码。没有删除/跳过失败测试，也没有放宽断言：

- 旧用例重命名为 centeredFullFrameSubjectWith90DegreeRollScores60，精确断言 score=60 和 parts=(1,0,0)。
- 新增 centeredSubjectWithSufficientMarginsAndNoRollScores100：主体框 (0.25,0.25,0.75,0.75)、目标中心 (0.5,0.5)、roll=0，精确断言 100 和 parts=(1,1,1)。
- 新增 distantEdgeSubjectWith90DegreeRollScoresZero：主体框 (0,0,0.1,0.1)、目标中心 (0.5,0.5)、roll=90°，精确断言 0 和 parts=(0,0,0)。
- 新增有效输入评分范围验证：5 个非退化主体框 × 4 个目标位置 × 9 个横滚角，共 180 组合，均要求非 null、评分在 0..100、三个分量有限且在 0..1，并确保实际覆盖 0 和 100。
- 保留既有 88 分公式样例与缺少主体返回 null 的测试。

| 本轮命令 | 实际结果 | 日志（calibration/builds/） |
| --- | --- | --- |
| :app:testDebugUnitTest | 22/22 通过，0 failures/errors/skipped；评分 6/6、滤镜 3/3、几何 4/4 | w031-r1-testfix-native-tests.log、w031-r1-testfix-native-summary.log |
| flutter test | 25/25 通过 | w031-r1-testfix-test.log |
| flutter analyze | No issues found | w031-r1-testfix-analyze.log |
| flutter build apk --debug | 成功，仅写默认 build/app/outputs/flutter-apk/app-debug.apk | w031-r1-testfix-build.log |

四条命令退出码均为 0，记录见 w031-r1-testfix-results.log。首次接入日志保留。本轮没有复制或覆盖已发送 B 的 calibration/builds/w031-r1-debug.apk；执行前后 SHA-256 均为 7E9F0D331CC0F216ED4C3A5D5F76D5BCA0B1F8CD035293E06EDEE91728EAE500，不需要 B 更换真机测试基线。仍未提交或推送，不进入 W03.2。
Gradle 另提示已有 deprecated features 与 Gradle 10 不兼容，本轮未升级构建插件。
Flutter 3.50.1 stable / Dart 3.14.0（w031-r1-flutter-version.log）；AGP 9.3.1、Kotlin 2.4.20 取自 android/settings.gradle.kts；CameraX 1.4.1 取自 app/build.gradle.kts 并实际构建。
继续使用 D:/DevTools/flutter、Android/Sdk、PubCache、GradleCache 和现有 D 盘 JDK 17；未安装新工具。资源校验使用现有 NDK 附带 python.exe。

## 交付 APK

- 新包：calibration/builds/w031-r1-debug.apk。
- SHA-256：7E9F0D331CC0F216ED4C3A5D5F76D5BCA0B1F8CD035293E06EDEE91728EAE500。
- 签名证书 SHA-256：2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1。
- 上一版 calibration/builds/w031-debug.apk 保留，SHA-256 为 09BC637475F297335E0FC2BA5FE9CE4F3E848E7D11A33BEB10869621822AF1C6。
- APK、构建日志和缓存受原有 .gitignore 排除；没有提交或推送本轮接入改动。

## 可直接发给 B

请使用 A 本次发出的 w031-r1-debug.apk（W03.1-R1，包名 com.guangji.photoguide），在荣耀 X50i+ / Android 14 安装确认；A 未连接手机。启动应直接取景，点底部“滤镜”打开栏，核对原色/胶片/CCD/拍立得独立缩略图。资源和 GL 就绪后后三项应可点；未就绪时重新开一次滤镜栏查询。分别选择后三种并调 0%/默认值/100%，确认实际实时画面变化，快速来回选后最终选中与画面一致，再点原色恢复。展开面板连拍两张，点击最近照片回看并复制各自 JSON，核对不同 requestId、原片路径、配方/强度和 filterAppliedToPreview，filterAppliedToCapture 应为 false、renderedPath 为 null（目前只存原片和配方）。保持某个滤镜，依次测切镜、三画幅、横竖屏、进入照片分析再返回、回看再返回、退出重进，检查无黑屏、旧帧、反向镜像或对焦偏移；闪光/曝光/变焦/点按对焦/连续拍摄仍可用，滤镜和滑杆不能误触对焦。若设备出现 GL/资源失败，回报失败提示与原色预览/快门能否继续使用；需要可控故障注入时由 B 原生测试环境验证，不把正常设备未遇到故障当作回退实测通过。请发截图/录屏及两张对应 JSON。旧构图评分测试已按正式公式修正并补充边界测试，原生22/22通过，生产算法和已发APK未变，不需要换包。本轮只验收 W03.1-R1 实时滤镜；坐标 ≤3% 和前摄六组校准保留原有待验状态。
