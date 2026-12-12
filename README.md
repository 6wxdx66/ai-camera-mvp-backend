# AI 拍照相机 MVP（后端 + 离线 Flutter 客户端）

拍照小白的 AI 实时辅助相机 MVP。包含一个 FastAPI Mock 后端，
以及一个**完全离线、不需要服务器**的 Flutter 客户端。
当前接 ML Kit 人脸检测和 CameraX 实时引导；场景分类/评分仍用规则与 Mock，
适合课程 MVP、客户端联调和答辩演示。

## 核心功能

| 功能 | 返回字段 |
| --- | --- |
| 场景识别 | `scene_type`、`scene_label` |
| 构图评分 | `composition_score`（0~100） |
| 光线建议 | `lighting_tips` |
| 构图建议 | `composition_tips` |
| 解释卡片 | `explanation_card`（标题、简述、详细解释） |
| 主体框 | `main_subject_box`（归一化 x/y/w/h） |

Mock 每次随机返回人像、风景或美食场景，并随机生成 0~100 的评分。

## 快速开始

要求 Python 3.10+。

```bash
python -m venv .venv
# Windows:
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
# macOS / Linux:
# source .venv/bin/activate && pip install -r requirements.txt

# Windows:
.\.venv\Scripts\python.exe -m uvicorn main:app --host 0.0.0.0 --port 8000
# macOS / Linux:
# uvicorn main:app --host 0.0.0.0 --port 8000
```

打开：

- 接口文档：<http://127.0.0.1:8000/docs>
- 随机测试数据：<http://127.0.0.1:8000/api/v1/analyze/demo>
- 健康检查：<http://127.0.0.1:8000/api/v1/health>

### VS Code

项目已带 `.vscode/launch.json`。用 VS Code 打开本文件夹，直接按 `F5` 启动。

## 客户端：默认离线 Mock

仓库里的 [`client/`](client/) 是 Flutter 客户端代码。**默认不需要后端**：
App 内置三组 Mock 数据，随机生成场景、评分、建议和解释卡片，完全离线可用。

把这三个文件复制进 Flutter 项目：

- `client/lib/main.dart`
- `client/lib/local_mock.dart`
- `client/pubspec.yaml`

详细步骤见 [`client/README.md`](client/README.md)。

如果以后要切回真实后端，把 `client/lib/main.dart` 里的
`kUseLocalMock` 改成 `false` 即可。

## Android 原生 CameraX 层

`client/android/` 已按执行手册加入 CameraX 原生代码：

- CameraX 预览、快门、JPEG 私有目录原片
- 点按对焦/测光、曝光、变焦、闪光
- Flutter MethodChannel / EventChannel
- 构图评分、光线判断、多人 IoU 跟踪、姿势角度、自动抓拍资格
- ML Kit 人脸检测 + 分步引导 + 三套构图方案 + 倒计时自动拍
- 拍后两问偏好 + 本地偏好重排方案
- ruler.svg 透明标尺 + CoordinateMapper 裁切/旋转/镜像映射
- EXIF 转正 + 静态照片色彩矩阵渲染基线
- JUnit / Flutter 单测

接入步骤、Gradle 依赖、权限和“已实现/待完成”对照表见
[`client/android/README.md`](client/android/README.md)。

给 A 的完整对接清单见 [`client/HANDOFF_A.md`](client/HANDOFF_A.md)：
包含责任边界、MethodChannel 契约、Manifest/Gradle 配置、真机验收清单和回传格式。

产品定位与 MVP 范围：
[`docs/产品定位与功能范围_v2.md`](docs/产品定位与功能范围_v2.md)。

Word 版（可直接发给 A）：
[`docs/光迹_Android_B与A对接清单.docx`](docs/光迹_Android_B与A对接清单.docx)。

W02.3 三画幅真机校准表：
[`client/android/W02_3_CALIBRATION.md`](client/android/W02_3_CALIBRATION.md)。

后摄 6 组回传与问题清单：
[`docs/W02_3_后摄六组回传_A.md`](docs/W02_3_后摄六组回传_A.md)。

