# W03.1 原生滤镜接入回执

> 基于 A 的 `codex/a-w023-calibration`（d252e37）。
> 工作分支：`feat/w03-native-filters`。
> 当前实现：实时预览 LUT + 静态 LUT + 能力查询 + setFilter/capture 契约。
> 未在本机执行 Flutter/Android SDK 构建，也未连接真机。

## 1. 正式滤镜目录

| id | 名称 | version | 默认 strength | 缩略图 | LUT | 预览 | 拍摄输出 |
|---|---|---|---|---|---|---|---|
| original | 原色 | 1 | 0.00 | assets/filters/neutral_thumbnail.png | 无 | 支持 | 原片 |
| film | 胶片 | 1 | 0.65 | assets/filters/thumbnails/film.png | assets/luts/film.cube | 支持 | 原片 + 配方 |
| ccd | CCD | 1 | 0.60 | assets/filters/thumbnails/ccd.png | assets/luts/ccd.cube | 支持 | 原片 + 配方 |
| instant | 拍立得 | 1 | 0.70 | assets/filters/thumbnails/instant.png | assets/luts/instant.cube | 支持 | 原片 + 配方 |

所有非原色滤镜 `captureSupported=false`：W03.1 仍保存原片，配方随 requestId 快照；后续 W03.2 再接调色成片导出。

## 2. LUT 规格

- 格式：`.cube`，3D LUT。
- 尺寸：17×17×17。
- 色彩空间：sRGB。
- 强度：0.00–1.00，线性混合原图与 LUT 输出。
- 资源路径：`assets/luts/`。
- 授权：自研生成，CC0-1.0，无第三方素材。

| id | LUT | SHA-256 |
|---|---|---|
| film | assets/luts/film.cube | 324ad15a223268de1d1f610dd9062d378e1c739d3f094efae103886e6fe71f87 |
| ccd | assets/luts/ccd.cube | 17d269b8209816cfd839d6f39cf133255432d848b78a22ae62c21be462d1f4b9 |
| instant | assets/luts/instant.cube | 27663e6d6a7ab96c1307d6d2c2add4c347be67acded0281b52288b28347650d4 |

缩略图：`assets/filters/thumbnails/*.png`，同一套 LUT 生成；拍立得加白色边框。

## 3. 能力查询

新增：

```text
MethodChannel: guangji/camera
method: getFilterCapabilities
returns: List<Map>
```

每项返回：

```json
{
  "id": "film",
  "name": "胶片",
  "version": 1,
  "defaultStrength": 0.65,
  "thumbnail": "assets/filters/thumbnails/film.png",
  "lut": "assets/luts/film.cube",
  "lutFormat": "cube",
  "lutSize": 17,
  "lutColorSpace": "sRGB",
  "lutSha256": "...",
  "license": "CC0-1.0 (project-generated)",
  "ready": true,
  "previewSupported": true,
  "captureSupported": false
}
```

`ready` 会实际检查 LUT/缩略图存在且 LUT SHA-256 匹配；`original` 始终可用。A 在能力查询成功前只启用原色，查询失败也不解锁其他条目；只有 `ready && previewSupported` 才可点。

## 4. setFilter 语义

```text
setFilter({id, strength})
 → { id, name, version, strength, intensity,
     lut, lutSize, lutColorSpace, lutSha256, license,
     applied: true, previewApplied: true,
     applySequence: 1, lastValid: {...} }
```

- 成功：GL 线程已完成配方/LUT 切换；`applied=true`，返回实际 `id/version/strength` 和递增 `applySequence`。
- 失败：`FILTER_APPLY_FAILED`，附带 `lastValid` 和 `preservedLastValid=true`；预览保持上一次有效配方。
- 资源缺失/校验不匹配：`FILTER_NOT_READY`，附带 `lastValid` 和 `preservedLastValid=true`。
- 未知 id：`UNKNOWN_FILTER`，附带 `lastValid` 和 `preservedLastValid=true`。
- 未启动相机时调用：`FILTER_APPLY_FAILED`（不会假装已渲染）。

## 5. capture 字段

```json
{
  "path": ".../captures/req_xxx.jpg",
  "originalPath": ".../captures/req_xxx.jpg",
  "renderedPath": null,
  "recipeId": "film",
  "recipeVersion": 1,
  "filterRecipe": {
    "id": "film", "strength": 0.65, "version": 1,
    "lut": "assets/luts/film.cube", "lutSha256": "..."
  },
  "filterAppliedToPreview": true,
  "filterAppliedToCapture": false
}
```

配方在快门时按 requestId 快照；重复同 requestId 仍保留该配方；stop 后清理。

## 6. 实时预览实现

- `FilterPreviewEffect.kt`：`CameraEffect(PREVIEW)`。
- `LutPreviewProcessor.kt`：OpenGL ES 2.0，Preview Surface → LUT → PreviewView Surface。
- 只处理预览；ImageCapture 仍保存原片。
- `PhotoRenderer` 仍可用于离线/后续成片：`.cube` CPU LUT + 拍立得边框；旧 ColorMatrix 保留。

## 7. 当前未完成 / 风险

1. 本机没有 Flutter/Android SDK，未运行 `flutter analyze/test/build`，未生成 APK。
2. 没有连接真机，无法安装 APK 或提供滤镜栏截图。
3. GL 预览的 LUT 纵向方向、SurfaceTexture 变换、前摄镜像、性能和功耗需真机校准。
4. CameraX 1.4.1 的 `CameraEffect(SurfaceProcessor)` 构造器带 `@RestrictTo(LIBRARY_GROUP)`；
   已在 `FilterPreviewEffect` 上 `@SuppressLint("RestrictedApi")`。若升级 CameraX 或跑 lint，
   需要确认 API 仍可用/替换方案。
5. W03.1 仍只保存原片；成片导出留 W03.2。
6. 需要 A 的滤镜栏在真机上回归：打开/收起、横滑、展开时拍照/回看、强度 0/100、快速切换。

## 8. 回归清单

- [ ] 打开/收起滤镜栏
- [ ] 左右滑动四项
- [ ] 原色 → 胶片/CCD/拍立得，取景实时变化
- [ ] 强度 0/100 边界
- [ ] 展开时拍照，照片能回看
- [ ] 拍照 metadata 里有 requestId 对应配方和 applied 标志
- [ ] 切换画幅/前后摄/旋转后滤镜仍生效
- [ ] 缺失资源时条目显示未就绪
