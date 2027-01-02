# 光迹 Android · B 同学与 A 同学对接清单

> 版本：v1.0  
> 日期：2026-12-04  
> 仓库：<https://github.com/6wxdx66/ai-camera-mvp-backend>  
> 代码提交：`63bf0b8`  
> 基线提交：`484d955`  
> 适用平台：Android 真机 / Flutter

---

## 0. 一句话结论

B 已经把 **CameraX 原生相机、构图评分、光线判断、多人跟踪、姿势角度、自动抓拍资格和 Flutter 桥** 推到仓库。

A 现在要做的不是重写，而是：

1. 把 `client/android` 里的 Kotlin 原生层合入自己的 Flutter Android 工程；
2. 补 Manifest、Gradle 依赖和 MainActivity；
3. 在 Android 真机上跑通“打开预览 → 拍照 → 返回 JPEG 路径”；
4. 把真机结果和错误日志回传给 B。

> 当前仓库的 `client/` 仍是手册基线里的 drop-in 结构，不是带 Gradle wrapper 的完整 Android 工程。A 的 Flutter 工程负责提供 Android 宿主。

---

## 1. 仓库与目录

仓库：

```text
https://github.com/6wxdx66/ai-camera-mvp-backend
```

关键目录：

```text
client/
├── lib/
│   ├── main.dart                 离线 Mock 主界面 + CameraX 实拍入口
│   ├── local_mock.dart           三组离线场景
│   ├── camera/
│   │   └── camera_preview_page.dart
│   ├── native/
│   │   └── camera_bridge.dart    Flutter MethodChannel / EventChannel
│   └── domain/
│       └── README.md             场景/规则/评分约定
├── assets/
│   ├── rules/composition_rules.json
│   ├── filters/filters.json
│   ├── pose/templates.json
│   └── models/README.md
├── android/
│   ├── README.md                 接入步骤 + 12 周完成度
│   ├── AndroidManifest.permissions.xml
│   └── app/src/main/kotlin/com/guangji/photoguide/
│       ├── MainActivity.kt
│       ├── camera/
│       ├── render/
│       ├── vision/
│       └── shutter/
└── pubspec.yaml
```

---

## 2. 责任边界

| 事项 | B 负责 | A 负责 |
| --- | --- | --- |
| CameraX 预览、拍照、原片路径 | 是 | 合入工程并真机验证 |
| 对焦/曝光/变焦/闪光原生控制 | 是 | 接 UI 控件 |
| 构图评分、光线、姿势、跟踪规则 | 是 | 展示层消费事件 |
| Flutter MethodChannel/EventChannel | 是 | 确认参数与回调 |
| Flutter 页面/导航/权限 UX | 提供参考页 | 最终 UI 与状态机 |
| Android 宿主、包名、Gradle | 提供原生源码和依赖说明 | 维护实际工程 |
| 真机安装、APK 签名、设备矩阵 | 提供代码 | 打包和签收 |
| 模型许可与二进制 | 接口 | 提供模型与许可 |

---

## 3. A 的接入步骤

### 3.1 拉最新代码

```bash
git pull
```

确认提交：

```text
63bf0b8 feat(android): add CameraX native layer and rule engines
```

### 3.2 确认包名

B 的原生代码使用：

```text
com.guangji.photoguide
```

如果 A 的工程包名不同，必须同时修改：

- Kotlin 文件的 `package` 行；
- 目录路径；
- `MainActivity` 的 Manifest 声明。

### 3.3 复制 Kotlin 原生层

把：

```text
client/android/app/src/main/kotlin/com/guangji/photoguide
```

复制到 A 的工程：

```text
android/app/src/main/kotlin/com/guangji/photoguide
```

不要覆盖 A 自己的业务页面；只合入这个包。

### 3.4 合并 Manifest 权限

把 `client/android/AndroidManifest.permissions.xml` 合入：

```text
android/app/src/main/AndroidManifest.xml
```

至少包含：

```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-feature
    android:name="android.hardware.camera.any"
    android:required="true" />
<uses-permission android:name="android.permission.INTERNET" />
```

> 离线 Mock 模式只需要 CAMERA。INTERNET 只有切回 HTTP 后端时才需要。

### 3.5 加 Gradle 依赖

在 `android/app/build.gradle` 中加：

```groovy
android {
    compileSdk 35

    defaultConfig {
        minSdk 24
        targetSdk 35
    }

    compileOptions {
        sourceCompatibility JavaVersion.VERSION_17
        targetCompatibility JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation "androidx.camera:camera-core:1.4.1"
    implementation "androidx.camera:camera-camera2:1.4.1"
    implementation "androidx.camera:camera-lifecycle:1.4.1"
    implementation "androidx.camera:camera-view:1.4.1"
    implementation "androidx.exifinterface:exifinterface:1.3.7"
    testImplementation "junit:junit:4.13.2"
}
```

### 3.6 合入 MainActivity

A 的 `MainActivity` 需要注册：

- `CameraBridge`
- `CameraPreviewFactory`
- `guangji/camera_preview` PlatformView

参考：

```kotlin
override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val bridge = CameraBridge(
        activity = this,
        messenger = flutterEngine.dartExecutor.binaryMessenger,
        lifecycleOwner = this,
    )
    cameraBridge = bridge
    flutterEngine.platformViewsController.registry.registerViewFactory(
        CameraPreviewFactory.VIEW_TYPE,
        CameraPreviewFactory(bridge),
    )
}
```

如果 A 已经重写了 `configureFlutterEngine`，只合并这一段，不要整文件覆盖。

### 3.7 确认 pubspec

`client/pubspec.yaml` 已包含：

```yaml
dependencies:
  permission_handler: ^11.3.1

flutter:
  assets:
    - assets/rules/
    - assets/filters/
    - assets/pose/
    - assets/models/
```

A 的工程需要同步这些依赖和 assets。

### 3.8 运行

```powershell
flutter doctor -v
adb devices -l
flutter pub get
flutter run
```

App 首页的“调整前/调整后”卡片里会出现：

```text
CameraX 实拍（原生）
```

点开 → 允许相机权限 → 预览 → 快门 → 返回 JPEG 路径。

---

## 4. Flutter ↔ 原生契约

### 4.1 Channel

```text
MethodChannel: guangji/camera
EventChannel:  guangji/camera/events
PlatformView:  guangji/camera_preview
```

Dart 封装：

```text
client/lib/native/camera_bridge.dart
```

### 4.2 方法

| 方法 | 参数 | 返回 |
| --- | --- | --- |
| `start` | `lens`、`targetRotation` | `sessionId`、能力表 |
| `stop` | 无 | `null` |
| `capture` | `requestId` | `path`、`width`、`height`、`recipeId` |
| `setControls` | `zoom`、`exposure`、`flash`、`focusX`、`focusY` | `null` |
| `setFilter` | 滤镜 recipe | 规范化 recipe |
| `renderPhoto` | `inputPath`、`recipe` | 成片路径、宽高 |

### 4.3 `start` 能力表

```json
{
  "sessionId": "uuid",
  "hasFlash": true,
  "minZoom": 1.0,
  "maxZoom": 8.0,
  "exposureMin": -12,
  "exposureMax": 12,
  "previewWidth": 1080,
  "previewHeight": 1920,
  "captureWidth": 3000,
  "captureHeight": 4000
}
```

### 4.4 `capture` 返回

```json
{
  "requestId": "req_...",
  "sessionId": "uuid",
  "path": "/data/user/0/<包名>/files/captures/req_....jpg",
  "width": 3000,
  "height": 4000,
  "reused": false,
  "recipeId": "original",
  "recipeVersion": 1
}
```

- 同一 `requestId` 重复调用返回同一路径，`reused=true`。
- 写盘先写 `.tmp`，成功后 rename，避免半张文件。
- 原片在应用私有目录，不写公共相册。

### 4.5 事件

EventChannel 当前每 500ms 发送：

```json
{
  "type": "frame",
  "source": "camera",
  "brightness": 128,
  "contrast": 96,
  "width": 640,
  "height": 480,
  "scene": "unknown",
  "subjects": [],
  "score": null,
  "timestampMs": 123456
}
```

后续扩展字段：

- `scene_label`
- `confidence`
- `subjects[].trackId/box`
- `composition.score/ruleId/target`
- `lighting.type/confidence`
- `pose.templateId/matched`

### 4.6 错误码

| 错误码 | 含义 |
| --- | --- |
| `PREVIEW_NOT_READY` | AndroidView 还没创建 |
| `SESSION_ACTIVE` | 已有 live 会话 |
| `CAMERA_NOT_AVAILABLE` | 当前镜头不可用 |
| `CAPTURE_NOT_READY` | 相机未完成绑定 |
| `CAPTURE_BUSY` | 上一张还没结束 |
| `SESSION_CHANGED` | 拍照回调前会话已切换 |
| `INPUT_NOT_FOUND` | renderPhoto 输入文件不存在 |
| `DECODE_FAILED` | 图片解码失败 |
| `RENDER_FAILED` | 静态渲染失败 |

---

## 5. 12 周手册完成度

| 周 | 内容 | 当前状态 |
| --- | --- | --- |
| 1 | CameraX 预览、ImageCapture、私有目录 JPEG | 基线完成，待真机 |
| 2 | 对焦/测光、曝光、变焦、闪光 | 原生方法完成，待 UI 和真机 |
| 3 | GPU 滤镜、静态成片 | EXIF+色彩矩阵基线完成，LUT/颗粒/边框待接 |
| 4 | 四类场景模型 | 接口完成，TFLite 模型未包含 |
| 5 | 构图评分 | 公式完成 + JUnit 测试 |
| 6 | 生命周期、断网、干净安装 | 部分完成，待真机 |
| 7 | 姿势模板 | 角度/可见度基线完成 |
| 8 | 多人跟踪 | IoU 跟踪基线完成 |
| 9 | 光影判断、自动抓拍 | 光线规则 + ShutterGate 完成；倒计时未接 |
| 10 | 性能测量 | 待真机 |
| 11 | 误判回归 | 待真机样本 |
| 12 | release APK、签名、哈希 | 待 A 的 keystore 和 Flutter 环境 |

---

## 6. 真机验收清单

### 第 1 周

- [ ] `flutter doctor -v` 无红叉
- [ ] `adb devices -l` 能看到真机
- [ ] 允许相机权限后能看到预览
- [ ] 按快门后返回非空 JPEG 路径
- [ ] JPEG 方向可辨、不是 0 字节
- [ ] 退出取景页再进入，不报相机占用
- [ ] 拒绝权限时有可操作提示

### 第 2 周

- [ ] 点按画面对焦
- [ ] 曝光补偿不越界
- [ ] 变焦不越界
- [ ] 闪光开关生效
- [ ] 前后摄切换失败能恢复旧输入
- [ ] 横竖屏切换后预览比例正确

### 第 5 周

- [ ] 固定分项 `0.8 / 1 / 1` 得到 88 分
- [ ] 无主体返回 `null`，不是 0 分
- [ ] 同图同配置结果可复现
- [ ] 左/右方向提示与目标一致

### 第 8 周

- [ ] 双人移动后 trackId 不持续错指
- [ ] 人数不齐不宣告达标
- [ ] 交叉遮挡时能标记不可靠

### 第 9 周

- [ ] 逆光样本给出 backlight
- [ ] 侧光样本给出 side
- [ ] 顶光样本给出 top
- [ ] 同一 requestId 只产生一张作品
- [ ] 取消/超时零张
- [ ] 手动接管后不重复触发

---

## 7. A 需要回传给 B 的信息

请按下面格式发：

```text
包名：
Flutter 版本：
Dart 版本：
Android Gradle Plugin：
Kotlin 版本：
compileSdk / minSdk / targetSdk：
测试机型 / Android API：
flutter doctor -v 结果：
adb devices -l 结果：
首拍是否成功：
JPEG 路径：
错误日志（最后 30 行）：
```

如果 Gradle 报错，请附：

- `android/app/build.gradle`
- `android/build.gradle`
- `android/settings.gradle`
- 完整错误栈

---

## 8. 不要做的事

- 不要把整个 `client/android` 覆盖 A 的 `android/` 目录，只合入原生包和配置。
- 不要整文件覆盖 A 的 `MainActivity.kt`，只合并 `configureFlutterEngine`。
- 不要把 release keystore、`key.properties`、口令提交到仓库。
- 不要把 `.tflite` 模型直接提交到仓库，先确认许可和 SHA-256。
- 不要把 `PhotoRenderer` 的 CPU 色彩矩阵当成最终 GPU LUT。
- 不要在没有真机验证时宣告“安卓已完成”。

---

## 9. 可直接发给 A 的消息