> 这台开发机没有 Flutter/Android SDK，所以仓库没有附带构建好的 APK；
> 需要 A 的 Flutter 工程执行 `flutter build apk --release`。

## 接口

### 新版客户端

`POST /api/v1/analyze`

```json
{
  "image_base64": "照片的 Base64 字符串，可以为空"
}
```

当前 Mock 不读取图片内容，传空字符串也会返回随机结果。

### 旧版 Flutter 兼容接口

为了兼容之前的 `photo_app`，额外提供：

- `POST /api/analyze`：`multipart/form-data`，字段 `file`、`scene`
- `POST /api/compare`：`multipart/form-data`，字段 `before`、`after`

旧 App 联网模式不需要改代码，只要把服务器地址改成后端地址即可。
当前 `client/` 默认离线，不走这两个接口；把 `kUseLocalMock` 改成
`false` 后才走。

### 返回示例

```json
{
  "request_id": "req_1234567890ab",
  "scene_type": "portrait",
  "scene_label": "人像",
  "recommended_filters": ["portrait_soft_glow", "portrait_warm"],
  "composition_score": 78,
  "score_label": "整体不错",
  "lighting_tips": ["当前逆光：背景比人脸亮，脸容易发黑。请让模特面向窗户或光源。"],
  "composition_tips": ["人物偏左。请向右移动半步，把眼睛放在右侧三分线交点。"],
  "explanation_card": {
    "title": "逆光人像：先保住脸，再保留氛围",
    "summary": "逆光不是越亮越好，先让脸部有细节，再用轮廓光讲氛围。",
    "detail_content": "逆光时，背景亮度通常比人脸高很多……"
  },
  "main_subject_box": {"x": 0.22, "y": 0.18, "w": 0.36, "h": 0.64},
  "processing_time_ms": 151,
  "mock": true
}
```

完整字段见 [API.md](API.md)。

## 客户端对接

### Android / Flutter 真机

如果手机和电脑在同一个 Wi-Fi：

```text
http://电脑局域网IP:8000
```

例如 `http://192.168.1.23:8000`。注意：

- 不是 `127.0.0.1`，那指向手机自己。
- Android 9+ 默认禁止明文 HTTP，调试时需要在 `AndroidManifest.xml` 的
  `<application>` 上加 `android:usesCleartextTraffic="true"`。
- 需要 `INTERNET` 权限。

### Android 模拟器

Android Studio 模拟器访问电脑本机用：

```text
http://10.0.2.2:8000
```

### 跨网络 / 队友不在同一 Wi-Fi

局域网 IP 无法跨网络使用，需要公网隧道：

```bash
ssh -T -o StrictHostKeyChecking=no -o ServerAliveInterval=30 -o ExitOnForwardFailure=yes -R 80:127.0.0.1:8000 nokey@localhost.run
```

Windows 也可以直接双击 `公网隧道.bat`。隧道会输出一个
`https://....lhr.life` 地址，把它填进客户端即可。隧道是临时的，重启会换地址。

## 目录

```text
.
├── main.py              # 全部后端逻辑（路由 + Mock 数据）
├── requirements.txt
├── API.md
├── client/              # Flutter 客户端 + Android 原生层
│   ├── lib/main.dart
│   ├── lib/local_mock.dart
│   ├── lib/camera/      # CameraX 预览页
│   ├── lib/native/      # MethodChannel / EventChannel
│   ├── assets/          # 规则、滤镜、姿势模板、模型目录
│   ├── android/         # CameraX / 构图 / 光线 / 跟踪 Kotlin
│   ├── pubspec.yaml
│   └── README.md
├── docs/
│   └── 光迹_Android_B与A对接清单.docx
├── 公网隧道.bat
├── .vscode/
│   ├── launch.json      # F5 启动
│   ├── tasks.json       # 启动后端 / 公网隧道
│   └── settings.json
└── README.md
```

## 说明

- 只处理照片，不处理视频。
- 无账号、无数据库、无鉴权。
- 当前 Mock 不读取图片像素，评分和场景都是随机生成的。
- 接真实模型时，只需替换 `build_result()`，保持 `AnalyzeResponse` 字段不变。
