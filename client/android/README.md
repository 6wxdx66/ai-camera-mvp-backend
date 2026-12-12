# Android 原生层（CameraX）

这个目录是手册第 1–9 周的 Android 基线实现，包名固定为：

```text
com.guangji.photoguide
```

如果 A 的工程包名不同，需要把 Kotlin 文件的 `package` 行和目录一起改。

## 目录

```text
android/app/src/main/kotlin/com/guangji/photoguide/
├── MainActivity.kt
├── camera/
│   ├── CameraBridge.kt        Flutter MethodChannel / EventChannel
│   ├── CameraController.kt    CameraX 预览、拍照、控制
│   ├── CameraPreviewView.kt   AndroidView 预览
│   ├── CaptureStore.kt        原片临时文件 + 原子提交
│   ├── FrameAnalyzer.kt       亮度/对比度 + ML Kit 人脸 subjects
│   └── CameraModels.kt
├── render/
│   ├── FilterRecipe.kt
│   └── PhotoRenderer.kt       EXIF 转正 + 色彩矩阵基线
├── vision/
│   ├── CompositionScorer.kt   构图评分公式
│   ├── CoordinateMapper.kt    预览/裁切/旋转/镜像 -> 标准坐标
│   ├── FaceSubjectDetector.kt  ML Kit 人脸检测 -> subjects
│   ├── LightingJudge.kt       逆光/侧光/顶光
│   ├── SubjectTracker.kt      多人 IoU 跟踪
│   ├── PoseEvaluator.kt       肩肘腕角度
│   ├── SubjectBox.kt
│   └── SceneClassifier.kt     模型接口（模型待接入）
└── shutter/
    └── ShutterGate.kt         自动抓拍资格窗口
```

## 接入到 Flutter 工程

1. 确认 `client/android` 所在的 Flutter 工程已经有 Gradle wrapper。
   如果没有，先在 A 的工程里执行 `flutter create --platforms=android .`。
2. 把 `app/src/main/kotlin/com/guangji/photoguide` 整个目录复制到
   Flutter 工程的 `android/app/src/main/kotlin/com/guangji/photoguide`。
3. 把 `AndroidManifest.permissions.xml` 里的权限合并到
   `android/app/src/main/AndroidManifest.xml`。
4. 修改 `android/app/build.gradle`（Groovy）：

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

5. 确认 `MainActivity` 是 `com.guangji.photoguide.MainActivity`，
   并且 Manifest 的 `<activity android:name=".MainActivity">` 指向它。
6. 在 `pubspec.yaml` 里已经有：

```yaml
permission_handler: ^11.3.1
shared_preferences: ^2.3.2

flutter:
  assets:
    - assets/rules/
    - assets/filters/
    - assets/pose/
    - assets/models/
```

7. 运行：

```powershell
flutter pub get
flutter run
```

## Flutter 侧接口

`lib/native/camera_bridge.dart`：

- `start(lens, targetRotation, aspectRatio)` → sessionId、viewSizePx、contentRect、cropRect
- `capture(requestId)` → 路径、EXIF、JPEG 原始/转正尺寸、矩阵
- `setControls(zoom, exposure, flash, focusX, focusY)` → isFocusSuccessful
- `setFilter(recipe)`
- `renderPhoto(inputPath, recipe)` → 成片路径
- `events` → 帧亮度/时间戳

`lib/camera/camera_preview_page.dart` 提供原生预览 + 快门按钮。

## 已实现 / 待完成（对照手册）

| 周 | 内容 | 状态 |
| --- | --- | --- |
| 1 | CameraX 预览、ImageCapture、私有目录 JPEG、错误码 | 基线完成 |
| 2 | 对焦/测光、曝光、变焦、闪光、4:3/1:1/16:9 | 共享 ViewPort + 三画幅完成；待 W02.3 真机 12 组 |
| 3 | EXIF 转正、静态照片渲染 | 基线完成；GPU LUT/颗粒/边框待接 |
| 4 | 四类场景模型 | 接口完成，TFLite 模型未包含 |
| 5 | 构图评分 | 已实现公式与单元测试 |
| 6 | 生命周期、断网、干净安装 | 部分完成，需真机验证 |
| 7 | 姿势模板 | 角度/可见度基线完成 |
| 8 | 多人跟踪 | IoU 跟踪基线完成 |
| 9 | 光影判断、快门资格 | 规则 + ShutterGate + 倒计时自动拍已接；待真机 |
| 10 | 性能测量 | 待真机 |
| 11 | 误判回归 | 待真机样本 |
| 12 | release 签名与 APK | 待 A 的 keystore 和 Flutter 环境 |

## AI 引导 v1（人像）

- `FaceSubjectDetector.kt` 用 ML Kit 人脸检测，`FrameAnalyzer` 把
  `subjects`（归一化框 + 眼睛点）发到 Flutter。
- Flutter `lib/guidance/` 做分步状态机、三套方案、原因提示、
  倒计时自动拍和拍后两问偏好。
- Gradle 必须加 `com.google.mlkit:face-detection:16.1.7`；
  没有它 `FaceSubjectDetector` 编译不过。
- 当前只做人脸，不做风景/美食/全身姿态；人脸框会扩成“上半身近似框”，
  扩框系数和检测坐标需真机调参。

## W02.3 三画幅校准

三画幅入口、共享 ViewPort、start/capture metadata、重复 request 完整字段、
切画幅/旋转清框和 `isFocusSuccessful` 已接入。12 组真机表在：

- [W02_3_CALIBRATION.md](W02_3_CALIBRATION.md)
- [后摄 6 组回传与问题清单](../../docs/W02_3_后摄六组回传_A.md)

当前仍不能声称 4:3/1:1/16:9 已通过真机校准；需要 B 用自己的手机（荣耀 X50i+ /
Android 14）和 ruler.svg 回填前后摄 × 三画幅 × 横竖屏共 12 组，并附原片与截图。
A 只负责提供可安装 APK 和构建信息，不需要自备测试机。

## 标尺校准（ruler.svg）

标尺在 `client/assets/ruler.svg`，CameraX 预览页右上角的网格按钮可以打开
透明标尺。坐标是 0~1 归一化：

- A 点：`(0.2, 0.3)`
- B 点：`(0.8, 0.7)`
- 四角：TL / TR / BL / BR
- 中心十字：0.5

在预览页点 A/B 位置，状态栏会显示归一化坐标；与标尺文字一致才算通过。
原生坐标映射在 `vision/CoordinateMapper.kt`，已有 JUnit 用例覆盖
A/B、180° 旋转、镜像和裁切。

## 构建 APK

```powershell
cd client
flutter pub get
flutter build apk --release
```

产物：

```text
build/app/outputs/flutter-apk/app-release.apk
```

签名密钥和口令不要提交到仓库。签名配置放在本机
`android/key.properties`，并加入 `.gitignore`。

## 已知限制

- 没有把 TFLite 模型二进制放进仓库，模型许可和校验值需要 A 提供。
- `PhotoRenderer` 目前是 CPU 色彩矩阵基线，不是 GPU LUT。
- 自动抓拍已接倒计时和 capture，但阈值、防误触和性能仍需真机调参。
- 相机坐标到 Flutter 显示坐标的横竖屏映射需要真机标定。
- 未在本机执行 Android 构建：这台电脑没有 Flutter/Android SDK。