```text
A，Android 代码基线是 63bf0b8。

Android 原生层在：
client/android/app/src/main/kotlin/com/guangji/photoguide

接入步骤看：
client/android/README.md

请先做第 1 周验收：
1. 把原生包合入你的 Flutter 工程
2. 合并 CAMERA 权限
3. 加 CameraX/ExifInterface 依赖
4. 合入 MainActivity 的 configureFlutterEngine
5. flutter pub get && flutter run
6. 打开“CameraX 实拍（原生）”，拍一张，返回 JPEG 路径

把包名、Flutter/AGP/Kotlin 版本、机型/API、flutter doctor -v、
adb devices -l 和首拍结果发我。报错就发最后 30 行日志。
```

---

## 10. 相关文件

- [Android 接入说明](android/README.md)
- [CameraBridge.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraBridge.kt)
- [CameraController.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt)
- [CompositionScorer.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/CompositionScorer.kt)
- [Flutter CameraBridge](lib/native/camera_bridge.dart)
- [CameraPreviewPage](lib/camera/camera_preview_page.dart)

## 2026-12-08 W01.3 真机回执（B）
设备：荣耀 X50i+，Android 14。B 确认以下四项通过：
- 冷启动直接取景并连续拍摄。
- 缩略图打开原片后返回继续拍。
- 强行停止再启动仍可打开同一原片。
- 照片分析页拍照后正确回传。
其余未报告的异常场景保留原状态，不视为通过。

## 2026-12-08 W02.2 真机观察回执（B）
荣耀 X50i+，Android 14：本轮发给 B 的四项真机检查均通过（前后摄中心/四角、裁切镜像与横竖屏位置、连续点两处、相机控件不误触）。这是 B 的真机观察结果；原生仍未返回 isFocusSuccessful，不作为自动对焦成功状态证明。其余未报告场景保持原状态。

W02.3 电脑端校准材料见 calibration/W02_3.md；第 2 周结论等待 B 的 12 组合数据后再更新。

## W02.3 校准包（2026-12-08）
实际逐文件纳入 B 提交 ad2410e9e1b57283ff96b6d4e44bc54af33dd07b：CameraBridge.kt、CameraController.kt、CameraModels.kt、Flutter camera_bridge.dart，另保留 B ruler.svg/ruler_overlay.dart 与校准表。Flutter 取景页按 B 的比例容器/重绑行为合并，保留 A 的默认相机首页、控件、保存与最近照片。原生保留 A 的 startGeneration 取消旧启动修复。
包：calibration/builds/w023-ad2410e-debug.apk；构建日志 w023-build.log；metadata 测试日志 w023-metadata-tests.log；签名检查 w023-apk-check.log；实际插件版本 w023-versions.log。
包名 com.guangji.photoguide，versionName 0.1.0 / versionCode 1，compileSdk/targetSdk 36，minSdk 24（aapt 实测）；Flutter 3.50.1（flutter --version），AGP 9.3.1 / Kotlin 2.4.20（Gradle 实际插件 JAR）。debug v2 签名通过，安装待 B 真机确认。
手机操作：右侧画幅按钮循环 4:3→1:1→16:9；切镜在右下。debug 右侧复制图标复制点按数据，依次点 A/B/TL/TR/BL/BR；数据含预览本地逻辑像素、归一化坐标、DPR、镜头、画幅、方向。每张照片 metadata 含截至拍摄时的点按快照。缩略图打开原图，右上“复制本次拍摄数据”复制与该 requestId 对应的 JSON；旧记录缺数据时只提示、不影响回看。
保留 B 原生 metadata 原值（含 normalized_capture）；cropRect=(0,0,1,1)、镜像标志和矩阵是 B 的实现约定，不作为12组实测结论。B 当前 JPEG→预览矩阵未显式含前摄镜像项，需真机按约定核对。JSON missingFields 标注未返回项；不会补造原生数据。
标尺：client/assets/ruler.svg；回填表：client/android/W02_3_CALIBRATION.md。12组等待 B 真机回传，第2周结论不提前更新。


## 2026-12-12 W02.3 后摄首轮回传（荣耀 X50i+ / Android 14）

B 提供 6 组记录，其中 4 份独立拍摄数据，当前 0 组可判定达到短边误差 ≤3%。前摄 6 组按团队安排暂缓。

| 后摄组合 | 首轮证据与处理 |
| --- | --- |
| 4:3 竖屏 | G1，预览 1080×1440，回传 JPEG 3000×2250，EXIF 方向 0。复核竖拍成片边界及方向。 |
| 4:3 横屏 | G2，有独立拍摄记录，缺少独立定位的标尺参考点。 |
| 1:1 竖屏 | G3 数据与 G2 相同，缺独立样本。 |
| 1:1 横屏 | G4，来源尺寸 4000×3000，成片 3000×3000。需解释来源坐标至裁后成片的映射。 |
| 16:9 竖屏 | G5，预览 1080×1920，回传 JPEG 3000×1688，EXIF 方向 0。与 G1 一起复核。 |
| 16:9 横屏 | G6 点按为横屏，但拍摄数据与 G5 同一 requestId，缺同次拍摄配对证据。 |

normalized_capture 的全幅矩形描述裁后图像，来源裁切仍待验证。标尺只占取景画面一部分，以截图内实际标记中心为参照，统一到有效预览像素后计算误差。区分显示旋转与 JPEG 方向，保留原始 EXIF。复核顺序为后摄 4:3 竖屏单组验证，再补其余后摄组合；前摄另行安排。

## 2026-12-13 W02.3-R1 后摄画幅与坐标修复（电脑端完成，待 B）
保留此前后摄首轮回传原文。已读取两份 D:/QQFiles Word 反馈并检查内嵌截图。G1/G5 竖屏视图与横向JPEG比例冲突属实；G3/G2、G6/G5重复属实，重复由旧记录复制还是运行时链路导致尚无法从附件证明。
修复：ViewPort 使用实际 PreviewView 宽高并与三用例统一 targetRotation；原始EXIF0保留unknown；metadata增加快门时ResolutionInfo来源crop与坐标空间，矩阵明确原始/转正JPEG输入，来源比例不一致时拒绝构造来源矩阵。请求号改微秒+96位随机；快门冻结上下文和点按，记录与native会话/配置不一致不入库；旋转/切换期间排队重绑。debug回看显示画幅、快门方向、requestId并一次复制完整校准JSON。
完整修复说明和手机步骤：calibration/W02_3_R1.md。
Flutter pub get成功；Flutter 13项测试通过；原生CaptureGeometryTest 4项通过；flutter analyze=No issues found（原8条弃用通过官方material_ui和withValues迁移解决）；debug APK成功，v2 Android Debug签名通过。
新包：calibration/builds/w023-r1-debug.apk，SHA256 A32F0FE31DFD270880E4E5A8B1EE71E8B202F8BDB875A46DCF12736534E04D35。旧 w023-ad2410e-debug.apk 保留。
日志：w023-r1-pub/test/analyze/build/native-tests/signature/package.log，均位于calibration/builds。
B：先后摄4:3竖屏单组，再补后摄其余5组；用截图里的实际标记中心作为独立参考，不能套用整幅归一化A/B。每组新拍一张，回看核对画幅、方向和requestId，复制JSON并附预览与回看截图。0组改为通过；前摄六组暂缓、功能保留。实际JPEG方向、EXIF0像素意义、真实来源crop与成片内容及3%误差仍待B真机；不进入W03。

## 2026-12-14 W02.3-R1 后续真机观察（待验项保留）
已读取 D:/QQFiles/坐标.docx、后五组数据.docx。后摄三种竖屏比例的实际输出尺寸正常；后五组拍摄 requestId、sessionId 均独立；来源裁切信息已经返回。首轮三组拟作横屏的拍摄均记录为 portrait、displayRotationDegrees=0。后续横屏复测见下。

补充回执（横屏数据.docx，荣耀 X50i+ / Android 14）：4:3、1:1、16:9 横屏成片依次为 3970×2978、3000×3000、3970×2234。三组均为 landscape、displayRotationDegrees=90、sourceRotationDegrees=0、EXIF=1、aspectMatchesPreview=true，三份 requestId 与 sessionId 各自独立。结合竖屏结果，后摄三画幅横竖屏方向与尺寸比例通过本轮功能验证。横屏快门及调节控件遮挡部分取景区域，待后续布局优化。坐标最大误差≤3%仍待固定机位专项复验，安排在 AI 构图框接入前。前摄六组暂缓。

## 2026-12-14 W03.1 滤镜栏与强度调节（A电脑端完成，实时滤镜待B）
能力与接口需求详见 W03_1_FILTERS.md。新增紧凑滤镜入口/横向栏/缩略图/选中效果，原色可用；胶片、CCD、拍立得无正式配方/LUT且无实时预览管线，显示未就绪，不伪造效果。强度0%～100%换算0～1，150ms防抖、串行合并、按最新原生确认更新、失败恢复均用测试替身验证。快门按requestId固定完整recipe/strength，metadata标记预览/原片均未应用滤镜；不调用静态renderPhoto。
最终21项Flutter测试通过，flutter analyze零问题，pub get/debug构建成功。新APK calibration/builds/w031-debug.apk，旧校准包保留；未连接手机。原生CameraController方向与坐标算法未改。停在W03.1，不进入W03.2。

## 2026-12-19 W03.1-R1 原生实时滤镜接入（电脑端完成，待 B）

A 分支 codex/a-w023-calibration 从干净的 d252e378006435ca4de830918487d5be9497f7b6 快进至 B 的 b017450c096fd6195b428d8ba933913141caca3b，完整包含 e52e8ca 至 b017450 的六个相关提交（含 d2d5398），没有合并 main 或推送。本次 APK 为该 HEAD 加尚未提交的接入修复。详见 [W03_1_R1_INTEGRATION.md](W03_1_R1_INTEGRATION.md)。

修复原生 nullable metadata 编译错误、强度字段与同请求预览标志快照、GL 初始化/绑定/绘帧失败的原色回退及旧 Surface 回调隔离；能力查询支持重试，UI 仅在 ready && previewSupported 时启用正式滤镜，保留实际确认、150ms 防抖及 lastValid 恢复。三种正式滤镜使用各自缩略图，原色可用最近原片。拍摄仍保存原片及完整配方，filterAppliedToCapture=false，不调用离线导出。

三个 17³ LUT 各 4913 行 RGB，SHA-256 与正式目录/文档一致，-text 生效；最终 APK 中三个 LUT 和三个正式缩略图均逐字节匹配。pub get、25项 Flutter 测试、analyze 零问题和 debug 构建通过。原生19项测试18通过1失败，其中新增滤镜3项均通过；失败是未改动的 CompositionScorerTest.scoreIsClampedTo0To100（预期100/实际60），没有改断言或跳过测试，待 B 确认旧构图规则。

新包 calibration/builds/w031-r1-debug.apk，旧 w031-debug.apk 保留；Android Debug v2 签名验证通过，包名 com.guangji.photoguide、0.1.0(1)、compile/target36/min24。日志 calibration/builds/w031-r1-{pub,test,analyze,build,native-tests,assets,signature,package}.log。安装、实际实时视觉变化、切镜/旋转/重绑后无黑屏、GL 故障回退表现均待 B 真机确认。请按集成报告的可转发消息复测。W02.3 坐标误差≤3%与前摄六组待验状态保留。本轮停在 W03.1-R1，不进入 W03.2。

### 2026-12-19 W03.1-R1 遗留评分测试修正（电脑端复验通过）

按用户要求对照 CompositionScorer.kt 与 lib/domain/README.md，确认正式公式为 round(100 × (0.60P + 0.25M + 0.15H))，生产算法正确。旧失败项把满幅主体/中心目标/roll=90° 错误预期为100；实际 P=1、M=0、H=0，应为60。
仅修正 CompositionScorerTest.kt：旧场景明确命名并精确断言60及分量；新增充足边距/居中/零横滚的100分、远离目标/贴边/90°的0分、180组有效输入的0..100评分与0..1分量范围检查。保留88分样例和缺少主体返回null；未删除、跳过或弱化测试，未修改生产算法，原有未提交滤镜联调成果全部保留。
本轮原生全量22/22通过（评分6/6），0 failures/errors/skipped；Flutter 25/25通过；analyze无问题；debug APK构建成功，四条命令退出码均0。日志为 calibration/builds/w031-r1-testfix-{native-tests,native-summary,test,analyze,build,results}.log；详细记录见 W03_1_R1_INTEGRATION.md。
本轮构建仅写默认 build/app/outputs/flutter-apk/app-debug.apk，未覆盖已交付B的 calibration/builds/w031-r1-debug.apk，执行前后SHA-256均为7E9F0D331CC0F216ED4C3A5D5F76D5BCA0B1F8CD035293E06EDEE91728EAE500。无需换包，真机待验项目保持原状态。未提交或推送，仍停在W03.1-R1。

## 2026-12-19 W03.1-R2 实时滤镜稳定性与黑屏修复（电脑端完成，待 B）

