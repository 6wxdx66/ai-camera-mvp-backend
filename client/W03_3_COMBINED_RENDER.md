# W03.3 组合渲染接口（B → A）

- 分支：`feat/w03-combined-render`
- 原生代码提交：`35cbd07`
- 基础：A 的 `codex/a-w023-calibration`（`a99ca3c`）
- 状态：代码已实现并静态解析；B 侧没有 Flutter/Android SDK，未执行构建、单测和真机验证。

本接口是**静态/离线成片渲染**，不是实时预览。W03.1 的预览仍然只应用 LUT；裁剪、曝光、对比度、饱和度、暖度只在调用本接口后写入新成片。

## 1. 方法

```text
MethodChannel: guangji/camera
getRenderCapabilities() -> Map
renderPhoto({...}) -> Map
```

旧调用 `renderPhoto({inputPath, recipe})` 继续走原 PhotoRenderer 路径；带下列任一组合字段时走 W03.3 组合渲染。

## 2. 请求字段

| 字段 | 必填 | 范围 / 单位 | 默认 | 说明 |
|---|---|---|---|---|
| `inputPath` | 是 | 绝对路径 | — | 原片，只读；不会被覆盖 |
| `outputPath` | 否 | 绝对文件路径 | 自动生成 | 不传时生成独立新文件；传入已存在文件时原子替换 |
| `renderId` | 否 | 字符串 | 自动生成 | 输出命名和回执用 |
| `filterId` / `recipe.id` | 否 | original / film / ccd / instant | original | 正式滤镜目录 ID |
| `strength` / `lutStrength` / `recipe.strength` | 否 | 0.00–1.00 | 各滤镜默认值：0 / 0.65 / 0.60 / 0.70 | 只混合 LUT，不缩放下面的调色参数；original 强制 0 |
| `exposureEv`（别名 `exposure`） | 否 | -2.0–+2.0，EV stop | 0.0 | 与相机曝光补偿索引不同 |
| `contrast` | 否 | 0.5–2.0，倍率 | 1.0 | 围绕 0.5 的对比度 |
| `saturation` | 否 | 0.0–2.0，倍率 | 1.0 | 0 为灰度 |
| `warmth` | 否 | -1.0–+1.0，带符号倍率 | 0.0 | 暖度补偿（现有 FilterRecipe 扩展字段） |
| `crop`（别名 `cropRect`） | 否 | {x,y,w,h}，归一化 | 0,0,1,1 | 见下一节 |
| `cropSpace` | 否 | 仅 `normalized_oriented` | `normalized_oriented` | 其他值返回 `INVALID_CROP_SPACE` |
| `recipe` | 否 | Map | — | 可携带 id/strength/saturation/contrast/warmth 等；组合字段优先级更高 |
| `renderVersion` | 否 | 2 | 2 | 组合协议版本 |

触发组合渲染的字段：顶层出现 `filterId / lutStrength / crop / cropRect / cropSpace / exposureEv / exposure / contrast / saturation / warmth / outputPath / renderId / renderVersion`，或 `recipe` 内出现 `filterId / lutStrength / crop / cropRect / cropSpace / exposureEv / exposure / outputPath / renderId / renderVersion`。

`recipe` 里仅出现 `saturation/contrast/warmth`（FilterRecipe 原有字段）不会单独触发组合渲染，避免误改旧 renderPhoto 的语义。

## 3. 裁剪坐标与 EXIF 约定

1. 先解码原 JPEG，按 EXIF 方向 1–8 转正；EXIF 0/未知按正常方向处理，不猜测旋转。
2. `crop` 的坐标系是 **EXIF 转正后的原图**：左上原点、x 向右、y 向下、归一化 [0,1]。
3. 合法值：`x>=0, y>=0, w>0, h>0, x+w<=1, y+h<=1`；非法返回 `INVALID_CROP`。
4. 像素边界：`left=floor(x*W)`, `top=floor(y*H)`, `right=floor((x+w)*W)`, `bottom=floor((y+h)*H)`；不足 1 像素返回 `INVALID_CROP`。
5. 不接收预览坐标，也不在输出时重新应用前摄预览镜像。前摄原片按“原片像素 + EXIF”处理；若 A 的预览 crop 来自 PreviewView，需要先用 W02.3 的 capture metadata 转成本接口的 oriented 归一化坐标。
6. 输出 JPEG 的像素已转正；不回写旋转 EXIF，返回 `outputExifOrientation=1`。

