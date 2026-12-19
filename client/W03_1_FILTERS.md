# W03.1 滤镜栏与强度调节

> 2026-12-19 W03.1-R2：已修复预览首帧/有限恢复、异步滤镜确认、非默认强度恢复和诊断链路，31项Flutter/30项原生测试通过，新包 w031-r2-debug.apk。详见 [W03_1_R2_STABILITY.md](W03_1_R2_STABILITY.md)。荣耀实际黑屏消除情况等待B复测，R1包保留。

> 2026-12-19：已完成 W03.1-R1 原生接入和新 APK 构建，详见 [W03_1_R1_INTEGRATION.md](W03_1_R1_INTEGRATION.md)。以下 W03.1“只有原色可用 / 共用缩略图 / 需要 B 补充接口”描述为旧版本记录；R1 按原生真实能力启用正式滤镜并使用独立缩略图。实时视觉效果仍待 B 真机确认，既有横屏回执与坐标待验结论保持原状态。

## 本版运行边界
只启用原色（original），胶片、CCD、拍立得显示未就绪且不可点。原生还没有实时预览滤镜管线、LUT或这三类正式配方，不能将setFilter成功当作已经渲染。本版不调用renderPhoto，不导出调色成片，不进入W03.2。
四项缩略图在有最近作品时使用该原片缩略图，无作品时使用共同的中性示意图，不伪装胶片/CCD/拍立得效果。列表可横向滚动，选中状态描边，点击入口开合；与曝光/变焦面板互斥，快门在面板下方可使用。

## 现有原生能力（已读源码核实）
- CameraBridge.setFilter(Map)：返回FilterRecipe.normalized().toMap；仅保存配方，不连接PreviewView或CameraController的输出。
- strength单位0..1（UI0..100%除以100）；saturation0..2、contrast0.5..2、warmth-1..1、version至少1。
- PhotoRenderer.render：离线JPEG EXIF转正+饱和度/对比度/暖度ColorMatrix，另写私有renders/JPEG；不是实时GPU/LUT处理。
- assets/filters/filters.json包含portrait_soft_glow、portrait_warm、landscape_vivid、landscape_clear、food_warm、food_bright、pet_fresh、pet_warm，lut均null。原生不按ID查表，只消费传入的数值，不能把任意id已接受解释成资源存在。
- 以前capture仅回传recipeId/version，且在完成回调时读当前recipe。W03.1改为requestId对应快门时完整FilterRecipe（含strength），重复同请求仍保留该配方，stop后清理快照；metadata明确filterAppliedToPreview=false/filterAppliedToCapture=false。原片保存与方向/坐标算法未变。

## A侧状态管理
FilterController通过可注入apply函数复用CameraBridge.setFilter。150ms防抖，滑杆释放/拍照前flush。原生调用串行并合并待处理的最新请求，revision防止旧回执更新选中状态。选中项和百分比以原生确认配方为准；最新应用失败时恢复最后确认配方。恢复也失败时显示未确认，阻止以不确定滤镜状态拍照。测试替身中的test-film只存在测试文件，不在生产目录启用。
FilterPanel只拦截自己的面板与按钮，面板收起即移除；预览点按坐标算法和框语义未改变。面板展开时可拍照，成功后仍留在取景页。

## 需 B 补充的最小契约
1. 正式滤镜目录（原色/胶片/CCD/拍立得的真实id、version、默认strength、缩略图）、LUT格式/尺寸/色彩空间/文件校验值及资源路径，明确资源缺失时不可用。
2. 能力查询：每种滤镜的资源就绪状态、实时预览支持、拍摄输出支持。A只有确认可实时预览的条目才会启用，不凭任意ID回执解锁。
3. setFilter的成功回执必须表示渲染管线已采用该配方，返回实际id/version/strength及应用序号；失败返回明确错误且说明是否保持上一次有效状态。当前setFilter只存值不满足此语义。
4. 拍摄输出明确原片/渲染成片路径，以及requestId绑定的完整配方、实际应用标志；当前本版只保存原片和快门配方元数据。后续渲染/导出留到对应阶段。

## 电脑验收
flutter pub get成功；21项Flutter测试通过（原色、可用测试配方、缺失资源、0/100边界、频率合并、快速切换、原生归一化回执、应用失败恢复/恢复失败、拖动期间旧回执隔离、面板开合、滤镜/滑杆不误触对焦、面板开着连续拍摄、三画幅/旋转快照/权限/回看等回归）。flutter analyze: No issues found；flutter build apk --debug成功。
APK：calibration/builds/w031-debug.apk。日志：calibration/builds/w031-{pub,test,analyze,build}.log；日志和APK不提交。未连接手机，真实实时滤镜效果未联调。

## 给 B
W03.1 A侧滤镜栏、百分比强度、节流与失败恢复已完成并用测试替身验证。手机版本只有原色可用，胶片/CCD/拍立得显示未就绪；没有冒充实时滤镜。请按以上契约补齐真实id/配方、LUT/缩略图、资源可用和预览/拍摄能力，并让setFilter确认实际渲染已采用的参数。现有静态PhotoRenderer可以保留，不能当作PreviewView实时效果。请回归打开/收起面板、左右滑动、快门和原片回看；W02.3 后摄横竖屏方向与画幅已复测通过。坐标误差≤3%待固定机位复验，前摄六组暂缓。