开始时 A 分支 codex/a-w023-calibration 干净，HEAD c6425bff208a97720742d1023a459b1b073f82f8。已读 D:/QQFiles/胶片.docx 两份JSON，并用本机现有ffmpeg检查所给录屏关键帧：00:05滤镜失败提示、01:30原图回看、01:34至01:48黑屏、01:50切镜恢复均能确认。标为CCD的JSON原生与Flutter快照均为original=0，现有证据不能区分此前应用/恢复问题或人工标注错误，不能直接认定复制串图。

源码确认并修复：旧PlatformView销毁无条件清空新预览、stop未等GL释放、无输出时不消费输入纹理、绑定即假定就绪、主线程等待GL、重启按ID选择重置强度、能力刷新取消草稿、flush遗漏等待中产生的新草稿。R2等待PreviewView流与有效GL输出首帧；缺帧有限同配方重绑再原色回退，真实GL失败直接回原色；会话/视图代次隔离旧回调。离页先flush和stop，完成后再移除视图。配方与原生快门回调不一致时不新增作品。

debug回看显示实际滤镜、强度、requestId短标识、预览应用状态及“原片”。取景页原有右侧复制点按图标同时复制相机与Flutter诊断；照片JSON固定该作品的配方、应用序号和拍摄诊断。正常页面没有新增常驻调试面板，仍只保存原片及配方，filterAppliedToCapture=false。

电脑结果：pub get成功；Flutter31/31通过（保留原25项）；原生30/30通过（保留原22项，0失败/错误/跳过）；analyze无问题；debug构建成功。资源逐字节匹配，Android Debug v2签名通过且与R1同证书。新包 calibration/builds/w031-r2-debug.apk，SHA-256 41ADD492CB4BD77C0853EC0B63C45DC17A6D4C396F26E4B2E84D27853709D722。R1包及其SHA-256保持不变。

日志 calibration/builds/w031-r2-{pub,test,analyze,native-tests,native-summary,build,results,assets,signature,package}.log。详细定位、修改文件和可转发B的复测消息见 [W03_1_R2_STABILITY.md](W03_1_R2_STABILITY.md)。实际荣耀设备黑屏消除情况、实时视觉及GL资源稳定性待B复验；坐标≤3%与前摄六组待验状态保留。本次未提交或推送，停在W03.1-R2，不进入W03.2。

## W03.1-R2真机回执与W03.2（2026-12-19）
已读胶片37.docx及抽查所给录屏。B在荣耀X50i+ / Android14确认反复拍照/回看/返回无持续黑屏卡死、快速操作无明显卡顿、切镜/旋转/照片分析返回可恢复。film=0.37442129850387573，ccd=0.8228013515472412；快门与保存配方一致，预览true、成片false。历史诊断按时间/session去重仅两次FILTER_TIMEOUT，之后同session分别1368ms、2609ms成功。横屏遮挡、切镜恢复速度、偶发超时继续待优化。
W03.2复用已有去重/快照/原生确认/持久化链路；修复待确认滤镜的强度归属，失败后阻止快门，快照递归不可修改；GL复用有效纹理立即绘制、过期先回滚，增加上传耗时/帧龄诊断，没有延长超时。Flutter42/42、原生30/30通过，analyze无问题，pub get和debug构建成功、v2签名通过。新包calibration/builds/w032-debug.apk，R1/R2保留。完整文件清单、两次超时分析及B复测消息见W03_2_SHUTTER_RECIPE.md。未提交或推送，停在W03.2，不进入W03.3。

## W03.2-R1 实时滤镜加载性能（电脑端完成，待B）
已核实1.快速切换滤镜拍照.docx的四次独立超时与录屏00:25/04:08提示。旧lutUploadMs包含读取/逐行Regex解析/CPU像素/Bitmap/GL提交，不能当GPU耗时。改为后台共享准备、单次解析、预制RGBA、首帧后预加载、Context内纹理缓存及关闭/迟到回调保护；保留1秒期限与绘帧确认/回滚/拒拍，没有改变正式资源或配方。
Flutter42/42、原生36/36通过，analyze无问题，pub get/debug构建及v2签名通过。桌面解析中位数旧3.5042ms/新2.6194ms，只是桌面5次样本，不代表手机。新包calibration/builds/w032-r1-debug.apk，前三版APK完整保留；实际超时改善、GPU及Context行为等待B真机，未宣称超时已消除。
新增分段性能诊断随现有无需adb的JSON复制提供。修改文件、证据、测试及B步骤见W03_2_R1_FILTER_PERFORMANCE.md。本轮使用独立D:/DevTools/Java/jdk-17.0.21.1+2，不操作旧项目；工具和缓存均在D盘。未提交或推送，停在W03.2-R1，不进入W03.3。

## W03.2-R2 生命周期、布局与滤镜恢复（电脑端，待B）
核对1..docx及录屏01:54/02:00/02:10：布局未就绪启动错误与其后原色降级分别记录，不认定同根因。原生成功记录去重68次，CPU命中68、GL命中57，switchTotalMs=2.659615～76.284077，可读诊断无FILTER_TIMEOUT；一次STALLED/REBIND待核实触发上下文。
修复attach/尺寸事件驱动等待及取消、合并重复启动、前后台串行停启和停帧监控退出；新显式会话重新尝试GL，内部有限安全降级保留。保存滤镜/强度、按实际能力及绘帧确认恢复，持续失败保留原色快门和“重试实时滤镜”入口，无需必须杀App。R1全部缓存/预加载、超时/快照保护保留。
验收及B步骤见W03_2_R2_PREVIEW_RECOVERY.md。新包calibration/builds/w032-r2-debug.apk，旧包保留。未提交或推送，停在W03.2-R2；真实平台回调、GPU失败和荣耀上的恢复效果待B复验，不进入W03.3。
最终验收：Flutter45/45、原生41/41通过，零跳过；analyze无问题；pub get和debug构建成功，Android Debug v2签名通过，正式LUT/缩略图字节匹配。APK SHA-256=07514DC8A22E3C7CB6D72534387339CB5F4FED508C09BC6F90EC8804906DF6E5。此前R1包哈希保持7108CCA0E073812F4F0B78A8C97BE714C3449525EB934869ACE4E919215EDD49。

### W03.2-R2 真机回执（W03.3 开始时补记）

已读取 D:/QQFiles/新建文稿.docx，并在本机抽查所给483b52715898d968f0667518c92d2442.mp4关键帧。荣耀X50i+ / Android14，B确认主流程通过：前后台、自定义强度、切镜/旋转/画幅、回看和照片分析返回可恢复并继续拍摄；胶片约36.55%、CCD约82.14%，快门与原生保存配方一致；可读记录未发现FILTER_TIMEOUT、PREVIEW_LAYOUT_NOT_READY、PREVIEW_STALLED。

保留观察：SESSION_INVALIDATED一条，reason=session changed during resource verification、sessionId=null、applySequence=7，符合资源验证期间旧会话请求取消的表现，但缺少完整生命周期配对，不直接认定所有上下文正常。首帧恢复部分约1～1.6秒、持续GL故障/手动重试未触发、横屏布局仍待后续处理。前摄六组与坐标≤3%专项验收状态不变。

## W03.3 原色对比、滤镜成片与系统相册导出（电脑端完成，待 B）

详情及逐项改动见 [W03_3_FILTER_EXPORT.md](W03_3_FILTER_EXPORT.md)。复用B的PhotoRenderer/Lut3D与正式LUT，接入后台静态JPEG渲染及MediaStore导出；修复旧静态渲染器静默LUT失败、额外拍立得白边和整图像素开销。不改变正式LUT内容，不增加第二套滤镜算法。

长按有效预览临时原色、松手按真实原生确认恢复精确强度；不污染正式配方，比较/恢复期间保护快门，点击对焦和控件区域隔离。按作品持久化的requestId+冻结配方渲染独立私有JPEG，原片保留，连续拍摄不等待渲染；失败有重试。回看默认成片、可切原片、复制当前作品完整JSON、保存成片至Pictures/光迹；旧作品仍可看原片。原片filterAppliedToCapture仍为false，后处理和导出状态分别保存。

flutter pub get成功，analyze无问题，Flutter53/53、原生51/51全量通过，无跳过；debug构建成功，签名v2及正式资源逐字节校验通过。固定色卡覆盖原色及三滤镜0/50/100%共10组，算法混合与纹理采样数学对照通过；Android JPEG/EXIF、真实GPU视觉、内存峰值及图库写入均待真机，不把测试替身当作设备成功。

交付 calibration/builds/w033-debug.apk，固定色卡 calibration/w033-fixed-chart.png；日志 calibration/builds/w033-*.log。旧APK保留。B请按报告末尾消息验证长按/松手与取消、连拍不同配方、原片/成片切换、重启回看、图库导出/重复点击及原有生命周期回归。没有提交或推送，停在W03.3，不进入W04。

### W03.3 真机回执与第三周阶段性收尾

读取 D:/QQFiles/1.(1).docx、D:/QQFiles/4.色卡测试 (1).docx；荣耀X50i+ / Android14。CCD实际强度81.57%（0.8156828880310059）、胶片36.78%（0.36782723665237427），两张作品requestId和成片路径独立。CCD可读记录renderStatus=ready、renderApplied=true、renderDurationMs=5462，成片渲染耗时列入后续性能优化。胶片JSON尾部截断，只记录可读字段，不补造其渲染状态/耗时等缺失内容。

系统相册导出主流程按B回执记录已验证。收到10张色卡和2张普通照片，从DOCX内嵌JPEG文件头核实均为2978×3970；本轮未观察到明显花屏、黑边、相机UI叠图，不因此宣称颜色精确一致性已通过。原始照片、录屏和手机诊断DOCX没有纳入仓库提交。

待确认保持：长按原色及松手恢复、强停后重读原片和成片、重复保存保护、横屏导出方向、真实预览/JPEG颜色精确一致性、连续拍摄内存及渲染性能、W02坐标校准专项（≤3%及暂缓的前摄六组）。既有SESSION_INVALIDATED观察、1～1.6秒首帧、持续GL故障和手动重试、横屏布局事项保留。

第三周成果：滤镜栏/强度、正式实时LUT、GL与相机会话恢复、CPU/纹理缓存预加载、快门配方快照和请求隔离、原色对比、独立成片与原片回看、失败重试、MediaStore保存和诊断复制。完整回执、证据边界和阶段结论见[W03_3_FILTER_EXPORT.md](W03_3_FILTER_EXPORT.md)末节。没有需要B补写的阻塞性接口，后续需B完成上述真机验证。

本次只更新文档并对截至W03.3的未提交源码/测试/固定色卡/交接资料做本地Git备份；保留此前已跟踪的正式滤镜资源和B代码，不修改业务逻辑。原53项Flutter、51项原生测试及构建/签名记录保留，本次没有重新运行。排除APK、日志、构建/缓存/临时/备份文件、本机配置、密钥及个人资料。仅本地提交，不推送、不合并main、不进入W04，等待下一阶段指令。

### 第三周最终人工验收（W04.1 开始前补记）

B最新人工回执，荣耀X50i+ / Android14：长按查看原色、松手恢复滤镜通过；强停重开可查看原片和成片通过；快速重复保存不重复生成照片通过；横屏拍摄导出方向正确；连续拍摄无明显卡顿、闪退或黑屏，B表示实际体验可接受。对应待验项更新为人工实测通过，第三周核心功能验收通过。此回执不等同内存峰值/压力测试或精确颜色测量。

继续保留CCD单次渲染5462ms性能观察、胶片JSON尾部截断证据限制、同输入GPU预览与JPEG颜色精确一致性专项待验，以及W02遗留坐标校准；不据此重构既有业务。W04.1仅开发作品索引与详情，不进入W04.2。

## W04.1 作品索引与详情（电脑端完成，待B真机）

在原有每requestId一份JSON的WorkStore增量升级schemaVersion=2，保留原片、成片、完整metadata与快门快照，使用私有持久目录相对路径、已知时间来源、updatedAt及照片/配方/渲染/导出索引。首次扫描兼容W01～W03，重复升级不重复作品、不改JPEG字节；.tmp/.bak恢复中断，损坏记录隔离且原文件保留。目录缓存按拍摄时间倒序，新渲染更新同一作品。未知旧成片可直接查看/导出，不伪造成已应用滤镜。

相机左下缩略图进入深色本地相册，空时保留小相册入口；竖屏三列、横屏自适应、按需构建。新增采样缩略图后台接口，最长边320、只缓存可重建内容；按来源版本失效，处理成片与原片并发缓存竞争。详情复用WorkReviewPage，查看原片/成片、时间/滤镜/精确强度、左右浏览及缩放拖动协调，保留保存/失败重试/debug复制；返回保留相册滚动，整段导航仅相机出入时停启。分析入口和本地Mock未改。

pub get成功；analyze无问题；Flutter65/65、原生53/53全量通过，零失败/跳过，原53/51覆盖保留；debug构建成功。120条独立合成作品写入/冷热读取/重载样本1894ms（桌面，不代表手机），格子按需构建与滚动保留测试通过。测试文件I/O及后台句柄完成后才清理临时目录，没有在生产加固定等待或跳过断言。