## 4. 调色与 LUT 执行顺序

固定顺序：

```text
EXIF 转正 → crop → exposure → contrast → saturation → warmth → LUT → 拍立得白边 → JPEG
```

- 运算在 8-bit sRGB 编码值（0..1）上进行，不是 RAW/线性光/宽色域；每个阶段后 clamp 到 0..1。
- 曝光：乘以 `2^exposureEv`。
- 对比度：`(v - 0.5) * contrast + 0.5`。
- 饱和度：使用 Rec.601 luma（0.299R+0.587G+0.114B），`luma + (v-luma)*saturation`。
- 暖度：R 加 `warmth*18/255`，B 减 `warmth*18/255`。
- LUT：使用正式滤镜目录的 .cube（17³，sRGB），对最终 sRGB 值做三线性采样，与原值按 `strength` 混合；LUT 在调色之后。
- 拍立得白边在 LUT 之后加；宽度 = 原裁剪宽 + 2×border，高度 = 原裁剪高 + 2×border + border/2，border = max(12, cropWidth×0.035)。
- JPEG 质量 92。

## 5. 输出、原片与旧成片

- 输入原片只读，任何路径都不会写入或删除 `inputPath`。
- 不传 `outputPath`：在应用私有目录 `filesDir/renders/<renderId>.jpg` 生成独立新文件；同名已存在时追加 `_1`、`_2`。
- 传 `outputPath`：写同目录临时文件，成功后用 rename 整体替换；失败删除临时文件，已有旧成片保持不动。
- `outputPath` 不能等于原片；否则返回 `OUTPUT_EQUALS_ORIGINAL`。
- `outputPath` 必须带父目录，父目录不存在会尝试创建。
- `replacedExistingOutput=true` 表示成功时旧目标被替换；失败详情里的 `preservedRenderedPath` 表示仍在的旧成片。
- 不做 MediaStore/相册导出；那是 A 的后续接入层。

## 6. 成功返回字段

`renderPhoto` 成功时返回：

```json
{
  "success": true,
  "renderVersion": 2,
  "renderId": "render_...",
  "originalPath": ".../req.jpg",
  "renderedPath": ".../renders/render_xxx.jpg",
  "path": ".../renders/render_xxx.jpg",
  "width": 3000,
  "height": 2250,
  "filterId": "film",
  "recipeId": "film",
  "version": 1,
  "strength": 0.65,
  "lutApplied": true,
  "lutSize": 17,
  "lutSha256": "324ad...",
  "exposureEv": 0.0,
  "contrast": 1.0,
  "saturation": 1.0,
  "warmth": 0.0,
  "crop": { "x": 0.0, "y": 0.0, "w": 1.0, "h": 1.0 },
  "cropSpace": "normalized_oriented",
  "cropWidth": 3000,
  "cropHeight": 2250,
  "sourceOrientedWidth": 4000,
  "sourceOrientedHeight": 3000,
  "exifOrientation": 1,
  "exifApplied": false,
  "outputExifOrientation": 1,
  "order": ["exif_orient", "crop", "exposure", "contrast", "saturation", "warmth", "lut", "instant_border", "encode"],
  "preservedOriginal": true,
  "inputUntouched": true,
  "replacedExistingOutput": false,
  "renderMode": "combined"
}
```

`path` 是兼容旧 renderPhoto 的别名；新调用请用 `renderedPath`。

## 7. 失败返回字段与错误码

失败通过 `result.error(code, message, details)` 返回；PlatformException 的 code 即错误码，details 为：

```json
{
  "success": false,
  "errorCode": "RENDER_FAILED",
  "message": "...",
  "renderVersion": 2,
  "renderId": "...",
  "originalPath": ".../req.jpg",
  "renderedPath": null,
  "preservedRenderedPath": null,
  "preservedOldOutput": false,
  "inputUntouched": true
}
```

