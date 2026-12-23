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
│   ├── FrameAnalyzer.kt       最新帧亮度/对比度
│   └── CameraModels.kt
├── render/
│   ├── FilterRecipe.kt
│   ├── FilterCatalog.kt       正式滤镜目录 + LUT 校验 + 能力查询
│   ├── Lut3D.kt               .cube 解析/CPU 插值
│   ├── FilterPreviewEffect.kt CameraX PREVIEW 实时滤镜
│   ├── LutPreviewProcessor.kt OpenGL LUT 预览处理
│   └── PhotoRenderer.kt       EXIF 转正 + LUT/色彩矩阵静态渲染
├── vision/
│   ├── CompositionScorer.kt   构图评分公式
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
    testImplementation "junit:junit:4.13.2"
}
```

5. 确认 `MainActivity` 是 `com.guangji.photoguide.MainActivity`，
   并且 Manifest 的 `<activity android:name=".MainActivity">` 指向它。
6. 在 `pubspec.yaml` 里已经有：

```yaml
permission_handler: ^11.3.1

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

- `start(lens, targetRotation)` → sessionId、能力表
- `capture(requestId)` → 原片路径、宽高
- `setControls(zoom, exposure, flash, focusX, focusY)`
- `setFilter(recipe)`
- `renderPhoto(inputPath, recipe)` → 成片路径
- `events` → 帧亮度/时间戳

`lib/camera/camera_preview_page.dart` 提供原生预览 + 快门按钮。

## 已实现 / 待完成（对照手册）

| 周 | 内容 | 状态 |
| --- | --- | --- |
| 1 | CameraX 预览、ImageCapture、私有目录 JPEG、错误码 | 基线完成 |
| 2 | 对焦/测光、曝光、变焦、闪光、前后摄选择 | 基线完成；横竖屏坐标映射待接 |
| 3 | EXIF 转正、静态照片渲染 | 基线完成；GPU LUT/颗粒/边框待接 |
| 4 | 四类场景模型 | 接口完成，TFLite 模型未包含 |
| 5 | 构图评分 | 历史公式及单测保留，V12 已弃用 |
| 6 | 生命周期、断网、干净安装 | 部分完成，需真机验证 |
| 7 | 姿势模板 | 角度/可见度基线完成 |
| 8 | 多人跟踪 | IoU 跟踪基线完成 |
| 9 | 光影判断、快门资格 | 规则与 ShutterGate 完成；自动倒计时待接 |
| 10 | 性能测量 | 待真机 |
| 11 | 误判回归 | 待真机样本 |
| 12 | release 签名与 APK | 待 A 的 keystore 和 Flutter 环境 |

## W03.1 滤镜（原生）

- 正式目录、LUT 校验值、能力查询、setFilter/capture 契约见
  [W03_1_FILTER_NATIVE.md](../W03_1_FILTER_NATIVE.md)。
- 实时预览：`FilterPreviewEffect` + `LutPreviewProcessor`（CameraX PREVIEW + OpenGL）。
- 静态处理：`PhotoRenderer` 支持 `.cube` LUT；旧 ColorMatrix 保留。
- 当前只保存原片 + 快门配方；成片导出留 W03.2。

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
- 自动抓拍只实现了 `ShutterGate` 资格判断，倒计时和自动 capture 还需接线。
- 相机坐标到 Flutter 显示坐标的横竖屏映射需要真机标定。
- 未在本机执行 Android 构建：这台电脑没有 Flutter/Android SDK。
