# 光迹 Android · B 同学与 A 同学对接清单

> 版本：v2.0  
> 日期：2026-12-08  
> 仓库：<https://github.com/6wxdx66/ai-camera-mvp-backend>  
> 代码基线：`ad2410e` + AI 引导/ML Kit 更新（main）
> 真机测试：B 的手机（荣耀 X50i+ / Android 14）  
> 基线提交：`484d955`  
> 适用平台：Android 真机 / Flutter

---

## 0. 一句话结论

B 已经把 **CameraX 原生相机、构图评分、光线判断、多人跟踪、姿势角度、自动抓拍资格和 Flutter 桥** 推到仓库。

A 现在要做的不是重写，而是：

1. 把 `client/android` 里的 Kotlin 原生层合入自己的 Flutter Android 工程；
2. 补 Manifest、Gradle 依赖和 MainActivity；
3. 构建可安装 APK 并交给 B；
4. 提供构建信息；真机测试和 12 组数据由 B 用自己的手机完成。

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
│   ├── guidance/              分步引导/方案/偏好
│   │   ├── guidance_engine.dart
│   │   ├── composition_templates.dart
│   │   ├── guidance_overlay.dart
│   │   ├── preference_dialog.dart
│   │   └── preference_store.dart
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
| CameraX 预览、拍照、原片路径 | 是 | 合入工程并保证构建 |
| 对焦/曝光/变焦/闪光原生控制 | 是 | 接 UI 控件 |
| 构图评分、光线、姿势、跟踪规则 | 是 | 展示层消费事件 |
| Flutter MethodChannel/EventChannel | 是 | 确认参数与回调 |
| Flutter 页面/导航/权限 UX | 提供参考页 | 最终 UI 与状态机 |
| Android 宿主、包名、Gradle | 提供原生源码和依赖说明 | 维护实际工程 |
| APK 构建 / 签名 | 提供代码 | 打包、签名 |
| **真机测试 / 12 组校准 / 设备矩阵** | **是，使用 B 的手机，由 B 操作和记录** | 提供可安装 APK 和构建说明 |
| 模型许可与二进制 | 接口 | 提供模型与许可 |

---

## 3. A 的接入步骤

### 3.1 拉最新代码

```bash
git pull
```

确认提交：

```text
ad2410e feat(android): add three-aspect viewport and W02.3 metadata
（main 最新还包含 AI 引导、ML Kit 与偏好对话）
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
    implementation "com.google.mlkit:face-detection:16.1.7"
    testImplementation "junit:junit:4.13.2"
}
```

> `com.google.mlkit:face-detection:16.1.7` 是分步引导的人脸检测依赖；
> 不加会在 `FaceSubjectDetector.kt` 编译失败。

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
  shared_preferences: ^2.3.2

flutter:
  assets:
    - assets/rules/
    - assets/filters/
    - assets/pose/
    - assets/models/
