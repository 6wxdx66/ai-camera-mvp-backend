# W02.3 三画幅真机校准（代码已接，后摄 6 组已采，待重跑）

> 2026-12-09：后摄 6 组已回传，但只有 4 个独立样本、0 组可判通过；
> 问题清单见 [后摄六组回传](../../docs/W02_3_后摄六组回传_A.md)。
>
> 对应 A 同学 W02.3 回执。
> **真机测试由 B 负责，使用 B 的手机（荣耀 X50i+ / Android 14）；A 不需要准备测试机。**
> 本文件不替代真机证据；所有“待 B 真机”单元格必须由 B 用自己的手机填。

## 1. 本次已经补齐的接口

### 1.1 start

`CameraStartConfig` / `CameraBridge.start` 新增：

- `aspectRatio`: `4:3` / `1:1` / `16:9`
- `targetRotation`: 默认 `-1`，由原生读取当前 Display rotation

原生使用共享 `ViewPort` + `UseCaseGroup` 绑定：

- `Preview`
- `ImageCapture`
- `ImageAnalysis`

三者使用同一个 target rotation 和 viewport 裁切，不再各自独立绑定。

### 1.2 start 返回

新增字段：

```json
{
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

### 1.3 capture 返回

除了 `path`，新增：

- `width` / `height`：EXIF 转正后的尺寸
- `jpegWidth` / `jpegHeight`：JPEG 原始尺寸
- `jpegOrientedWidth` / `jpegOrientedHeight`
- `exifOrientation`
- `rotationDegrees`
- `previewMirrored`
- `jpegMirrored`
- `viewSizePx`
- `contentRect`
- `cropRect` + `cropSpace` + `sourceWidth/Height`
- `jpegToViewMatrix`：3x3 行主序
- `viewToJpegMatrix`

重复 `requestId` 现在返回完整 metadata + `reused=true`，不再只返回 path。

### 1.4 对焦

`setControls(focusX, focusY)` 现在返回：

```json
{"isFocusSuccessful": true}
```

选点框仍只表示“用户点过这里”，AF 成功与否看 `isFocusSuccessful`。

### 1.5 旋转/切画幅清框

Flutter 端已实现：

- 切 4:3 / 1:1 / 16:9：清空选点框、停止旧会话、重绑新 ViewPort
- 横竖屏变化：清空选点框、重绑
- 内容区外点击：不进入预览手势层（AndroidView 只在 AspectRatio 内容区内）

---

## 2. 仍需 B 手机确认的点

1. `cropRect` 目前按“ViewPort 后 capture 输出”返回归一化
   `(0,0,1,1)`，`cropSpace=normalized_capture`。如果某机型 ImageCapture
   仍返回完整 sensor，必须改为真实 cropRect。
2. `jpegToViewMatrix` 目前按 FILL_CENTER 与 contentRect 全视图计算。
   若以后改 FIT_CENTER/留黑边，必须用真实 contentRect 重算。
3. 前摄 `previewMirrored` 约定为 true、`jpegMirrored` 约定为 false；
   需用标尺确认照片与预览只镜像一次。
4. `isFocusSuccessful` 已接线，但尚未在 B 的手机（荣耀 X50i+ / Android 14）上验收。
5. 12 组表格全部待 B 用自己的手机回填；A 只提供可安装 APK。

---

## 3. 标尺坐标约定

打开 `client/assets/ruler.svg` 全屏或打印：

- TL 红圆、TR 绿方、BL 蓝三角、BR 黄叉
- A = `(0.2, 0.3)`
- B = `(0.8, 0.7)`
- 箭头 = 向右

坐标原点：屏幕有效预览内容左上，x 向右，y 向下。

二维往返算例（不是相机校准结果）：

- Rect `(0,0,1080,1440)`：A 像素 `(216,432)` -> 归一化 `(0.2,0.3)`
- Rect `(120,60,1440,810)`：A 像素 `(408,303)` -> 归一化 `(0.2,0.3)`

前摄也发送显示坐标，Flutter 不做第二次 `x = 1 - x`。

误差公式：

```text
error% = 100 * sqrt((实测x-预期x)^2 + (实测y-预期y)^2) / min(contentW, contentH)
```

每行记录 A/B 与四角，取最大值；目标 ≤ 3%。

---

## 4. 12 组合记录表

所有区域/落点字段使用 PreviewView 像素。cropRect 必须附源图尺寸和坐标空间。

|镜头|目标画幅|方向|有效区域 x,y,w,h|预期 A/B 与四角|实测 A/B 与四角|原生 cropRect/源尺寸|JPEG 原始/转正尺寸|最大误差 %|状态|
|---|---|---|---|---|---|---|---|---|---|
|后摄|4:3|竖屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|后摄|4:3|横屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|后摄|1:1|竖屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|后摄|1:1|横屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|后摄|16:9|竖屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|后摄|16:9|横屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|前摄|4:3|竖屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|前摄|4:3|横屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|前摄|1:1|竖屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|前摄|1:1|横屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|前摄|16:9|竖屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|
|前摄|16:9|横屏|待 B 真机|A(0.2,0.3) B(0.8,0.7) + 四角|待 B 真机|待 B 真机|待 B 真机|待 B 真机|待 B 真机|

---

## 5. B 的真机验收步骤（B 的手机）

1. 接收 A 提供的可安装 APK，安装到 B 的手机
2. 打开“CameraX 实拍（原生）”
3. 依次选择 4:3 / 1:1 / 16:9，横竖屏各一次
4. 每组合：
   - 打开标尺
   - 点 A、B 和四角
   - 记录 status 坐标
   - 拍照，记录 capture metadata 的 `cropRect`、`sourceWidth/Height`、`exifOrientation`、`jpegToViewMatrix`
   - 附原片和截图
5. 用统一误差公式计算最大误差

## 6. 当前结论

代码层已补齐三画幅入口、共享 ViewPort、坐标/metadata 回传、重复 request 完整字段、
切画幅/旋转清框和 `isFocusSuccessful`。

但当前仍**不能**声称三画幅已通过真机校准。后摄 6 组已采，但只有 4 个独立样本、
0 组可判通过；cropRect/JPEG 映射和前后摄镜像仍需 B 用自己的手机
（荣耀 X50i+ / Android 14）继续验证。