| 错误码 | 触发条件 |
|---|---|
| `BAD_REQUEST` | 缺少 inputPath |
| `INPUT_NOT_FOUND` | 输入文件不存在 |
| `DECODE_FAILED` | JPEG 解码失败 |
| `INVALID_CROP` | 裁剪越界、宽高<=0、裁剪后不足 1 像素 |
| `INVALID_CROP_SPACE` | cropSpace 不是 normalized_oriented |
| `INVALID_PARAMETER` | 参数非法或非有限数值 |
| `UNKNOWN_FILTER` | filterId 不在正式目录/别名 |
| `FILTER_NOT_READY` | LUT/缩略图缺失或 SHA 校验失败 |
| `LUT_LOAD_FAILED` | .cube 解析/读取失败 |
| `ENCODE_FAILED` | JPEG 编码失败 |
| `OUTPUT_WRITE_FAILED` | 输出目录/临时文件/rename 失败 |
| `OUTPUT_EQUALS_ORIGINAL` | outputPath 等于 inputPath |
| `RENDER_FAILED` | 其他未分类异常 |

失败时原片始终不动；已经存在的旧成片不会被删除，`preservedRenderedPath` 返回其路径（若有）。`renderedPath` 在失败时固定为 null，避免调用方误以为新成片已生成。

## 8. 能力查询

`getRenderCapabilities` 返回：

```json
{
  "version": 2,
  "supported": true,
  "cropSpace": "normalized_oriented",
  "order": ["exif_orient", "crop", "exposure", "contrast", "saturation", "warmth", "lut", "instant_border", "encode"],
  "exif": {
    "appliedBeforeCrop": true,
    "orientationRange": "1..8; 0/unknown treated as normal",
    "outputExifOrientation": 1
  },
  "filterDefaults": { "original": 0.0, "film": 0.65, "ccd": 0.60, "instant": 0.70 },
  "params": {
    "exposureEv": { "min": -2.0, "max": 2.0, "default": 0.0, "unit": "EV stop" },
    "contrast": { "min": 0.5, "max": 2.0, "default": 1.0, "unit": "factor, pivot 0.5" },
    "saturation": { "min": 0.0, "max": 2.0, "default": 1.0, "unit": "factor" },
    "warmth": { "min": -1.0, "max": 1.0, "default": 0.0, "unit": "signed factor" },
    "lutStrength": { "min": 0.0, "max": 1.0, "default": "per filter", "unit": "blend factor" },
    "crop": {
      "space": "normalized_oriented",
      "x": { "min": 0.0, "max": 1.0 },
      "y": { "min": 0.0, "max": 1.0 },
      "w": { "min": 0.0, "max": 1.0 },
      "h": { "min": 0.0, "max": 1.0 }
    }
  },
  "output": {
    "preservesOriginal": true,
    "independentNewFile": true,
    "atomicReplace": true,
    "jpegQuality": 92,
    "preservedOldOutputOnFailure": true
  }
}
```

## 9. 调用示例（Dart）

```dart
final caps = await CameraBridge.getRenderCapabilities();

final result = await CameraBridge.renderPhoto(
  originalPath,
  {'id': 'film', 'strength': 0.65},
  outputPath: '/.../files/renders/film-v1.jpg',
  crop: {'x': 0.1, 'y': 0.05, 'w': 0.8, 'h': 0.9},
  exposureEv: 0.5,
  contrast: 1.1,
  saturation: 1.2,
  warmth: 0.2,
);
```

旧两参数调用仍可用：

```dart
await CameraBridge.renderPhoto(originalPath, {'id': 'film', 'strength': 0.65});
```

## 10. 当前验证状态

- 新增 4 项 JVM 契约测试：参数归一化/夹紧、原色强制 LUT 强度 0、裁剪越界拒绝、旧 recipe 不误入组合路径。
- 新增/修改源码：`RenderOptions.kt`、`PhotoRenderer.kt`、`CameraBridge.kt`、`camera_bridge.dart`。
- B 侧无 Flutter/Android SDK、无真机，未运行 `flutter test/analyze/build` 或 Android 单测，未生成 APK；以上测试与真实相机/照片渲染都需要 A 构建后确认。
- 不修改 W03.1 实时预览、W03.2 快门配方快照、W02.3 坐标公式。

## 11. 已知边界

- 8-bit sRGB 近似，不支持 RAW、线性光、HDR/宽色域。
- 输出不带原 EXIF 元数据，像素已转正；只返回 outputExifOrientation=1。
- 使用 CPU 逐像素处理；大图耗时/内存需真机测试。
- 同一 outputPath 的并发调用没有加锁；调用方需串行渲染。
- 未接入相册/MediaStore 导出，不改变已拍原片和快门配方。