APK calibration/builds/w041-debug.apk；Android Debug v2签名通过，与此前同证书；包名com.guangji.photoguide，0.1.0(1)、compile/target36、min24；正式LUT及缩略图与目录逐字节一致，无新图库读取权限。SHA256=3A35714062312669D7E5FE2D7D8056C0BC028C957EBE3F039494A74D7F756DA5。w033旧包hash仍为89D7D155D1ACB705866C85A5BAFBC2391417D6B8BA28C21CF0F089795D6235A6，所有旧安装包保留。

实现/文件清单、存储升级、测试、日志及B消息见[W04_1_WORK_GALLERY.md](W04_1_WORK_GALLERY.md)。没有阻塞性B接口缺失；B需验证带旧数据覆盖安装、缩略图方向/重建、详情翻页缩放/滚动保留、大量作品内存、快速进出相册/前后台/旋转后预览和精确强度恢复。第三周人工通过及专项待验状态按前节保留。本轮未接设备、未提交或推送，HEAD保持6463a74，停在W04.1，不进入W04.2。

## W04.2-A 编辑页面与非破坏性草稿（电脑端完成，正式渲染待B）

W04.1所有未提交成果保留，真机验收仍等待B回复，不自动改为通过。新增详情编辑入口、深色编辑页、有效图片内的自由/原始/1:1/4:3/16:9裁剪（纵向3:4/9:16）、拖框/四角/遮罩/九宫格，曝光/对比度/饱和度单滑杆与边界、单项/进入时状态/原片三类恢复。系统返回确认支持继续/放弃/保存草稿；确认弹窗完成退场后再退出，避免双路由退场竞争。

拍摄配方、已提交编辑配方预留字段、临时草稿严格分离。WorkStore复用串行原子写入，草稿在私有持久works/edit_drafts/<编码ID>.json（schemaVersion1），主作品索引仍版本2，不增加作品、不覆盖JPEG或capture metadata。跨ID/引用校验、重启恢复、放弃空状态和损坏草稿隔离已测试；不从旧备份复活已放弃草稿。

当前只使用1280以内原片降采样+Flutter近似调色交互预览，界面明确原片底图/滤镜待接入；不是B正式算法，不产生编辑成片，不截图导出。保存入口真实保存参数草稿并明确提示。EditorRenderAdapter正式能力为false，未经确认的UI[-1,1]参数不会发送给现有LUT-only renderPhoto；需要B确认组合渲染接口后才能进入后续正式成片接入。

pub get成功，analyze无问题，Flutter79/79、原生53/53全量通过、零失败/跳过，保留W04.1原65/53覆盖；新增14项模型/存储/界面测试。debug构建成功，v2签名同旧证书，正式LUT/缩略图逐字节校验通过。独立包calibration/builds/w042-a-debug.apk，SHA256=A34B837D91D742F6B01C506F964B76D470FD0EF3DFF4C5A053C44C8E0CB1F12A；w041旧包SHA保持3A35714062312669D7E5FE2D7D8056C0BC028C957EBE3F039494A74D7F756DA5，之前APK均保留。

文件、模型、限制、日志、B对接清单及验收步骤见[W04_2_A_EDITOR_DRAFT.md](W04_2_A_EDITOR_DRAFT.md)。B需提供/确认裁剪坐标和EXIF、调色范围/单位/中性值、LUT执行顺序/色彩空间、输出规格/成功应用字段及OOM/存储错误；原片+完整配方重新渲染，失败保留旧成片。真机触摸/方向/进程中断/内存和近似预览体验待验证，正式渲染一致性未验收。未提交或推送，HEAD仍6463a74；停在W04.2-A，不进入W04.2-B/W04.3。

## W04.2-B 正式组合渲染（电脑端完成，待真机）

按用户本轮提供的荣耀X50i+/Android14录屏595f23a44baa61a47c4f616dd0c92882.mp4观察转记：相册/历史作品、详情左右浏览、编辑进入/裁剪调整/三滑杆/恢复与草稿提示、重启读取历史作品、返回相机预览正常。不是本机逐帧独立验收；强停后编辑参数精确恢复、跨作品草稿隔离仍待补验，冷启动缩略图等待及近似预览极端过曝仍观察，不把全部真机项目标为通过。

已fetch B分支feat/w03-combined-render，代码35cbd07e4fefcb82147664663ba9863bfdfe35b1，实际最新3735654116ed73657cc2f2f6a70be14dfcd5845d，共同祖先a99ca3ca162b537ccdfb841ba89fec86a9af9c1a。以A的19640ee为基线逐逻辑接入，没有覆盖旧PhotoRenderer/CameraBridge等文件；B组合算法独立入口与A旧LUT路径共存，旧拍摄语义保留。没有merge、提交或推送。

能力查询后开放正式保存。UI映射EV=exposure×2、contrast=2^contrast、saturation=1+saturation、warmth=0；裁剪LTRB转normalized_oriented XYWH，EXIF先转正一次，未知0不猜旋转、不追加前摄预览镜像。组合算法按B固定顺序运行，拍立得加白边。正式降采样确认预览与高清共用算法，拖动时近似预览明确标注；裁剪可切换正式预览。加入预览代次/过期任务跳过和缓存清理。

正式保存冻结requestId/配方/renderId，从原片生成独立JPEG，校验实际回执/路径/JPEG头/参数/裁剪后更新同一作品及committedRecipe；原片和capture metadata不覆盖，失败保留旧图与草稿。索引完成后清理草稿，新版本重置导出状态，复用MediaStore导出最新成功成片。老版本备份引用保护，安全清理无引用、超时且命名明确的编辑输出。

flutter pub get、analyze、debug构建成功；Flutter90/90、原生59/59通过，无跳过/降低断言。包括B新增4项契约及共享真实像素函数2项，原79/53覆盖保留。正式LUT与缩略图APK字节校验通过，Android Debug v2签名同旧证书。APK calibration/builds/w042-b-debug.apk，SHA256=3CF2257EE59396561F883BF977747DCCC6F338B209EE7A04FF96EE52D950BC33。所有旧APK保留，w042-a哈希仍A34B837D91D742F6B01C506F964B76D470FD0EF3DFF4C5A053C44C8E0CB1F12A。

完整来源、修复、文件清单、限制与B步骤见[W04_2_B_COMBINED_RENDER.md](W04_2_B_COMBINED_RENDER.md)。真实Android JPEG/EXIF1～8/未知0、前后摄方向、拍立得边框、高清内存/存储和MediaStore仍待B；模拟平台和JVM不能证明真机全链路。停在W04.2-B，不进入W04.3，HEAD保持19640ee，工作区未提交。

### W04.2-B 本地阶段备份说明

本次仅核对并保存现有成果，不修改业务功能。B来源分支为feat/w03-combined-render，原生代码35cbd07e4fefcb82147664663ba9863bfdfe35b1，文档最新3735654116ed73657cc2f2f6a70be14dfcd5845d。实际采用选择性逐文件/逐逻辑移植及A侧兼容修复，并非完整Git合并或原提交cherry-pick；本地备份是以A当前19640ee为父提交的普通提交，不改变B提交历史。

核对组合参数解析、调色/裁剪/白边算法、原生及Dart通道、B四项契约测试和正式文档已纳入；A旧PhotoRenderer、实时预览/GL缓存恢复、快门保护、缩略图、作品索引、编辑草稿及MediaStore保留。既有90项Flutter/59项原生验证记录仍保留，本次未重新运行测试，不将Git备份称为新增真机验收。仅纳入源码、测试及必要交接文档；资源已在既有历史中，APK、日志、缓存、临时文件、本机配置、密钥及私人资料不入库。仅本地提交，不推送、不强推、不合并main，停在W04.2-B等待真机验收。
## W04.3a-R1 原片与成片导出选择

基线为 `8052724ccf6a093e1ebccf41fb1fd1d558e42aec`，分支 `codex/a-w023-calibration`。B 的较早原生书面回执记录了当时环境受阻。更新的人工反馈及 `bc2866e17abf9b07fcd6ca832ea8a55c.mp4` 记录显示荣耀 X50i+ / Android 14 上能找到编辑前原片、切换原片与成片、强停后重开查看作品。目前没有编辑覆盖原片的证据，手机编辑前后的逐字节一致性仍未测。评分清理提交 `bdaddf5` 留在 W04.3b。

详情新增底部“保存到相册”菜单，支持原片、成片及两者。原片使用作品持久 JPEG 直接复制。成片使用当前成功版本。各自记录状态和 URI，旧状态沿用为成片记录，重新编辑只重置成片状态。重复保存由 MediaStore 回查现有 URI，部分失败保留已完成的图库副本，应用内作品仍是一条。实现、测试和待真机清单见 [W04_3A_R1_EXPORT_OPTIONS.md](W04_3A_R1_EXPORT_OPTIONS.md)。

Flutter 101/101，Android 原生单测 59/59，静态分析无问题。独立安装包 `calibration/builds/w043a-r1-debug.apk` 已通过 Android Debug v2 签名和正式滤镜资源校验。真实 MediaStore 写入、故障清理和手机原片摘要待 B 验证。

### W04.3a-R1 真机回执

荣耀 X50i+（Android 14）真机主流程通过。B 的录屏 `356689691f5c5f845567913e18cd66c3.mp4` 显示三个导出选项正常，同时保存后系统图库可查看原片与成片。删除成片副本后可重新保存，已有原片副本可复用。再次编辑可保存新版成片，强停重开后仍可查看原片与成片。录屏中未观察到应用内作品重复。

仍未完全验证两份副本均有效时重复导出的新增数量、手机原片逐字节完整性、低存储及部分失败在真机上的表现、旧版 Android 权限兼容性。

## W04.3b-1 产品评分清理

在 `codex/a-w023-calibration` 的 `a37b24882d3872a48a1a7dd7d1f6c267995b74e7` 基线上，通过核对并应用 B 的完整增量纳入 `bdaddf5` 原生变更和 `eb32e2d` 书面回执。原生帧事件移除 `score`，历史评分器与快门门控按 B 方案弃用，生产路径无调用。Flutter 删除分析评分 UI、分差比较及 Mock 评分，保留前后照片和各自建议。旧帧消息兼容，旧作品 metadata 原样读取。独立后端的旧评分接口仍在。

依赖获取、静态分析和 debug 构建通过，Flutter 104/104、Android 原生 59/59。独立安装包 `calibration/builds/w043b-1-debug.apk` 的 v2 签名与上版证书一致，正式 LUT 和缩略图校验通过。来源、文件清单、APK 摘要、后续事项和 B 的真机复测步骤见 [W04_3B_1_SCORE_CLEANUP.md](W04_3B_1_SCORE_CLEANUP.md)。设备安装及真机回归待 B。工作区改动未暂存，HEAD 保持原位。

## W04.3b-2 拍后滤镜编辑

在 `codex/a-w023-calibration` 的 `572d239fe29fa2e184ca28ff14044586a0fdc3f0` 基线上，编辑器新增原色、胶片、CCD、拍立得及会话内各自强度记忆。草稿、已提交配方及拍摄冻结配方独立。继续使用 B 的正式组合渲染，降采样预览和高清成片均从持久原片生成。保存冻结最后一版编辑，过期预览不会进入相册，失败保留原片、旧成片及草稿。新版成片只更新该版本的导出状态。

Flutter 107/107、Android 原生 59/59 全量通过，依赖获取、静态分析和 debug 构建通过。独立包 `calibration/builds/w043b-2-debug.apk` 已完成同证书 v2 签名与资源校验。详见 [W04_3B_2_EDITOR_FILTERS.md](W04_3B_2_EDITOR_FILTERS.md)。B 需用真机核对拍立得 0% 和反复编辑的白边、切回原色、精确强度、方向、草稿重载及新版图库导出。本轮停在 W04.3b-2，工作区改动未暂存。

### W04.3b-2 保存前审计