```

A 的工程需要同步这些依赖和 assets。

### 3.8 构建 APK

```powershell
flutter doctor -v
flutter pub get
flutter build apk --debug
# 或 release
```

把 APK 和构建信息发给 B。**真机由 B 用自己的手机安装、操作、记录 12 组数据**，A 不需要自备测试机。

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
| `start` | `lens`、`targetRotation`、`aspectRatio` | `sessionId`、能力表 |
| `stop` | 无 | `null` |
| `capture` | `requestId` | `path`、EXIF、尺寸、矩阵、`cropRect` |
| `setControls` | `zoom`、`exposure`、`flash`、`focusX`、`focusY` | `isFocusSuccessful` |
| `setFilter` | 滤镜 recipe | 规范化 recipe |
| `renderPhoto` | `inputPath`、`recipe` | 成片路径、宽高 |

### 4.3 `start` 能力表

```json
{
  "sessionId": "uuid",
  "aspectRatio": "4:3",
  "viewSizePx": {"width": 1080, "height": 1440},
  "contentRect": {"x": 0, "y": 0, "w": 1080, "h": 1440},
  "cropRect": {"x": 0, "y": 0, "w": 1, "h": 1},
  "cropSpace": "normalized_capture",
  "sourceWidth": 3000,
  "sourceHeight": 4000,
  "rotationDegrees": 0,
  "previewMirrored": false,
  "jpegMirrored": false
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
  "jpegWidth": 4000,
  "jpegHeight": 3000,
  "jpegOrientedWidth": 3000,
  "jpegOrientedHeight": 4000,
  "exifOrientation": 6,
  "rotationDegrees": 0,
  "previewMirrored": false,
  "jpegMirrored": false,
  "contentRect": {"x": 0, "y": 0, "w": 1080, "h": 1440},
  "cropRect": {"x": 0, "y": 0, "w": 1, "h": 1},
  "cropSpace": "normalized_capture",
  "sourceWidth": 4000,
  "sourceHeight": 3000,
  "jpegToViewMatrix": [0.27, 0, 0, 0, 0.27, 0, 0, 0, 1],
  "viewToJpegMatrix": [3.70, 0, 0, 0, 3.70, 0, 0, 0, 1],
  "reused": false,
  "recipeId": "original",
  "recipeVersion": 1
}
```

- 同一 `requestId` 重复调用返回完整 metadata，`reused=true`。
- 写盘先写 `.tmp`，成功后 rename，避免半张文件。
- 原片在应用私有目录，不写公共相册。
- 点按对焦返回 `{"isFocusSuccessful": true/false}`；没有请求对焦时为 `null`。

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

### 4.7 标尺校准（ruler.svg）

B 已把 `ruler.svg` 落到：

- `client/assets/ruler.svg`
- `client/lib/camera/ruler_overlay.dart`
- `CoordinateMapper.kt` + JUnit 测试

CameraX 预览页右上角有“打开标尺”按钮。打开后叠加透明标尺：

- A 点：`(0.2, 0.3)`
- B 点：`(0.8, 0.7)`
- 四角：TL / TR / BL / BR
- 中心十字：0.5

在预览页点 A/B 位置，状态栏会显示归一化坐标。与标尺文字一致才算坐标通过。
如果前摄镜像、横竖屏旋转或裁切后 A/B 不一致，先修 `CoordinateMapper`
和相机帧的 `cropRect/rotationDegrees`，不要直接调构图阈值。

### 4.8 W02.3 三画幅

已补 4:3 / 1:1 / 16:9，共享 ViewPort，start/capture metadata 和 12 组表：

- [W02_3_CALIBRATION.md](android/W02_3_CALIBRATION.md)

start 会返回 `viewSizePx`、`contentRect`、`cropRect`、`rotationDegrees`、
`previewMirrored`；capture 会返回 EXIF、JPEG 原始/转正尺寸、
`jpegToViewMatrix`。重复 requestId 也返回完整 metadata。

当前仍待 B 真机：cropRect 是否与 ImageCapture 输出一致、前摄是否只镜像一次、
`isFocusSuccessful` 和 12 组误差。不能把 UI 切了 1:1 当成已校准。

### 4.9 AI 引导 v1（人像）

新增：

- `vision/FaceSubjectDetector.kt`：ML Kit 人脸框 + 眼睛关键点；
- `FrameAnalyzer` 的 `subjects` 事件；
- Flutter `lib/guidance/`：分步状态机、三套方案、原因提示、
  倒计时自动拍、拍后两问偏好、本地 `shared_preferences`。

A 需要加 Gradle 依赖：

```groovy
implementation "com.google.mlkit:face-detection:16.1.7"
```

当前只做人脸，不做风景/美食/全身姿态；自动拍和坐标仍需真机调参。

## 5. 12 周手册完成度

| 周 | 内容 | 当前状态 |
| --- | --- | --- |
| 1 | CameraX 预览、ImageCapture、私有目录 JPEG | 基线完成，待真机 |
| 2 | 对焦/测光、曝光、变焦、闪光、4:3/1:1/16:9 | 共享 ViewPort + 三画幅完成，待 12 组真机 |
| 3 | GPU 滤镜、静态成片 | EXIF+色彩矩阵基线完成，LUT/颗粒/边框待接 |
| 4 | 四类场景模型 | 接口完成，TFLite 模型未包含 |
| 5 | 构图评分 | 公式完成 + JUnit 测试 |
| 6 | 生命周期、断网、干净安装 | 部分完成，待真机 |
| 7 | 姿势模板 | 角度/可见度基线完成 |
| 8 | 多人跟踪 | IoU 跟踪基线完成 |
| 9 | 光影判断、自动抓拍 | 光线规则 + ShutterGate + 倒计时已接；待真机 |
| 10 | 性能测量 | 待真机 |
| 11 | 误判回归 | 待真机样本 |
| 12 | release APK、签名、哈希 | 待 A 的 keystore 和 Flutter 环境 |

---

## 6. B 的真机验收清单（B 的手机）

> 本节由 B 执行，使用 B 的手机（荣耀 X50i+ / Android 14）。A 只提供可安装 APK 和构建信息，不需要自备测试机。

### 第 1 周

- [ ] A 提供的 APK 能在 B 的手机安装
- [ ] 安装后能启动，不闪退
- [ ] 允许相机权限后能看到预览
- [ ] 按快门后返回非空 JPEG 路径
- [ ] JPEG 方向可辨、不是 0 字节
- [ ] 退出取景页再进入，不报相机占用
- [ ] 拒绝权限时有可操作提示

### 第 2 周

- [ ] 点按画面对焦
- [ ] 点按后返回 isFocusSuccessful
- [ ] 曝光补偿不越界
- [ ] 变焦不越界
- [ ] 闪光开关生效
- [ ] 前后摄切换失败能恢复旧输入
- [ ] 横竖屏切换后预览比例正确

### 三画幅 / W02.3

- [ ] 4:3 / 1:1 / 16:9 都能切换并重绑
- [ ] 切画幅后旧选点框消失
- [ ] 横竖屏旋转后旧选点框消失
- [ ] 内容区外点击不对焦
- [ ] 前后摄镜像只发生一次
- [ ] 12 组误差表全部 ≤3%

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

## 7. A 提供构建信息，B 回填真机数据

### 7.1 A 提供

```text
包名：
Flutter / Dart / AGP / Kotlin 版本：
compileSdk / minSdk / targetSdk：
APK 路径 / 构建命令：
构建是否成功：
flutter doctor -v：
错误日志（最后 30 行）：
```

如果 Gradle 报错，请附：

- `android/app/build.gradle`
- `android/build.gradle`
- `android/settings.gradle`
- 完整错误栈

### 7.2 B 回填

```text
测试机型 / Android API：
12 组表：client/android/W02_3_CALIBRATION.md
原片和截图：
首拍是否成功：
JPEG 路径：
```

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
A，Android 代码基线是 ad2410e。

Android 原生层在：
client/android/app/src/main/kotlin/com/guangji/photoguide

接入步骤看：
client/android/README.md
W02.3 表：
client/android/W02_3_CALIBRATION.md

请先做接入和构建：
1. 把原生包合入你的 Flutter 工程
2. 合并 CAMERA 权限
3. 加 CameraX/ExifInterface 依赖
4. 合入 MainActivity 的 configureFlutterEngine
5. flutter pub get && flutter build apk --debug
6. 把 APK 和构建信息发我

真机测试由我用自己的手机完成，不需要你准备测试机。
你只需要保证 APK 能安装，并提供：
包名、Flutter/AGP/Kotlin 版本、compileSdk、APK 路径、构建日志。
12 组表、原片和截图由我回填。报错就发最后 30 行日志。
```

---

## 10. 相关文件

- [Android 接入说明](android/README.md)
- [W02.3 三画幅校准表](android/W02_3_CALIBRATION.md)
- [Word 版对接清单（8 页）](../docs/光迹_Android_B与A对接清单.docx)
- [CameraBridge.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraBridge.kt)
- [CameraController.kt](android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt)
- [CompositionScorer.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/CompositionScorer.kt)
- [CoordinateMapper.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/CoordinateMapper.kt)
- [FaceSubjectDetector.kt](android/app/src/main/kotlin/com/guangji/photoguide/vision/FaceSubjectDetector.kt)
- [GuidanceEngine](lib/guidance/guidance_engine.dart)
- [ruler.svg](assets/ruler.svg)
- [RulerPainter](lib/camera/ruler_overlay.dart)
- [Flutter CameraBridge](lib/native/camera_bridge.dart)
- [CameraPreviewPage](lib/camera/camera_preview_page.dart)
