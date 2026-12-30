# W06.0-C · 原生人体证据集成

## 基线与范围

A 分支 `codex/a-w023-calibration` 从共同基线 `35c63a3c06eefc2e1815a0142072e4de1af60e4c` 本地快进到 B 的完整提交 `7fb37356b3c5e55db56437912e314fd143401466`。GitHub B 分支确认指向该提交。原生代码提交 `c25f2689aecab30f8f1286117d9066cfc96a99cb` 位于同一祖先链。检查了八个文件的变更范围、Kotlin、Gradle、两份合成事件和交接文档。A 集成过程中未修改 B 的 Kotlin、Gradle 或 fixture。

A 侧改动包括 `vision_event.dart`、`vision_event_parser.dart`、`vision_session_controller.dart`、`guidance_evidence_recorder.dart`、`vision_diagnostics_panel.dart`。新增跨端专项 `w060_native_evidence_test.dart`，扩展 `guidance_eligibility_test.dart` 和 `camera_preview_page_test.dart`。另更新本报告、B 真机清单草案及 `HANDOFF_A.md`。

## 诊断契约与导出

| 位置 | 结构与处理 |
| --- | --- |
| `vision.result.debug.points` | Debug 成功结果的可选字段。独立不可变模型保存契约点名、`valid`、`x/y`、真实 `inFrameLikelihood` 和原生 `pointState`。 |
| `pointState` | 原样保留 `valid`、`belowThreshold`、`missing`、`invalidPosition`。概率缺失保持未知。有限归一化坐标即使出界也保留。 |
| 局部异常 | 按 17 个契约点名校验。重名两条均丢弃，未知名称、类型不符和未知状态的条目丢弃。非法坐标对、非法概率置空，保留该点可安全解析的字段。超量或错误容器整块降级。 |
| `guidanceEvidence.records[].frames[]` 及关联撤销帧 | `pointSource=nativeDebug` 时使用解析成功的原始行，并以 `nativeDebugPointCount`、`nativeDebugIssues` 说明完整性。原生块缺失或没有可用行时退回同一帧的 `businessKeypoints` 或 `unavailable`，概率不补造。 |
| 文件与复制 | 系统文档选择器保存完整证据。完整复制与摘要仅增加证据统计，`currentResult` 保持原有业务结构。文件沿用选择器打开前冻结、移除原生会话 UUID 的路径。 |

每个原始样本绑定当前帧和其几何。位置和全身各自贡献帧、12 组容量与覆盖、轮次隔离以及既有取消原因继续沿用。轮次和会话别名在组内共享，通过 `geometryId / frameId / tMs / nativeReceiveOffsetMs` 关联。空主体、全低概率的新帧可作为真实撤销证据保留 17 个原生点。由定时器、切镜、几何与后台导致的撤销，只有撤销记录，无观测帧。导出不保存图像、身份或设备标识。

生产业务 `valid=false` 仍禁止带非空坐标。姿态判断、资格与准入只读生产字段，同一输入带或不带 Debug 字段的业务结果一致。原生 0.5 门槛、450 ms 有效期、2 帧／220 ms、3 帧／300 ms、350 ms 相邻间隔、几何及 C1 推理调度均未调整。正式人体引导固定关闭，未引入几何规则。

## 电脑验证