已逐项记录 30 个测试场景。新增旧草稿兼容和渲染回执顺序测试。后者复现拍摄渲染迟到时覆盖正式编辑的成片路径，重载仍显示编辑配方却关联拍摄成片。该问题阻塞 Git 保存和同步，原生产源码及已交付 APK 保留。具体回执顺序、复现和验收边界见 [覆盖清单及并发问题](W04_3B_2_EDITOR_FILTERS.md#保存前自动化覆盖审计)。

## W04.3b-2-R1 异步渲染回写修复

以持久化的正式编辑配方作为拍摄渲染的提交边界。拍摄成功、失败和处理中状态都在作品事务内检查，旧回执返回当前有效成片。正式编辑与草稿写入按作品隔离，草稿只由写入它的正式任务清理。缩略图也在同一事务内验证来源。保存时保留可能仍有人使用的旧 JPEG；已交付的 W04.3b-2 APK 保留。复现、修复、专项测试和新 APK 信息见 [W04_3B_2_R1_RENDER_CONCURRENCY.md](W04_3B_2_R1_RENDER_CONCURRENCY.md)。真实相机、JPEG、GUI 及 MediaStore 表现待 B 确认。

## W04.3b-3a 历史成片安全清理

Android 进程首次启动时在创建页面前分批核查应用私有 `files/renders`，仅回收早于七天、命名归属明确且未被主索引、备份或草稿引用的成片及组合渲染临时文件。扫描无法确认完整性时保留文件。持久原片和 `files/captures` 仍完整保留。10 次编辑合成测试由 11 个成片文件减为 3 个，回收 5,272 字节。Flutter 124/124、原生 60/60，专项三轮各 38/38。新包 `calibration/builds/w043b-3a-debug.apk` 通过签名和资源核查。详见 [W04_3B_3A_STORAGE_CLEANUP.md](W04_3B_3A_STORAGE_CLEANUP.md)。实际冷启动、设备上的文件和图库行为待 B。工作区改动未提交。

## W04.3b-3b 编辑器专项收尾

已复现旧四边像素截断导致的 2978×2977，原回执未记录是否使用固定 1:1。增加可选裁剪预设，明确选择方形时有效内容严格等宽高，旧配方和自由裁剪沿用既有语义。拍立得继续从持久原片生成单层白边，0% 保留白边，正式预览改按全尺寸白边折算。已提交成片后若中断清理草稿，重启优先使用对应正式配方，后续另存的草稿保留。

Flutter 125/125、Android 原生 64/64 通过，依赖、静态分析与 APK 构建均成功。独立包 `calibration/builds/w043b-3b-debug.apk` 已完成同证书 v2 签名和资源核验。见 [W04_3B_3B_EDITOR_FINAL_CHECK.md](W04_3B_3B_EDITOR_FINAL_CHECK.md)。电脑端具备交给 B 综合验收的条件，真实 JPEG、白边、EXIF、强停恢复和系统图库仍待 B 实测。工作区改动未提交。

## W04.3c 综合收尾

本阶段完成电脑端开发，并核对 W04.3b-3b 安装包摘要和日志。第四周当前状态为电脑端开发完成，荣耀 X50i+ Android 14 综合真机主流程验收通过，可以进入第五周开发。历史证据、最新人工回执及遗留优先级见 [第四周综合验收](W04_FINAL_ACCEPTANCE.md)。前摄校准和坐标误差仍是人体引导框的验收前置项。

[第五周视觉准备核查](W05_VISION_READINESS.md) 记录了 CameraX 实时分析链路、亮度及亮度极差、现有事件和坐标缺口，以及 A/B 接口待确认事项。当前尚无真实人体或关键点模型，停在 W04.3c。

### 第四周最新综合真机回执

B 使用荣耀 X50i+（Android 14、MagicOS 8.0）测试 `w043b-3b-debug.apk`，人工确认综合验收清单第 1–11 项均正常：冷启动及基础拍摄；连拍、相册返回及前后台恢复；历史作品及原片/成片切换；横竖照片 1:1 裁剪精度；自由裁剪及基础调色；滤镜切换及强度恢复；拍立得白边不叠加及切回原色；拍摄渲染迟到覆盖编辑成果问题复测；多作品草稿隔离及强停重启恢复；三种导出方式；评分功能清理。第 12 项「其他异常及主观体验」未获明确回复。

继续保留专项观察：前摄六组坐标校准、预览映射误差 ≤3%、持久原片逐字节完整性、七天历史成片实际回收、双份原片存储占用、低存储及部分导出失败、旧版本 Android 权限兼容、GPU 预览与 JPEG 精确色彩差异。

## W05.0 A/B 视觉接口草案

在 `cf8a40e780678218ac88dd67e9f7a4e16f13a931` 核实原有事件、FrameAnalyzer、PreviewView、切镜/重绑和历史校准。拟复用既有事件通道，新增独立的状态、几何及结果消息。B 提供分析有效区转正后的未镜像坐标与实际 PreviewView 变换，A 负责会话筛选和局部叠层。现阶段为 A 草案，B 需确认模型、能力、时基、坐标及异步释放方案。见 [完整契约](W05_0_VISION_CONTRACT_DRAFT.md) 和 [B 确认清单](W05_0_B_CONFIRMATION.md)。第四周最新 APK 的真机状态沿用原记录，本轮停在 W05.0。

## W05.1-A 独立视觉数据模型与解析

沿用未定版的 W05.0 草案，独立实现状态、几何和结果消息的不可变 Dart 类型及校验。14 条草案消息保存在测试目录。真正的人体识别及相机订阅、页面状态与叠层接入待正式契约确认，详见 [模型和回归记录](W05_1A_VISION_MODELS.md)。本阶段保留 W05.0 草案和现有第四周 APK，停在 W05.1-A。

## W05.1-B1 原生人体姿态接入

在 A 的 `fc000552692a137924f80c7e5e4fc010679b0790` 基线核对并应用 B 分支 `feat/w05-vision` 的两笔增量。原生提交 `d9b33840c1bd66b2bf07d703fd28c819372e7cdc`，回执及分支末端 `2741228f81db9f7333e1165ca8b8147d79d0ca8e`。Google Maven 的 `18.0.0` POM 返回 404，官方基础版 `18.0.0-beta5` 通过 Gradle 实际解析，两个 TFLite 文件与官方 AAR 字节一致。原生会话隔离、Bitmap 背压和释放已修正，实际 Kotlin 发布夹具可经现有 Dart 解析器读取。Flutter 生产事件接入和 UI 叠层仍在后续阶段。

`pub get`、静态分析、debug 构建通过，Flutter 142/142，Android JVM 73/73（含 B 新增 7/7）。`calibration/builds/w051-b1-debug.apk` 为 229,954,135 字节，SHA-256 `4FCA95EEDB2441040EADB368C733AFEEA91B8C067221CA22432838E5131EC655`，同第四周证书的 Android Debug v2 签名及正式滤镜资源通过。真机首次离线推理、首帧和热态性能、前摄镜像及 ≤3% 坐标误差仍待 B。交付、事件差异及真机步骤见 [W05.1-B1 接入报告](W05_1B1_NATIVE_INTEGRATION.md)。工作区增量未暂存，本轮停在 W05.1-B1。

## W05.1-B2 视觉协议 v1 定版

原生 ML Kit 基础版已在 B1 完成电脑端集成及打包。B2 定版 [视觉事件协议 v1](W05_VISION_CONTRACT_V1.md)，收紧 Dart `partial` 有效证据，锁定能力名称数组和推理耗时规则。保留 14 条草案夹具，实际 Kotlin 发布端夹具扩至 19 条并通过跨端兼容验证。依赖获取、静态分析通过，Flutter 147/147，Android 原生 73/73（B 新增 7/7）。B1 APK 摘要保持一致。

Flutter 正式事件消费和人体引导图层尚未接入，真实模型推理、设备坐标和性能仍待 B 验证。接入顺序和诊断建议见 [W05.1-B2 联调记录](W05_1B2_PROTOCOL_INTEGRATION.md)。本轮保存 B1 和 B2 成果，停在 W05.1-B2。

## W05.2 取景页视觉接入

Flutter 已复用相机事件订阅接入原生 `vision.*`。启动与重绑按相机会话确认早到事件，并筛选几何、事件序号及帧号。结果有效期 450 ms，扣除已知原生阶段和 Flutter 握手等待；无人、失败、过期或会话变化清除旧结果。原生仅增加变焦控制回执的几何水位，视觉 v1 保持。左上角 Debug「AI视觉诊断」可查看实时状态并复制脱敏 JSON，尚未接入人体或骨骼绘制。

Flutter 154/154、Android 原生 73/73，静态分析与 Debug 构建通过。`calibration/builds/w052-debug.apk` SHA-256 `12C0ECAB9C8D922CA7ED7F300D7F3F9C84DB5D10E113CA3F999B202BD4F5731B`，同 B1 证书的 v2 签名、TFLite 和滤镜资源检查通过。首次离线推理、实际人物检测、相机与滤镜同跑及热态表现待 B 回执。见 [开发记录](W05_2_LIVE_VISION_STATE.md) 和 [B 手机清单](W05_2_B_DEVICE_CHECK.md)。本轮停在 W05.2，工作区变更未提交。

### W05.2 真机回执

荣耀 X50i+（Android 14、MagicOS 8.0）四份后摄 4:3 近期样本，分别来自四个不同会话。无人 0 人/0 点、114.22 ms/6.13 Hz，完整人体素材 1 人/17 点、81.89 ms/6.22 Hz，半身素材 1 人/17 点、89.00 ms/6.33 Hz，三分钟测试对应样本 1 人/17 点、59.06 ms/6.22 Hz。四份推理失败均为 0。旧版过期值分别为 18、38、44、138，不能用来还原过期原因或代表整段长期性能。

真实模型推理和 Flutter 收到识别已确认，样本可区分有人与无人。B 的录屏回执表明后摄主要用屏幕人物素材，前摄观察到真实人物及部分有效点，横屏面板空间不足。半身样本仍将双膝与双踝标为有效，完整入镜与坐标准确性需真人复测。完全离线首次启动、骨骼位置、前后摄映射误差及完整三分钟热态性能仍待验。

## W05.3-A 人体姿态调试叠层

Debug 取景页按原生 v1 矩阵绘制有效人体框、关键点和骨骼，关闭面板后仍保持图层开关。叠层在 AndroidView 的局部坐标里绘制，前摄沿用原生镜像，尺寸或会话不符时暂停绘制。横屏诊断改为可滚动左侧面板，顶部保留复制及关闭。450 ms 保持，`expired` 拆为到达检查时过期和定时清除两项，诊断 JSON 包含局部映射及开关。Kotlin、原生模型及协议保持原样。

Flutter 161/161，Android 原生 73/73。静态分析、Debug 构建、同 W05.2 证书的 v2 签名、两份 TFLite 及正式滤镜资源检查通过。`calibration/builds/w053-a-debug.apk` SHA-256 `68DF377876ECCDE5A11598438E43874E261ADAD0CD32DBF188D1CB35A51D11BC`。设备上的关键点位置、骨骼对齐、闪烁及实际热态待 B 回传。见 [开发记录](W05_3A_POSE_OVERLAY.md) 和 [B 手机清单](W05_3A_B_DEVICE_CHECK.md)。停在 W05.3-A，工作区未提交。

### W05.3-A 真机回执

荣耀 X50i+（Android 14、MagicOS 8.0）的四个独立会话各检测到 1 人。后摄全身静止为 17 点/12 骨骼、144.59 ms/5.51 Hz，后摄真人半身为 12 点/7 骨骼、62.56 ms/6.01 Hz，举手为 17 点/12 骨骼、158.76 ms/5.45 Hz，前摄自拍为 5 个面部点/0 骨骼、67.39 ms/6.31 Hz。四份近期诊断的推理失败和格式错误均为 0。真人半身双膝、双踝和右腕无效，此样本未复现此前下肢误识别。

B 记录约 00:27–00:30 举手跟随有延迟、约 00:58–01:07 近距离半身缺点及局部贴合仍需核查，详细面板遮住部分人物。最后一组累计过期为 17 次到达过期及 95 次定时清除，共 112 次。精确前摄镜像、三画幅误差、完全离线启动和完整离场测试待验。

## W05.3-B 姿态稳定显示

Debug 面板可切换默认原始识别与随时间和速度变化的 EMA 稳定显示。快速移动直接跟新样本，旧会话和几何、无人、失效或主体突变时清除历史。关节失效立即移除，稳定框复用当前显示点。紧凑诊断默认关闭，关闭详细面板后仍可显示。复制诊断包含同帧原始框、稳定框、点差、重置原因和独立会话统计，既有页面累计兼容。原生运行代码及 v1 事件保持。

Flutter 168/168、Android 原生 73/73，静态分析及 Debug 构建通过。独立包 `calibration/builds/w053-b-debug.apk` SHA-256 `04D6AF82FC97C171640AEAEE7931CF476C726196007F30E035F74BD6C12E9663`，v2 签名同 W05.3-A，模型和正式滤镜资源校验通过。真机抖动、跟随延迟及关节贴合仍待 B 同场景对比。详见 [开发记录](W05_3B_POSE_STABILITY.md) 和 [B 手机清单](W05_3B_B_DEVICE_CHECK.md)。停在 W05.3-B，工作区未提交。
## W05.3-B-R1 视觉过期专项

荣耀 X50i+ 的 33,048 ms 会话内 141 次成功、23 次到达过期、42 次定时清除，近窗 2.5738 Hz、363.25 ms，首次原生接收到发送 750 ms。源码确认旧 pending 启动前缺少帧龄检查；现丢弃满 450 ms 的待推理输入，并合并裁切和转正的 Bitmap 创建。有效期及 EMA 参数保持，增加分段诊断和稳定层重置计数。真机性能变化待复测，见 [开发报告](W05_3B_R1_VISION_PERFORMANCE.md) 和 [B 手机清单](W05_3B_R1_B_DEVICE_CHECK.md)。
### W05.3-B-R1 真机回执

荣耀 X50i+ 的三份独立会话，第一份原始模式 204 次接收、10 次到达过期、4 次定时清除，近窗 74.82 ms / 5.86 Hz。第二份也为原始模式，152/5/8，近窗 364 ms / 2.42 Hz，40 个原生样本 P95 708 ms、最大 1015 ms。第三份为稳定模式，66.621 秒内 392/8/17，近窗 65.33 ms / 6.13 Hz。合计 748 次接收、23 次到达过期（3.07%），推理失败均为 0。此前异常会话 23/141（16.31%）。条件不同，数字不支持严格因果归因。B 的录屏回执仍有偶发过期，以屏幕人物素材为主，真实 EMA 改善、尾部耗时和真人定位仍待验证。

## W05.4-A 视觉坐标校准工具

Debug 校准入口冻结实际 ML Kit 裁切转正输入与 PreviewView 独立读图。两张图各点 A–E，之后按 v1 矩阵计算局部像素误差，12 组数字报告保存在独立应用支持目录。标定要求手机及标尺固定。首轮让 B 试 G01、G04、G07，真实误差和截图读取效果待回执。拍照、相册、JPEG 校准及模型协议沿用已有实现。

Flutter 175/175、Android 原生 74/74，静态分析、Debug 构建、v2 同证书及模型和滤镜资源检查通过。APK 为 `calibration/builds/w054-a-debug.apk`，SHA-256 `05BE4B9A17411B67F73F60933AD4A50D9FE6481DA54797653596504FA3C519DD`。见 [开发报告](W05_4A_GEOMETRY_CALIBRATION.md) 和 [B 手机手册](W05_4A_B_DEVICE_CHECK.md)。停在 W05.4-A，工作区未提交。

## W05.4-A-R1 精确标注与首轮真机回执

荣耀 X50i+ 首轮累计回执按采集 ID 去重，G01、G04、G07 的最大误差分别为 3.8398%、4.1369%、3.1322%。G04 五点全部超过 3%，旧结果截图的标注图约为 255×191 逻辑 px。现有数据不足以确认正式几何矩阵存在错误，也不足以确定人工点按是唯一原因。

Debug 校准页增加横屏侧栏、全屏、1–8×缩放、平移、逐原图像素微调、单点及单帧修正。同双帧盲测保留独立记录，沿用真实预览 PNG 和最大误差 ≤3% 标准。原标尺可继续使用。先由 B 复测 G04 的两次独立标注，并按反馈决定是否复测 G01、G07。其余九组暂缓，真机误差仍待回传。 [开发报告](W05_4A_R1_CALIBRATION_PRECISION.md) · [B 手机手册](W05_4A_R1_B_DEVICE_CHECK.md)

Flutter 181/181、Android 原生 74/74，静态分析、Debug 构建、v2 同证书和包内资源检查均通过。安装包为 [w054-a-r1-debug.apk](calibration/builds/w054-a-r1-debug.apk)，SHA-256 `C5B7EB9BDD28E2435ABBC407DD2E86B0694FB1F2855CB21DC5B7D28E3DAF38E9`。

## W05.4-B 真机静态坐标几何验收

荣耀 X50i+、Android 14 使用 W05.4-A-R1，在 1.0×、手机和静态标尺固定条件下，前后摄 × 三画幅 × 横竖屏的 12 组分析帧到实际预览坐标映射全部通过。两份回执按记录 ID 去重为 17 条，85 对标点独立复算与程序输出一致，旧 G01、G04、G07 超标记录保留。G04 同一冻结双帧的两次测量最大误差分别为 1.0529% 和 0.9572%，均通过；另一次独立采集单独归档。详见 [真机验收、重复性分析及剩余事项](W05_4B_GEOMETRY_ACCEPTANCE.md)。

非 1.0× 精度、真人模型准确率、动态延迟、多人、其他机型及 JPEG 专项未由本次验收覆盖。第五周优先补测真人原始／稳定显示、快速换人和遮挡、推理尾部及连续运行、飞行模式强停后冷启动与会话切换恢复。当前单人引导可沿用已有 v1 接口。停在 W05.4-B。

## W05.5-A 真人姿态连续性与性能排查

真人录屏确认约 25–28 秒取景持续、人物仍在画面而人体框与骨骼消失，28.5 秒采样恢复。切镜、画幅和后台返回还可见独立的预览恢复黑屏。两份不同会话均为原始模式，到达过期分别 18 和 1 次，定时清除 19 和 21 次，明确推理失败均为 0。两份最近 40 个原生接收至发送时长的 P95 分别为 528 和 396 ms。录像与诊断无同步时间锚，不能把某次过期直接归到某帧。原生已准备后被替换的帧有实测计数，GC、GL 与推理线程的长尾占比仍需 Profiler。

现有 Flutter 专项 36/36 通过。下一阶段优先补有界脱敏时间线和清层原因，再决定转换、调度或清层语义的最小修复。静态 12 组结论保持，真人动态连续性及稳定模式对照待验。详见 [W05.5-A 排查报告](W05_5A_REALTIME_VISION_AUDIT.md)。本轮只归档证据与方案，停在 W05.5-A。

## W05.5-B1 实时视觉时间线

Debug 为取景页增加容量 240 条的时间线，区分拒绝结果、业务清除、实际绘制状态和用户停用，按原因与模式统计空窗。紧凑诊断显示本轮单调 T+ 及短事件号，复制在手机上完成。新增 [开发报告](W05_5B1_VISION_TIMELINE.md) 与 [B 手机复测步骤](W05_5B1_B_DEVICE_CHECK.md)。本阶段沿用视觉 v1、正式几何与模型参数。

Flutter 185/185、专项 40/40、Android 原生 74/74，静态分析、Debug 构建、同证书 v2 及包内资源核验通过。交付 [w055-b1-debug.apk](calibration/builds/w055-b1-debug.apk)，SHA-256 `7C99886110195E956B230E76BB0CD456CEBFB0B66DD410C5714C4ED8D86E60BF`。停在 W05.5-B1，等待 B 回传两种模式下可按 T+ 对齐的录屏和 JSON。

## W05.5-B1-R1 空窗原因分段修正

旧实现将「无人 → 有主体但不可绘制」的后段计入无人，可控时钟测试已复现。R1 同时保留完整连续区间和原因分段，修复不会改变叠层实际表现。旧 B1 如有完整逐条事件可复算，若缺失起点、切分或结束则只使用有证据的局部时间。Flutter 全量 188/188、专项三轮各 14/14、原生 74/74，静态分析及 Debug 构建通过。新版 [w055-b1-r1-debug.apk](calibration/builds/w055-b1-r1-debug.apk) 的 SHA-256 为 `BA4D731941E8F7F976E831BB30441A50A2FE90B4B304BC56AC8D1DF6F3E541F2`，同证书 v2 及资源验证通过。等待 B 按 [R1 手机步骤](W05_5B1_B_DEVICE_CHECK.md) 复验。

## W05.5-B2 姿态有效性观察

B 的两段录像可见地面局部出现骨骼，第二段约 77.8 秒最后可读画面显示 17 点。两份视觉回执均为摘要，分别为 377、288 个接收结果，最近 40 个原生接收至发布 P95 为 213、134 ms；前一份含 RAW→STABLE 切换，原异常帧无逐条坐标可复算。

独立判断模块从当前会话、当前几何、有效的原始结果输出状态、原因和两种引导使用条件。Debug 保留原始骨骼供观察，「复制完整AI诊断」明确区别摘要并保留原始快照和时间线。本轮无需新增原生接口。Flutter 203/203、专项 47/47、原生 74/74，静态分析、Debug 构建、v2 同证书及资源核验通过。新版 [w055-b2-debug.apk](calibration/builds/w055-b2-debug.apk) 的 SHA-256 为 `F68DBBF85D8CBB60507432BD8D9288B9785C78947DCAB2FDB0F44B5FFCE70E6B`。见 [开发报告](W05_5B2_POSE_VALIDITY.md) 和 [B 手机步骤](W05_5B2_B_DEVICE_CHECK.md)。停在 W05.5-B2，真实误报与误伤率待验证。

## W05.5-B2-R1 引导资格确认与诊断文件

只露脚轮次在 T+4159 ms 一度单帧放行，T+4353 ms 转无人。帧 32 有清层回执，原始坐标缺失。两个 Word JSON 在 50,000 字符处中断。新增独立连续资格，位置至少 2 帧并跨 220 ms、全身至少 3 帧并跨 300 ms。两侧时间跨度分别使用原生分析接收和 Dart 收包时钟，原始骨骼照常显示。可通过 Debug 面板用 Android 系统界面保存完整保留时间线的 UTF-8 文件。

Flutter 全量 210/210、专项三轮各 7/7、原生 74/74。静态分析、Debug 构建、同证书 v2 及资源通过。交付 [w055-b2-r1-debug.apk](calibration/builds/w055-b2-r1-debug.apk)，SHA-256 `56A547C9A70F6CB83DD746B5420BC6FB7FF28A619E06F9CB9EFB319342850BB0`。见 [开发报告](W05_5B2_R1_GUIDANCE_ELIGIBILITY.md) 和 [B 手机复验](W05_5B2_R1_B_DEVICE_CHECK.md)。停在 W05.5-B2-R1，等待真机复验；原生耗时超过 450 ms 保留为后续性能专项。

## W05.5-C1 实时姿态性能专项

B2-R1 真机正常站立及举手时出现过期清层。第 2 轮已恢复连续空窗 54 次、最长 3,846 ms。第 4 轮 T+2.9 秒下半身出现异常骨骼和 17 点，旧文件时间线自 T+8.707 秒才有逐条记录，无法核对当时实际资格。C1 将原生准入移至转换前，控制为单槽位，移除可被替换的等待 Bitmap，并独立保留关键资格、会话和长空窗事件。450 ms 有效期、资格门槛、模型及校准坐标继续沿用。

Flutter 全量 212/212、专项三轮各 33/33，Android 全量 76/76、专项三轮各 3/3。静态分析、Debug 构建、同证书 v2 及资源核验通过。交付 [w055-c1-debug.apk](calibration/builds/w055-c1-debug.apk)，SHA-256 `A74A3105A9DDAAB7228C778A1204801AC0BBB3035F931F5201EBE7A5898E2D4A`。见 [开发报告](W05_5C1_REALTIME_PERFORMANCE.md) 和 [B 手机复测](W05_5C1_B_DEVICE_CHECK.md)。停在 W05.5-C1，真人连续性及有效更新频率待同条件对照。

## W05.5-C3 真机性能归档与第五周结项

C1 真人正常轮的会话到达过期从 42/235（17.87%）降至 17/242（7.02%），本轮新鲜非空结果 3.02 → 5.31 Hz，已恢复连续空窗累计 22.605 → 1.526 秒、最长 3.846 → 0.724 秒，最近 40 帧 P95 365 → 246 ms。820 ms 长尾对应 724 ms 空窗并恢复。回执支持达到开发所需性能基线，保留冷启动、热态、其他设备和动态场景观察，现阶段不再改底层链路。

关键缓冲无覆盖，确认下肢构图四次误放行全身资格。朝地无人后重新累计 3 帧、跨度 378 ms，位置与全身同时确认，403 ms 后收到无人结果撤销。现有证据不支持旧会话或几何继承，异常帧真实坐标及逐点概率缺失。问题归为 P1，作为正式人体构图引导启用前的阻塞，自动快门维持关闭。推荐在消费资格前加安全判断和降级，按必要证据补最少几何规则，暂缓第二模型。第五周基础视觉可结项，12 组静态坐标保持已验收，现有确认与生命周期机制、已删除评分及暂不接云端 API 继续沿用。专项 29/29 通过，详见 [C3 审查报告](W05_5C3_PERFORMANCE_AND_FALSE_POSITIVE_AUDIT.md)。停在 W05.5-C3。

## W05.6 第五周基础视觉正式结项

第五周基础视觉已结项。C1 真机性能达到后续开发基线，正式人体引导仍关闭，P1 误放行作为功能启用前阻塞，自动抓拍维持关闭。12 组 1.0× 静态分析到预览的映射继续有效。历史 C1 全量与 C3 专项结果归档，本轮复核 C1 APK 摘要。

全新会话从 [第五周验收](W05_FINAL_ACCEPTANCE.md) 和 [第六周开发交接](W06_DEVELOPER_HANDOFF.md) 开始，保留 [C3 审查](W05_5C3_PERFORMANCE_AND_FALSE_POSITIVE_AUDIT.md)。W06.0 仅是建议前置阶段，A/B 手册 06.1–06.3 仍沿用。当前无需重复校准或安排复测，待 W06.0 规则明确后再确定最小真机验收。停在 W05.6。

## W06.0 第一阶段 · A 侧人体引导准入

A 在 W05 归档 `6f9d440ba1cb80e9fcb538ec45d994cd219543f0` 上完成 Dart 消费侧位置／全身独立判断。各能力分别要求当前 RAW 证据适用且对应自己的跨帧确认。正式输出固定关闭。Debug 面板显示假设准入，既有关键时间线同条记录保存候选与消费决策、原因和规则版本，并标明撤销关联的已清除帧。可靠半身在位置条件成立时保留位置，失效或会话／几何切换后重新累计。

B 可先核对 [W06.0 开发报告与证据契约](W06_0_GUIDANCE_ADMISSION.md) 中的字段、同帧关联方式和合成采集样例，重点确认同帧原生时基、模型转正 crop、真实 `inFrameLikelihood` 及缺失语义。异常帧原始证据仍缺，P1 继续阻塞正式引导。Kotlin、生产视觉 v1 与 C1 基线沿用原实现。本次交付基于电脑验证，停在 W06.0 第一阶段。

电脑端视觉专项 106/106，静态分析无问题，全量复跑 218/218。首轮滤镜导出模拟错误用例失败一次，W05 归档副本导出专项 7/7、全量 212/212，均未复现。原生 JVM、APK 与真机本轮未测。

## W06.0 第二阶段 A · Debug 人体引导证据

基线 `459846d50a64f8ca7a3b8b0cdba9578d0185d8c5`。Debug 时间线新增每轮 12 组证据记录，分别保留位置和全身实际累计的至多三张 RAW 贡献帧。同帧双资格确认合并，撤销优先关联到确认组。轮次重置清除历史点和原生时间基准，继承资格不产生本轮确认事件。手机系统文件导出带明细，两种复制只增加统计。见 [阶段报告与导出契约](W06_0A_GUIDANCE_EVIDENCE.md)。

B 可核对原生时间、转正 crop 和真实 `inFrameLikelihood` 的同帧关联。C3 原始异常点仍待真机采集，P1 继续阻塞正式人体引导。本阶段只交付 A 侧 Debug 采集，停止于第二阶段 A。

电脑验证视觉专项 110/110、静态分析无问题、全量最终复跑 222/222。此前串行复验再现一次既有滤镜导出模拟 `disk full` 的间歇失败。真机保存与性能待验。

## W06.0 第二阶段 C · B 原生诊断集成与独立包

从共同基线 `35c63a3c06eefc2e1815a0142072e4de1af60e4c` 本地快进到 B 完整回执 `7fb37356b3c5e55db56437912e314fd143401466`，B 代码提交 `c25f2689aecab30f8f1286117d9066cfc96a99cb` 保留。Flutter 在 Debug 时间线中解析独立原生点，连续贡献帧及空主体撤销帧可同时保留原始坐标、点状态和真实 likelihood。原生／业务诊断解析隔离，正式引导固定关闭，C3 P1 待真机采集。A 本阶段未修改 Kotlin。

静态分析无问题，视觉协议专项 113/113，Flutter 全量降低并发后 225/225，Android Gradle Debug JVM 81/81。独立交付包 [w060-c-debug.apk](calibration/builds/w060-c-debug.apk) 通过 v2 签名、C1 同证书、资源和权限核验。阶段包 SHA-256 为 `B28A8D92A6A7C5342AEAE87644E6FD75D648A452E01CA2FCE56ADCDE358CBA50`。真机安装、运行及文件保存待测，交付由规划端审阅后安排。详见 [集成报告](W06_0C_NATIVE_EVIDENCE_INTEGRATION.md) 和 [B 真机清单草案](W06_0C_B_DEVICE_CHECK.md)。

## W06.0 第四阶段 A · 真机误报回放与准入补强

在 `1b6d57616c036fb8814ccc1b1f7264aca63064c7` 上复算 4 轮共 28 组去重真机证据。r29 会话 6 帧 39 的旧位置确认在实际贡献帧回放中重现，新规则拦截该位置确认。其余 27 组保存的确认快照结果一致，其中两组为真人局部。准入 `W06.0-2` 联合判断躯干轴倾角、肩部侧边距离和点云紧凑程度，命中后仅以干净后续帧重新满足既有确认窗口。

静态分析无问题，专项 116/116，D 盘本地真实快照回放 1/1，全量 228/228。电脑验证完成，等待规划端审核后安排后续打包。正式人体引导保持关闭，P1 待 B 对真实杂物误报、远处及倾斜贴边真人复验。本轮未打包、提交或推送。 [阶段报告](W06_0D_GUIDANCE_GEOMETRY_GUARD.md)

## W06.0 第四阶段 B · 独立包与真机回归准备

以第四阶段 A 原实现构建 `W06.0-D`，本轮静态分析无问题、专项 116/116。[w060-d-debug.apk](calibration/builds/w060-d-debug.apk) 为 227,608,855 字节，SHA-256 `33F5DE4F91C3CE3CA891E552C2FA0AB46BA18087E73234426DC35B86EDB0EC4F`。阶段副本以 C 的现有证书签为 v2，542 个非签名条目与原始构建逐项一致。APK 对齐、权限和资源核验通过，两个历史安装包已复核。具备覆盖安装的同包名及同签名条件，真机尚未实测。

复验以触发证据、关键和普通时间线交叉核对几何拦截、恢复和再次拦截。正式引导固定关闭，P1 待规划端安排真机回归。本阶段未提交、推送或发送给 B。 [交付核验](W06_0D_GUIDANCE_GEOMETRY_GUARD.md) · [B 真机清单](W06_0D_B_DEVICE_CHECK.md)

## W06.0 第五阶段 A · 真实误报联合回放与拓扑补强

在 `c896feffc7bc11c0863f703eaef3906c47a8145f` 上复算 C/D 两版共 62 组真机触发记录。W06.0-3 保留 C r29 历史拦截，增加双侧躯干与下肢倒置联合拒绝，以及仅影响全身的面部躯干带判断。局部连续链复现 D r24 塑料袋位置及全身旧确认并分别拦截，D r21 帧 58 拦截全身并保留位置。正常场景为主的其他留存组无新增拦截。两个能力分别恢复，仍用现有 220／300 ms 及帧数门槛。

本阶段静态分析无问题、视觉专项 119/119、真实联合回放 2/2、串行全量 231/231。两次指定双并发全量各 230/231，均再现既有滤镜 P2。对照及复验见 [阶段报告](W06_0E_GUIDANCE_TOPOLOGY_GUARD.md)。正式引导固定关闭，P1 待新包获批和真机复验。本轮未打包、暂存、提交或推送。

## W06.0 第五阶段 B · 独立包与真机回归准备

保留第五阶段 A 原实现构建 `W06.0-E`。本轮静态分析无问题、专项 119/119。[w060-e-debug.apk](calibration/builds/w060-e-debug.apk) 为 227,612,951 字节，SHA-256 `6349F6F04EFE0E92DA1CB4098C7D96417FFBF3B41317A9D4DF2FDE9FFC6F392E`。阶段副本经 D 同证书 v2 签名、对齐、权限、资源及内容核验，具备覆盖 D 的签名条件，安装尚待实测。正式引导固定关闭，P1 待真机。本阶段未暂存、提交、推送或直接发送 B。 [交付核验](W06_0E_GUIDANCE_TOPOLOGY_GUARD.md) · [B 真机清单](W06_0E_B_DEVICE_CHECK.md)

## W06.1 第一阶段 · 单步拍摄引导界面

新增独立的 `ShotGuidance` 展示数据和 `ShotGuidanceOverlay`，每次显示一条动作与依据，可展开解释并在当前页面会话关闭。相机入口默认无提示数据，显示仍受固定为 false 的正式引导开关控制。测试数据仅在独立测试宿主使用。电脑端静态分析无问题，组件专项 7/7，相机与控件回归 26/26，串行全量 238/238。未连接真实视觉、接入 API 或生成 APK，P1 继续待验。本阶段停在界面交付，等待规划端审阅。

### 第一阶段 1A · 安全区布局适配

相机和独立测试宿主共用 `ShotGuidanceOverlay` 的安全区内定位。常规竖屏居中，短横屏使用顶部按钮与相册之间、中央控制组左侧的空间。收起状态按系统字体尺寸检查动作和依据是否完整放得下，解释可在提示区内滚动，关闭按钮维持 48×48 逻辑像素。空间不足时隐藏引导。

电脑验证覆盖 390×844（1 倍）、320×568（2.5 倍）、640×360（1 倍和带安全区的 1.5 倍）及 520×232（默认字号可显示，带安全区且 2.5 倍时隐藏）。验证展开、收起、关闭、触摸穿透、快门和临时隐藏恢复。静态分析无问题，组件 12/12，相机与控件 26/26，串行全量 243/243。正式引导仍关闭，真机、真实视觉接入和 P1 待验。未生成 APK。

## W06.1 第二阶段 · 单步拍摄动作结果与界面衔接

`ShotActionResult` 是 Dart 内部候选契约，当前只表达全身人像距离步骤。靠近固定配对人物偏小，退后固定配对人物占比偏大。距离合适、证据不足和当前不可引导分别保留，连同缺少结果均映射为空提示。`toShotGuidance` 提供中文文案和按动作固定的展示 ID，复用现有组件的展开、切换和会话关闭状态。

测试宿主使用合成决策贯通转换和组件。正式相机继续无默认提示，`GuidanceAdmission.formalEnabled` 固定为 false。真实规则、阈值和未来 B 侧输出的适配留待确认，P1 仍待真机回归。本轮未改视觉准入或原生协议，未生成 APK。

静态分析无问题，转换逻辑 4/4，组件及衔接 15/15，串行全量 250/250。相机回归首轮 25/26，复现已登记的滤镜导出模拟 `disk full` 间歇失败，相同命令复跑 26/26。

## W06.1 第三阶段 A · 可配置的全身人像距离决策

`decideShotDistance` 接收上游证据状态、可缺省的人体高度占有效取景高度的归一化比值，以及调用方显式提供的 `ShotDistanceTarget`。不可用优先返回 `unavailable`。证据不足、比值缺失、非有限或超出 `(0, 1]` 时返回 `insufficientEvidence`。有效比值低于下限时建议靠近，高于上限时建议退后，两个边界及区间内返回 `distanceSatisfied`。区间须满足有限的 `0 < minimumRatio < maximumRatio <= 1`，无效配置在构造时抛出 `ArgumentError`。

合成测试使用的 `[0.50, 0.75]` 仅用于分支和边界验证。完整展示链路复用 `ShotActionResult`、`toShotGuidance` 和 `ShotGuidanceOverlay`。真实高度的测量端点、有效取景分母及证据可靠性待 B 核查，正式目标区间和稳定策略仍待确认。正式相机入口与准入保持原样，正式引导关闭，P1 待真机回归。

静态分析无问题，距离决策 7/7、动作转换 4/4、组件及衔接 17/17、相机回归 26/26、串行全量 259/259。本轮未复现滤镜导出模拟 `disk full`，未生成 APK。

## 独立 P2-1 · 滤镜导出异常监听

原实现有限复跑未复现。历史 `disk full` 堆栈指向第二次 `WorkStore.export` 调用。两个调用可以共享同一底层导出批次，但分别从各自的外层 Future 抛出同一个夹具异常。顺序等待会让第二个 Future 在注册断言之前完成。使用 D 盘临时 Dart 脚本让第二个 Future 先失败，顺序注册稳定报未处理异常，同步注册两个监听则均可观察到。

只修复滤镜测试，在等待前同时注册两个断言。成功与失败各覆盖立即返回和手动释放两个时序，保持底层调用恰好一次、状态落盘和原片保留的检查。清理临时目录前等待存储任务收尾。生产去重、导出队列及其错误传播保持原样，编辑器超时留在独立 P2。

静态分析无问题，目标四场景重复 10 轮共 40/40，滤镜专项 9/9，相机回归 28/28，双并发全量两轮均 261/261，串行全量 261/261。仅验证电脑端夹具，无真机导出或真实低存储测试。

## 独立 P2-2 · 编辑器固定种子超时

原实现复现历史种子 2026 的 5 个超时。双并发全量 256/261，编辑器单文件随机顺序 14/19，单文件默认顺序 19/19。随机顺序先从图库打开编辑器，后运行独立目录测试。首个失败为目录测试的 30 秒超时，随后缺原片、横屏保存、Android 返回和晚到预览四项在 `openEditor → settle → pumpAndSettle` 超时。

D 盘临时实验确认 `rootBundle` 的 `assets/filters/filters.json` 缓存 Future 来自上一用例的模拟时钟队列。随后用例拿到同一个 Future，正常目录加载没有完成，同时绕过缓存可读取同一份打包清单。编辑器初始化在目录读取后才载入会话、检查原片和解码，因此后续用例一直调度加载指示器。

修复仅在每个编辑器测试收尾时移除这一个清单缓存键。预热监听放入 `finally` 清理，回调释放自己收到的图片引用，保留原有解码等待、页面等待和业务断言。生产编辑器、存储和渲染没有改动。本阶段只验证电脑端测试隔离，未做真机验证。

静态分析无问题。编辑器专项默认顺序 19/19，种子 2026 三轮、种子 77 和 314159 各一轮，均为 19/19。种子 2026 的双并发全量两轮、默认双并发全量、默认串行全量均为 261/261。

## W06.1 第四阶段 A · 全身站立人像高度代理量研究

测试侧使用实际 `VisionCoordinateMapper` 将同帧 RAW 关键点投影到预览局部，以 `visible.height` 作分母。仅建议优先实测面部有效点中位数到双踝均值，最高脸点至最低脚踝作为配对备选，全点跨度保留作诊断。合成举手使全点跨度增加 12–14 个百分点，两个脸踝代理在相同夹具中保持原值。历史确认贡献 152 帧去重后有 144 帧使用同会话矩阵纳入主表。头部出画、紧凑倾斜侧边和塑料袋误报仍需要现有准入拦截。

静态分析无问题，合成专项 9/9、相关专项 108/108、D 盘只读历史回放 1/1，双并发及串行全量均为 270/270。待 B 核对真实端点、取景边界、直立适用范围和 P1 真机表现。现有 v1 足以计算代理量，未接入正式相机、未新增阈值，正式引导仍关闭，未生成 APK。 [测量报告](W06_1A_DISTANCE_MEASUREMENT_STUDY.md)

## W06.1 第四阶段 B · RAW 距离代理量与 Debug 标定

复用 W05 同帧筛点及原生预览物理像素投影，在 Debug 接受帧完成资格更新后记录 A/B/C、有效端点与缺失原因、当前单帧状态和 W06.0 全身假设准入。独立缓冲上限 300，轮次重置清空，边界及过期清除当前值。展开面板显示比例，完整文件才导出历史，紧凑诊断仍保留原显示。电脑合成满缓冲距离区块 236,794 字节。

未接入正式拍摄决策、未新增阈值，`formalEnabled = false`；W06.0-3、原生协议与模型未改。待规划端审阅独立 Debug 包方案后进行真机标定，P1 继续待验。 [诊断报告](W06_1B_DISTANCE_MEASUREMENT_DIAGNOSTICS.md)

静态分析无问题，专项最终 42/42，视觉及引导相关专项 136/136，双并发及串行全量最终均 277/277。首轮专项 41/42、两种全量首轮各 276/277，均为相机脚本的摘要按钮点击位置问题，调整后通过。未生成 APK。

## W06.1 第五阶段 · 独立 Debug APK 交付

基线 `69721255d12e12664189b45c459c785116ad9e9f`，以 `--dart-define=VISION_BUILD_STAGE=W06.1-B` 构建成功，静态分析无问题、指定专项 42/42。唯一交付副本 [w061-b-debug.apk](calibration/builds/w061-b-debug.apk) 为 **199,924,190 字节**，SHA-256 `3B1B758A51BEC7FDDA770F2EF392A30E6693AD6EDAD9FB237F47B0BD41103792`。副本通过与 D/E 同证书的 v2、v3 签名和对齐检查，542 个非签名条目与默认输出逐项一致。E 包摘要如旧，正式人体引导仍关闭，具备安排覆盖安装的静态条件。待规划端审阅后安排真实安装、运行时诊断和标定。未向 B 发送、未执行 Git 写操作。 [交付核验](W06_1B_DISTANCE_MEASUREMENT_DIAGNOSTICS.md)

## W06.2 第一阶段 · 双圆视觉组件

基线 `4048db6abddbc49e1b340ab7780beec2e66baa48`。按规划端调整，W06.0 P1 与 W06.1 距离标定联合真机测试暂缓，W06.1-B 安装包保留。双圆接收外部 `hidden / aligning / aligned`、已转正及镜像的归一化点和有效预览局部逻辑矩形。不修改取景坐标链路。画面采用描边空心目标环、小实点和预留端距的方向箭头，已对齐显示对勾和文字。绘制层不参与命中测试。

位置和距离共用单步提示槽与会话关闭状态。临时隐藏可恢复，主动关闭后坐标更新仍隐藏，外部从禁用切回启用才恢复。无效坐标、预览区域或撤下数据时清除，不吸附到边缘。正式相机没有双圆数据来源，正式引导保持关闭。真实锚点、正式目标、对齐条件、动作稳定和真机表现待后续阶段。四张 Flutter 合成场景截图存于 `D:\DevTemp\w062-alignment-preview`，未加入仓库。

静态分析无问题，双圆专项 8/8，单步引导与相机回归 56/56，双并发及串行全量均 285/285。首轮双圆专项 7/8，绘制断言漏计环和点的描边绘制，修正测试后通过。未生成 APK，未暂存或提交 W06.2。

### W06.2 第一阶段 1A · 双圆视觉精简与小屏排版

位置提示改为「对准目标圆／让白点进入圆环」和「已对齐／人物位置合适」，320 逻辑像素宽的常规字号保持两句各一行。已对齐只绘制薄荷绿目标圆及圈内对勾，隐藏跟随点和箭头。未对齐保留白色环、点和方向箭头，减轻深色描边。箭头几何和真实圆心均保持原样。

目标靠近顶部提示时，只在既有安全区域允许的情况下把提示下移。靠边时保持圆心并裁切画面，目标与快门重叠时纯绘制层不参与命中测试。真实相机控件的全面动态避让留待真实布局接入。保留原版四张预览，七张新图位于 `D:\DevTemp\w062-alignment-preview-1a`，均为实际 Flutter 组件渲染。正式引导仍关闭，W06.1-B 原包保留。

静态分析无问题，双圆专项最终 11/11，既有单步引导及相机回归 56/56，双并发和串行全量均 288/288。首轮专项 10/11，旧断言仍要求两输入重合，按本轮略错位夹具改为分别验证两点投影后通过。本轮未暂存、提交、推送或生成 APK。

## W06.2 第二阶段 · 距离与迟滞判断

基线 `08938d1d1b0c70ee48efe131e5428ce78df45d54`。跟随点与目标点沿用转正和镜像后的有效预览归一化坐标。判定与绘制共用坐标边界和宽高缩放，判定根据局部欧氏距离除以预览短边，保留合法的大于 1 的距离。

阈值由调用方显式提供，构造时校验有限且满足 `0 < enterRatio < exitRatio`。对齐前按进入线判断，对齐后按退出线维持，两线等号均包含。无效输入立即返回 hidden 且两种距离均为空。调用方回传上一结果，并在目标、几何或会话变化时显式重置，坐标正常更新不隐式重置。V12 的 0.04 和 0.07 只存在于测试。组件沿用 1A 文案、绘制、互斥和会话关闭状态，正式引导仍关闭，未接真实视觉或连续帧稳定逻辑。

静态分析无问题，距离判断及双圆组件专项 19/19，单步引导与相机回归 56/56，双并发及串行全量均 296/296。未修改 1A 视觉样式，保留既有截图及 W06.1-B APK，未打包或执行 Git 写操作。

## W06.2 第三阶段 · 连续有效观测与双圆稳定反馈

基线 `b4332a03a0de1d382ba4b1c504683c7a809ff986`。新增独立 `ShotAlignmentTracker`，接收作用域令牌、帧号、归一化主体点和目标点、有效预览矩形、证据资格、接收时间及上游有效截止时间。接收时间、截止时间和调用时传入的判断时间使用同一单调时钟。快照提供展示状态、有效观测、像素和归一化距离、确认计数与隐藏原因。

阈值、确认次数和最大间隔由调用方显式提供。达到进入阈值的连续新鲜帧累计确认，未确认时越过进入线清零。只有稳定确认后才按退出阈值维持，越过退出线当帧恢复未对齐。最大间隔包含等号，上一帧截止时间处开始视为断档。到达当前帧截止时间或收到当前失效证据时清除坐标、距离及计数，恢复时重新累计。0.04／0.07、3 次和 350 ms 仅用于合成测试，确认次数为 1 的连续新鲜观测与第二阶段单次迟滞兼容。

目标、几何、会话变化时由调用方 `beginScope` 获取新令牌，正常坐标更新沿用原令牌。延迟结果须携带产生时的令牌，旧令牌、重复或乱序帧以及接收时间异常均不能覆盖新鲜结果。显式 `invalidate` 保留帧号顺序，撤销时间及之前接收的观测不能恢复。调用方通过 `snapshot(now)` 读取新鲜状态或主动撤销，未来由现有过期和页面生命周期事件驱动界面刷新。

组件测试将快照送入既有双圆绘制，验证白色引导、绿色对勾、证据失效撤下及重新确认。用户关闭仍由提示层管理，之后的观测不会重新打开，距离和位置提示继续互斥。正式相机仍没有双圆输入，`GuidanceAdmission.formalEnabled` 为 `false`。真实主体锚点、目标生成、生产配置、生命周期接线及真机体验留待后续验证。W06.1-B 原包 SHA-256 与交付记录一致。

静态分析无问题。跟踪器 14 项（含 A–F 序列）、距离判断 7 项、双圆组件及绘制 13 项，共 34/34。首轮专项 33/34，新增测试漏掉绿色圆环和对勾之前的深色描边，修正绘制顺序断言后通过。单步引导、距离决策与相机回归 56/56，双并发及串行全量各 311/311，均首轮通过。未生成 APK，未执行 Git 写操作。

## W06.3 第一阶段 · 原创姿势参考轮廓

基线 `602b7414d831c827d76eeec5467dfb83b13ec78a`。新增两幅独立的 Bézier 轮廓，`reference_relaxed_front`（自然站姿）和 `reference_soft_turn`（轻侧身）。自然站姿的肩线稍有落差，手臂与躯干留出窄缝，双脚自然分开。轻侧身通过收窄远肩、近臂覆盖髋侧、单腿支撑和另一腿微屈表现朝向。两者共用 300 × 760 设计坐标，全身约 7.7 个头高，头、双肩、髋、双踝和脚底基线是绘制参考。左右按人体自身命名，镜像只改变显示位置。展示 ID 与原生 `stand_relaxed`、`hand_up`、`hand_on_hip` 分属不同用途，当前没有匹配映射。

`PoseReferenceOverlay` 在指定区域内居中等比缩放，位置与有效预览矩形均用叠层局部逻辑像素表示。绘制裁切到有效预览与宿主交集，裁切不移动锚点。透明度由调用方提供，暖白圆角线条配低透明深色衬线，轮廓内保持透明；`IgnorePointer` 保持点击与双指手势。空模板、禁用、零透明度或非法参数时隐藏。此阶段仅通过独立测试宿主展示，正式相机没有入口，正式人体引导仍关闭。真实锚点映射、前摄联调、姿势选择与遮挡策略待后续验证。

八张实际 Flutter 图位于 `D:\DevTemp\w063-pose-preview`，含原始两姿势对照、浅深背景、横屏、小屏及镜像。预览背景由测试绘制，截图和临时脚本均在仓库外。

电脑验证中静态分析无问题，组件专项 9/9，双圆、单步引导、距离决策及相机回归 90/90，双并发和串行全量均首轮 320/320。首次预览遇到本机 Matrix4 版本缺少所用方法，改为已支持的缩放矩阵加平移；首次专项修正测试常量表达式后为 7/9，随后两项几何断言改用 `1e-9` 误差容限以反映浮点舍入。未打包或执行 Git 写操作，历史 W06.1-B APK 摘要与交付记录一致。

### W06.3 第一阶段 1A · 姿势轮廓自然化

自然站姿用轻微不等高的肩线、大小不同的臂侧留白和偏向人体左侧的髋部表达放松重心。左腿支撑、脚尖近朝镜头，右脚轻微外转和错位。双手改用从腕部逐渐收窄至圆润指尖的连续曲线。轻侧身向原图左侧转体，头部偏向胸廓前侧，远肩收短、近肩更完整，远侧前臂接在胸廓遮挡边缘，近手压在髋侧。双足方向一致，前脚伸出半步，膝踝过渡平缓。

同步更新头部、双肩、髋部、双踝设计锚点，保留 `300 × 760` 设计区、`floorY = 738` 和稳定模板 ID。测试用肩线、臂侧留白、双踝错位和脚底截面的实际几何替代固定路径段数。组件尺寸变换、镜像、透明线型及触摸穿透沿用原实现。

12 张审阅图存于 `D:\DevTemp\w063-pose-preview-1a`。两张前后对照采用同尺寸、同落日背景的 Flutter 截图，左为原版、右为 1A。原八张截图保留在原目录。另附缩略图和仅供核查的锚点图。轮廓为二维姿势参考，具体转体角度、真人贴合和复杂取景背景下的辨识度留待真机。正式人体引导仍关闭。

电脑验证中静态分析无问题，姿势专项 9/9，双圆、单步引导、距离决策及相机回归 90/90，双并发及串行全量均首轮 320/320。未打包或执行 Git 写操作。
