# 旅行人像拍摄指导 · App

一个最小的 Flutter App。**默认是离线 Mock 模式**：不需要后端、不需要网络、不需要开电脑，拍完直接返回随机场景、评分、建议和解释卡片。

流程是：拍一张 → 分析 → 看建议 → 再拍一张 → 对比。

## 需要什么

- Flutter 3.22 以上
- Android Studio，装好 Android SDK 和一个模拟器
- 默认不需要后端；只有切回联网模式时才需要

装完 Flutter 后，在命令行运行 `flutter doctor`，把 Android toolchain 那一项弄到打勾。

## 一、创建空项目

```powershell
cd D:\
flutter create photo_app
```

会生成一个默认的 Flutter 项目，先不用管它自带的页面。

## 二、替换三个文件

把本文件夹里的这三个文件，覆盖到刚创建的 `D:\photo_app` 里：

- `lib/main.dart`
- `lib/local_mock.dart`
- `pubspec.yaml`

然后在 `D:\photo_app` 下运行：

```powershell
flutter pub get
```

## 二点五、加 Android 原生 CameraX 层

如果要在 App 里使用原生 CameraX 预览和快门，还需要复制：

- `lib/camera/`
- `lib/native/`
- `lib/guidance/`
- `assets/`
- `android/app/src/main/kotlin/com/guangji/photoguide/`

并按 [`android/README.md`](android/README.md) 配置 Gradle 依赖、Manifest
权限和 MainActivity。没接原生层时，App 仍可用系统相机/相册完成离线 Mock 流程。

CameraX 预览页默认带分步引导：检测人脸 → 距离 → 机位高度 → 对齐虚线，
底部可切 3 套构图方案；稳定后倒计时自动拍，拍完问 2 个偏好问题。
引导依赖 ML Kit 人脸检测和 `shared_preferences`，Gradle 需加
`com.google.mlkit:face-detection:16.1.7`。

CameraX 预览页底部有 4:3 / 1:1 / 16:9 三个画幅切换按钮，切换会停止旧会话、
清空选点框并用新的 ViewPort 重绑。右上角网格按钮会打开 `assets/ruler.svg`
对应的透明标尺。点按画面会显示归一化坐标；A 点应为 `(0.2, 0.3)`，
B 点应为 `(0.8, 0.7)`。标尺用于检查四角方向、镜像、旋转和裁切。

W02.3 的 12 组真机记录表在
[`android/W02_3_CALIBRATION.md`](android/W02_3_CALIBRATION.md)。

## 三、改 Android 配置（离线模式可跳过）

**离线 Mock 模式不需要联网，下面两处可以不改。**

只有当你把 `kUseLocalMock` 改成 `false`、要连后端时，才需要打开 `D:\photo_app\android\app\src\main\AndroidManifest.xml`，改两处：

1. 在 `<manifest>` 下面加一行网络权限：

```xml
<uses-permission android:name="android.permission.INTERNET" />
```

2. 找到 `<application`，在里面加一行，允许开发阶段用 http：

```xml
android:usesCleartextTraffic="true"
```

改完大概是这样：

```xml
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <uses-permission android:name="android.permission.INTERNET" />

    <application
        android:label="photo_app"
        android:usesCleartextTraffic="true"
        ...>
```

不加这一行，App 会报 `Cleartext HTTP traffic not permitted`，一直连不上后端。

## 四、启动后端（离线模式不需要）

**默认 `kUseLocalMock = true`，这一节可以直接跳过。**

只有切回联网模式时，才需要启动后端。后端仓库：

```text
https://github.com/6wxdx66/ai-camera-mvp-backend
```

```powershell
git clone https://github.com/6wxdx66/ai-camera-mvp-backend.git
cd ai-camera-mvp-backend
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m uvicorn main:app --host 0.0.0.0 --port 8000
```

第一次启动 Windows 防火墙弹窗，选“允许访问”。