- 使用 D 盘 Flutter、Android SDK、JDK 17、Gradle／Pub 缓存和临时目录。执行 `flutter pub get` 成功，依赖锁文件未改动。
- `flutter analyze --no-pub` 无问题。视觉、协议、诊断和相机专项 `flutter test --no-pub --reporter expanded <专项>` **113/113**。实际解析 B 提供的两份事件，验证 17 点、出界与低值点、无效位置及缺失、隔离、逐帧绑定、撤销、轮次、缓冲和快照冻结。
- 在 `client/android` 执行 `.\gradlew.bat :app:testDebugUnitTest` **81/81**，0 失败、0 错误、0 跳过。5 项 B 新增诊断测试包含在内。Android 工程实际编译了 `VisionRuntime.kt`、`VisionProtocol.kt` 与 `VisionDiagnostics.kt`。生成的 Debug `BuildConfig` 在 `com.guangji.photoguide`，`DEBUG=true`。生产分支在 `BuildConfig.DEBUG` 为假时不创建和发送 Debug payload。B 实现共享的 17 点中间列表在原生成功路径仍存在。
- `.\gradlew.bat :app:generateReleaseBuildConfig` 成功，检查生成的同 namespace Release 类为 `DEBUG=false`，未构建 Release APK。Gradle 任务有 Gradle 10 弃用提示，未影响本次实际构建。
- 默认并发 `flutter test --no-pub --reporter expanded` 两轮均 224/225，失败项均为前阶段观察过的 `filter_output_test.dart` 中 `export reports result and deduplicates taps, fail=true`，报出测试注入的 `Bad state: disk full`。B 归档副本单独执行滤镜文件三次均 7/7，未复现。当前工作区 `flutter test --no-pub --reporter expanded --concurrency=2` 最终 **225/225**。没有修改该测试或滤镜／作品导出代码。相机回看超时本阶段未出现。
- 电脑合成的满容量样例使用 12 个确认组、各组 17 点确认及撤销帧和概率。证据区块 **161,681 字节**，普通 240 条与关键 192 条同时填满时，完整系统文件导出 **271,899 字节**。真机文件大小与场景和覆盖情况有关。

## 独立 Debug APK

| 核验项 | 结果 |
| --- | --- |
| 构建 | `flutter build apk --debug --dart-define=VISION_BUILD_STAGE=W06.0-C` 成功，原始输出为 `client/build/app/outputs/flutter-apk/app-debug.apk`。 |
| 交付副本 | [w060-c-debug.apk](calibration/builds/w060-c-debug.apk)，`D:\ai-camera-mvp-backend\client\calibration\builds\w060-c-debug.apk`，**199,842,071 字节**。 |
| APK SHA-256 | `B28A8D92A6A7C5342AEAE87644E6FD75D648A452E01CA2FCE56ADCDE358CBA50` |
| 包和签名 | `com.guangji.photoguide`，Debug，`0.1.0 (1)`，min SDK 24、target SDK 36，`MainActivity`。`apksigner verify` 确认 v2，证书 SHA-256 与 C1 完全一致，为 `2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1`。 |
| 资源和权限 | 两个 ML Kit TFLite、三个 LUT、缩略图和滤镜清单逐项核对 SHA-256，与 C1 一致。Flutter 资源清单存在。相机及整份权限清单与 C1 一致。APK 对齐检查通过。 |
| 阶段标记 | Debug kernel 包含 `W06.0-C`。Dart 诊断通过 `String.fromEnvironment('VISION_BUILD_STAGE')` 读取并导出 `buildStage`。 |

默认构建使用不同的本机 Debug 密钥，临时 Gradle 签名参数复建仍选择默认密钥。最终用 Android SDK `apksigner` 对阶段副本应用已核对的 C1 Debug v2 签名。486 个非签名内容条目与原始构建逐项 SHA-256 一致。签名配置和密钥均未写入仓库。C1 历史包 SHA-256 复核仍为 `A74A3105A9DDAAB7228C778A1204801AC0BBB3035F931F5201EBE7A5898E2D4A`。

## 真机待验

C3 五次误确认仍缺真实异常帧和参与确认帧的原始数据。P1 仍阻塞正式人体引导。Debug 每个成功结果增加点表分配和事件通道传输，手动保存会同步编码有界证据。真机安装、启动、运行时 `buildStage`、模型真实返回、证据到达、手机文件保存、热态及与 C1 的性能对照均待复验。真机步骤见 [B 测试清单草案](W06_0C_B_DEVICE_CHECK.md)。
