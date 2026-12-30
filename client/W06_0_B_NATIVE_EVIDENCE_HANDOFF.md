# W06.0 B 侧原生证据实现回执

**分支** `codex/b-w060-native-evidence`；**基线** `35c63a3c06eefc2e1815a0142072e4de1af60e4c`；**代码提交** `c25f2689aecab30f8f1286117d9066cfc96a99cb`。本分支只做原生实现，未改 Flutter 解析/导出；未合并 A 分支或 main。

## ① 修改文件

| 文件 | 变更 |
| --- | --- |
| `client/android/app/build.gradle.kts` | 开启 `buildFeatures.buildConfig`，供 Debug 诊断读取 `BuildConfig.DEBUG` |
| `client/android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionRuntime.kt` | 成功推理路径构建根级 `debug`；同一 Pose 结果派生业务有效点和诊断点；不改调度 |
| `client/android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionProtocol.kt` | `result`/`VisionEventPublisher.result` 增加可选 `debug`；生产 v1 字段不变 |
| `client/android/app/src/main/kotlin/com/guangji/photoguide/vision/VisionDiagnostics.kt` | 新增原始点模型、0.5 门槛和四种 `pointState`、Debug 点构造 |
| `client/android/app/src/test/kotlin/com/guangji/photoguide/vision/VisionDiagnosticsTest.kt` | 新增 5 个诊断单测 |
| `client/test/fixtures/w06_0_debug_vision_results.json` | 两份完整合成 `vision.result`（非真机数据） |
| `client/W06_0_B_NATIVE_EVIDENCE_HANDOFF.md` | 本回执 |
| `docs/W06_0_原生证据实现回执_A.docx` | Word 版实现回执 |

## ③ 最终诊断字段结构

仅在 Debug 构建、且推理成功发布时，`vision.result` 根对象增加：

```json
"debug": {
  "points": [
    {
      "name": "nose",
      "valid": true,
      "x": 0.45,
      "y": 0.26,
      "inFrameLikelihood": 0.97,
      "pointState": "valid"
    }
  ]
}
```

- `debug.points` 固定按 17 个契约名称顺序输出，每点始终包含六个键。
- `valid` 仅表示 W05 的 `inFrameLikelihood >= 0.5` 且坐标有限；与生产 `subjects[].keypoints[].valid` 一致。
- `x/y` 是未镜像 upright crop 的归一化原始坐标；保留有限低值点和出界坐标；缺失或非有限坐标时为 `null`。
- `inFrameLikelihood` 保留 ML Kit 原值（包括低于 0.5）；无法取得时为 `null`。
- `pointState`：
  - `valid`：点存在、坐标有限、likelihood ≥ 0.5；
  - `belowThreshold`：点存在、坐标有限、likelihood < 0.5（或未能取得阈值通过）；
  - `missing`：ML Kit 没有返回该 `PoseLandmark`（或没有 pose）；
  - `invalidPosition`：点对象存在，但 position 为空或含非有限值。
- `subjects=[]` 时仍可带完整 `debug.points`；`inferenceFailed` 等非成功结果不带 debug。
- 生产 v1 的 `subjects[].keypoints` 仍不发布 likelihood、不给 `valid=false` 点坐标；旧解析器忽略未知 `debug` 字段。

## ④ 完整合成 JSON 样例

完整样例在 [w06_0_debug_vision_results.json](test/fixtures/w06_0_debug_vision_results.json)，包含两份事件：

1. `status=partial`：正常有效点、低概率点（`leftEar`，0.31）、缺失点（`rightEar`）、非有限坐标点（`leftWrist`，`invalidPosition`）和出界有效点（`rightWrist`）。
2. `status=ok` 且 `subjects=[]`：17 个点均在 0.5 以下，业务无主体，但根级 `debug.points` 完整保留。

可用 Flutter 侧临时解析器或后续 Debug 证据集成直接读取；生产解析器应忽略 `debug`。

## ⑤ 原生电脑测试结果

**已运行纯 JVM 逻辑测试：17/17 通过，0 失败。**

- 编译：Kotlin 2.4.20（与项目声明一致），JVM target 17，JDK 27；对纯 UI 无关的 `VisionGeometry`、`VisionProtocol`、`VisionDiagnostics`、`VisionFrameAdmission`、`VisionFrameFreshness` 及测试源码用 `SystemClock` 测试桩编译。
- 运行：JUnit 4.13.2，测试类包括新增 `VisionDiagnosticsTest`（5 项）以及现有 `VisionContractTest`、`VisionFrameAdmissionTest`、`VisionFrameFreshnessTest`、`VisionWireFixtureTest`，合计 **OK (17 tests)**。
- 新测试覆盖：低概率点、缺失点、非有限坐标、全无效点、全缺失点、0.5 边界、出界有效点，以及 debug 开关前后业务字段不变。
- **未运行** Android Gradle `./gradlew :app:testDebugUnitTest` / APK / 真机：当前环境没有 Flutter、Android SDK 或 adb（A 文档中的 D 盘工具目录在本环境不存在）。测试桩仅替身 `android.os.SystemClock`，不代表 Android 框架或 ML Kit 运行时测试。请 A 在其构建环境补跑 native Gradle 测试。

## ⑥ 已知限制和性能风险

- Debug 数据只在 Debug 构建由 `BuildConfig.DEBUG` 开启；Release 不输出。编译期需要 AGP 开启 `BuildConfig`，本分支已补 `buildFeatures.buildConfig = true`。
- 只对成功发布的推理结果输出；推理/预处理失败不输出 debug。当前不保存历史缓冲，B 不写文件、不写日志、不上传；由 A 的 Debug 触发证据缓冲决定保留范围。
- 诊断点复用同一 Pose 结果，无额外 ML Kit 推理、无 Bitmap 复制；但每帧成功结果会额外构建 17 个点对象并增加 JSON 字段，属于 Debug 构建的少量分配/编码开销。Release 不构建 debug 对象，但共享 raw 点政策仍有一次 17 点中间列表分配（原本已遍历 17 点）。
- `inFrameLikelihood` 是点是否在画幅内的模型估计，不是遮挡可见度/坐标可信度；缺失或被 ML Kit 丢弃的点不能补造。
- `frameReceivedAtMs` 沿用现有语义（VisionRuntime.onImage 的 elapsedRealtime 收帧），不新增 Analyzer 入口时间；`capturedAtMs` 仍未提供。
- `pointState` 的 position 非有限判定以有限性为准；没有原始点对象时不能得到 likelihood/坐标。
- 没有真实设备样本、APK 验证或热态帧率；本回执中的 JSON 为合成样例。

## 代码索引

- 成功路径 debug 接入：`VisionRuntime.kt:434-467`
- 原始点映射：`VisionRuntime.kt:552-569`
- 门槛/状态/诊断点：`VisionDiagnostics.kt`
- 协议可选字段：`VisionProtocol.kt:96-124, 174-200`
- 业务有效点仍由同一 0.5 门槛产生：`VisionPointPolicy.validPoints`