## 五、跑 App

离线模式直接运行即可，不连任何服务器：

```powershell
cd D:\photo_app
flutter run
```

### 联网模式（可选）

```powershell
cd D:\photo_app
flutter run
```

### 如果隧道地址变了

重新开隧道会得到一个新地址，运行的时候覆盖掉：

```powershell
flutter run --dart-define=API_BASE=https://新的地址
```

App 里也可以直接改：点右上角齿轮，把新地址粘进去，保存，不用重新打包。

### 如果想连本地后端

模拟器：

```powershell
flutter run --dart-define=API_BASE=http://10.0.2.2:8000
```

真机（和电脑同一个 Wi-Fi）：

```powershell
flutter run --dart-define=API_BASE=http://电脑IP:8000
```

## 六、怎么用

1. 点“调整前”的“拍照/相册”，拍一张人像。
2. 点“分析”，等两三秒。
3. 看场景、分数、光线/构图问题和建议。照片上会画三分线和主体框。
4. 点开下面的“解释卡片”，可以看到为什么这样构图。
5. Android 真机可以点“CameraX 实拍（原生）”打开原生预览并拍照；
   点右上角网格按钮打开标尺，点 A/B 位置核对坐标。
6. 照建议调整，点“调整后”的“拍照/相册”或“CameraX 实拍”，再拍一张。
7. 点“分析”，再点“看看前后差别”。
8. 下面会出现分数变化和改进点。

## 七、切回联网模式（可选）

把 `lib/main.dart` 顶部的：

```dart
const bool kUseLocalMock = true;
```

改成：

```dart
const bool kUseLocalMock = false;
```

然后按上面的“启动后端”和“联网模式”配置即可。

## 联网模式的接口约定

只有 `kUseLocalMock = false` 时才会走这两个接口，后端改字段时这里要一起改。

### POST /api/analyze

multipart form：

- `file`：图片
- `scene`：`portrait`

返回里 App 用到这些：

| 字段 | 用途 |
|---|---|
| `score` | 右上角分数 |
| `issues[].title` / `.detail` / `.level` | 问题列表 |
| `suggestions[].text` | 建议列表 |
| `summary` | 一句话总结 |
| `scene_label` | 场景中文名，如“人像” |
| `explanation` | 解释卡片：`title` / `summary` / `detail_content` |
| `overlay.face` | 主体框，归一化坐标 `x/y/w/h` |
| `overlay.image_width` / `.image_height` | 控制图片显示比例 |
| `image_url` | 后端存的图，暂时没用到 |

### POST /api/compare

multipart form：

- `before`：调整前
- `after`：调整后

返回里 App 用到：

| 字段 | 用途 |
|---|---|
| `score_before` / `score_after` | 分数变化 |
| `improvements[]` | 改进点 |
| `image_url` | 后端拼的对比图 |

## 常见问题

| 现象 | 原因 | 怎么办 |
|---|---|---|
| `Cleartext HTTP traffic not permitted` | 没加 `usesCleartextTraffic` | 回到第三步 |
| `Connection refused` | 后端没开，或地址不对 | 浏览器先开 `/docs` 确认 |
| 真机连不上 | 用了 `10.0.2.2` | 换成电脑局域网 IP，并加 `--dart-define` |
| 真机连不上，模拟器正常 | 防火墙拦了 | 允许 Python 访问专用网络 |
| 拍照没反应 | 模拟器没有相机 | 用“从相册选”，或换真机 |
| 上传很慢 | 图片太大 | 代码里已压到 1600 宽，仍慢就再调小 |
| 人脸框位置偏 | 图片被裁剪过 | 检查 `BoxFit`，现在用的是按原图比例显示 |

## 现在没做的

- 没有登录和历史记录，每次打开都是新的。
- 实时引导只做人脸；风景/美食场景模型和姿势骨架还没接。
- 没有美颜、修图、穿搭，这些按计划书放在后续。
