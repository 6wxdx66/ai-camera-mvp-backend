# W04.2-A 编辑交互与非破坏性草稿

## 范围与基线

在 D:/ai-camera-mvp-backend、codex/a-w023-calibration 开始，HEAD=6463a74f9a63a00002125d9d380f94f4bd569ca8。W04.1的未提交源码、测试、索引/缩略图/相册/详情和文档完整保留；本轮只增量加入W04.2-A，不提交/推送、不操作旧项目、不进入W04.2-B或W04.3。

W04.1仍是电脑端65项Flutter/53项原生测试通过、真机等待B回执，不能自动改为通过。第三周核心功能的既有人工作品回执保留；CCD5462ms、截断胶片JSON、同输入GPU/JPEG精确色彩及W02坐标专项状态没有扩大。

## 实际接口核查

CameraBridge.renderPhoto(inputPath,recipe,requestId)继续服务已接通的LUT照片渲染。PhotoRenderer.kt实际读取id/version/strength/lutSha256，应用EXIF一次，再执行LUT、强度混合和JPEG92输出；没有已接通的裁剪/曝光/对比度/饱和度组合处理。FilterRecipe.kt虽然存在部分调色字段，不能据字段存在就判定生产渲染已使用它们。

原有WorkStore/MediaStore导出保持不变：原片和LUT成片独立、requestId隔离，Android29+使用pending/发布，minSdk24的24～28只按需旧写权限。没有给该接口偷偷附加未经确认的编辑参数，也没有改写B的原生算法或创建第二套正式渲染器。

## 编辑入口与交互

相机→相册→照片详情右上“编辑照片”图标→编辑页。界面深色、安全区布局，顶部取消/编辑/保存草稿，照片区与底部工具区分离，底部只展示所选工具；工具为裁剪、曝光、对比度、饱和度、恢复。没有正式导出占位按钮。

裁剪支持自由、原始、1:1、4:3、16:9；竖向照片明确显示3:4、9:16。可拖动框内部和四角，框外遮罩、九宫格、四角控制点、重置裁剪；黑边开始的拖动不生效。拖动范围与最小区域受有效图像约束，布局变化取消旧拖动，不把旧屏幕坐标套入新布局。

三个调色工具中性均为0，A侧UI规范化范围[-1,1]，界面显示[-100,100]，不是原生EV或正式强度协议。边界限制、当前工具重置、切换保留数值均已实现；一次只有一个滑杆。恢复菜单区分重置当前工具、恢复进入编辑时状态、恢复原片（仅草稿）。恢复原片同时清草稿裁剪/调色和选中滤镜，不删除原片、已有成片或拍摄配方。

未改动直接返回，不弹框。改动后顶部取消/Android系统返回提供继续编辑、放弃修改、保存草稿。保存明确提示“编辑草稿已保存，照片未重新渲染”。放弃写入持久空草稿状态，保留作品；写入失败留在编辑页并提示，不假装已放弃。确认弹窗退场后再退出编辑页，以路由completed确认处理退场竞争，不用固定延时。销毁取消预览定时器、移除ImageStream订阅，迟到读取受generation隔离。

## 坐标与非破坏性模型

EditRecipe：version=1、parameterSpace=uiNormalized_v1、cropSpace=oriented_original_normalized、归一化LTRB裁剪、三项UI参数、当前filter完整快照。裁剪基于Flutter解码显示的转正后原片，先按contain算有效图片矩形，再换算到0～1；不手工重复EXIF或镜像。横竖比例锁定按图片尺寸，而不是手机屏幕方向。正式B接口尚未确认，后续必须由适配层对齐其方向/坐标定义，不能直接把此UI结构冒充原生协议。

EditDraft：workId/requestId、相对原片引用、只读拍摄filterRecipe快照、committedAtEntry、当前EditRecipe、更新时间、草稿版本。捕获配方与当前参数深拷贝冻结。EditorController单独管理entry/current/lastSaved及dirty；持久草稿hasUnsavedChanges=false表示参数已落盘，不表示编辑成片已提交。

严格区分：

1. 原拍摄metadata/filterRecipe：从作品读取，编辑不写回。
2. 已提交编辑配方：可读作品根editing.committedRecipe预留字段；实际旧作品没有时为null，不伪造已提交效果。本阶段没有提交正式编辑成片的代码。
3. 临时草稿：进入时优先恢复持久草稿，其次已提交编辑配方，再次拍摄配方+中性调节；当前工具改变仅写内存，用户明确保存才落盘。

不覆盖JPEG，不修改原有renderedPath，不生成新的相册作品，不在上一次JPEG上反复压缩。后续正式输出必须从原始JPEG+完整编辑配方重新计算。

## 草稿存储与兼容

WorkStore新增loadEditSession/saveEditDraft/discardEditDraft，仍使用同一串行文件队列及原子写入机制。参数文件位于应用私有持久files/works/edit_drafts/<requestId UTF8十六进制>.json，独立schemaVersion=1。主作品索引继续schemaVersion=2；相册只读取works根记录，草稿目录不会被扫描为作品。

只存参数，不存照片字节、缩略图或整份诊断；原片引用来自现有索引。保存前检查workId/requestId/原片引用，拍摄配方重新取权威作品快照，不能把B作品草稿写入A作品。不同作品文件独立；重启恢复显式保存的草稿，未保存内存修改不会在进程被杀后冒充已保存。

写入用.tmp+flush、保留备份并rename；写失败保留已有照片和记录并提示。放弃采用draft=null的持久状态。读取草稿只信当前主文件，不从旧.bak/.tmp复活已放弃或损坏参数；损坏/版本或引用不匹配仅忽略该草稿并提示，原作品和成片仍可使用。备份是诊断/人工恢复材料，不自动回滚已放弃的草稿。异常断电等设备行为仍待真机故障验证，不把单元测试当作断电保证。

旧W01～W04.1作品无草稿时正常进入；缺失原片会说明暂不能编辑、仍可回详情看已有成片，保存按钮禁用。未改变原有索引升级、相册滚动/翻页、滤镜成片重试、导出与相机返回规则。

## 预览的真实性边界

使用原始JPEG的ResizeImage.fit预览，解码目标限制在1280×1280以内，复用ImageCache，不在每次拖动读取/写入全尺寸JPEG。尺寸取实际解码结果，原始文件方向不被再次改写。

基础调色仅用Flutter ColorFiltered的近似sRGB交互矩阵；裁剪用显示区域裁切，不生成照片。界面常驻简短“交互预览·原片底图，滤镜效果待接入”，明确当前不是正式滤镜编辑成片。不模拟正式LUT视觉，不调用截图，不允许把近似结果保存为导出。预览更新32ms合并，定时器只读取最新配方，异步图片读取有代次保护。

EditorRenderAdapter.supportsFormalRender=false，formalRequest明确抛UnsupportedError。现阶段唯一保存操作是真实保存草稿；测试核对该路径没有调用renderPhoto或把调色参数静默丢弃后假报成片成功。近似预览矩阵的顺序、范围与像素值只属于本地交互，不代表B的最终色彩或算法。

## 文件清单（本轮增量）

- lib/editor/edit_recipe.dart：不可变编辑/草稿/会话模型、坐标空间和裁剪几何。
- lib/editor/editor_controller.dart：工具切换、dirty、重置/恢复和最新预览节流。
- lib/editor/editor_render_adapter.dart：近似交互预览及正式协议防误用边界。
- lib/editor/crop_surface.dart：有效图片范围、拖框/四角、遮罩和九宫格。
- lib/editor/photo_editor_page.dart：编辑页、安全返回、参数保存、图片生命周期。
- lib/works/work_store.dart：复用现有目录和队列增加草稿读写/隔离/放弃。
- lib/works/work_review_page.dart：编辑入口，返回保留现有详情和相册路径。
- test/editor_draft_test.dart：模型、存储与真实测试JPEG组件验证。
- test/camera_preview_page_test.dart：既有相机→相册→详情回归中加入编辑再返回，保留原断言。
- 本报告与HANDOFF_A.md。

原生代码、正式LUT/缩略图及本地Mock没有因W04.2-A新增业务修改；git中这些路径的既有变化属于保留的W04.1，不整目录覆盖或回滚。

## 自动化验证边界

新增14项覆盖：调节边界/工具保留/恢复区别、快速预览最后值、模型冻结/版本/正式协议拒用、自由和比例裁剪边界/横竖坐标、不同作品持久化与原片/metadata字节不变、已提交与草稿隔离、放弃/损坏不复活旧备份、外来ID拒绝、写失败保护、相册详情编辑保存、Android返回确认、旧照片、原图缺失禁用保存、黑边拖动隔离。原有65项Flutter与53项原生覆盖保留。

组件测试使用独立D:/DevTemp目录和已有合成测试JPEG，显式推进Flutter帧并等待真实文件/图片解码；后台句柄在组件生命周期内等完再清理，未增加生产固定延时、跳过测试或降低断言。电脑只能证明状态/存储/几何及构建，真实触摸、EXIF/镜像、低内存、进程中断和视觉效果仍需B实测。

最终命令、APK、签名与资源结果见交付补记和calibration/builds/w042-a-*.log。W04.1真机状态仍待回执。

## 可直接发给B的接口对接清单

W04.2-A已完成编辑交互和独立草稿，正式渲染尚未接入，请确认/提供统一组合渲染能力（扩展现有renderPhoto或独立方法均需明确文档，以下只是语义清单，不是已定协议）：

1. 输入始终原始JPEG，关联workId/requestId及编辑revision；完整LUT ID/version/SHA/精确强度与裁剪、基础调色一次执行，不能基于上次压缩成片叠加。
2. 裁剪坐标字段、LTRB或XYWH、单位与基准空间。A当前为转正后原片归一化0～1；请说明EXIF 1～8、EXIF0未知、像素已旋转、前摄镜像分别怎样处理且只处理一次。回传实际来源尺寸、裁切范围及输出方向。
3. 曝光范围/单位/中性值、对比度和饱和度范围/中性值、非法值拒绝还是裁限，以及LUT/基础调色/裁剪/旋转的正式执行顺序和色彩空间。A当前[-1,1]只属UI，需适配，不可直接当原生值。
4. 是否提供降采样编辑预览，目标尺寸/取消/请求代次/实际应用确认；CPU/GL内存与线程策略，避免频繁全尺寸编码。
5. 正式JPEG输出尺寸、质量、方向/EXIF/镜像、唯一私有路径；成功回传应用过的完整配方/版本/SHA、实际应用字段、耗时、输入/输出尺寸、requestId/editRevision。失败区分资源缺失、参数不支持、解码、OOM、存储不足、写入失败、取消/过期；不得静默忽略参数或覆盖原片。
6. 新成片、旧成片、原片的关系和成功后索引更新时点：只有新文件及回执核实成功才切换，失败保留旧成片，MediaStore继续导出明确选中的成功成片。

请在荣耀X50i+/Android14覆盖安装w042-a-debug.apk保留旧数据，先验证详情编辑入口、原片预览、四角/移动/纵向比例与黑边限制、三项滑杆/单项重置/恢复区别、系统返回的继续/放弃/保存、保存草稿后强停重开恢复、跨作品隔离，再回到相册和取景继续拍。此包不会生成调色成片，保存提示仅为草稿；请勿把近似交互预览视为正式导出验收。W04.1相册及相机回执仍请独立补充。

## 最终交付结果

| 命令/检查 | 实际结果 |
| --- | --- |
| flutter pub get | 成功；依赖未升级，保留既有19项新版提示 |
| flutter analyze | 无问题 |
| flutter test | 79/79通过，新增14项，原65项覆盖保留，无跳过 |
| Android :app:testDebugUnitTest --rerun | 53/53通过，0 failure/error/skipped，原生任务实际重跑 |
| flutter build apk --debug | 成功 |
| apksigner verify | Android Debug v2通过，与旧版同证书 |
| 正式资源 | 三个17³ LUT、各4913行RGB，SHA与目录匹配；APK内LUT与三张正式缩略图逐字节一致 |
| git diff --check | 通过；未提交或推送 |
| 真机安装/编辑表现 | 待B验证，W04.1也仍待回执 |

APK：D:/ai-camera-mvp-backend/client/calibration/builds/w042-a-debug.apk。
SHA256=A34B837D91D742F6B01C506F964B76D470FD0EF3DFF4C5A053C44C8E0CB1F12A。

aapt核实com.guangji.photoguide、versionName0.1.0/versionCode1、compile/target36、min24；无新增权限。签名证书SHA256=2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1。w041旧包SHA256保持3A35714062312669D7E5FE2D7D8056C0BC028C957EBE3F039494A74D7F756DA5；所有旧包保留。

最终日志calibration/builds/w042-a-{pub,analyze,test,native-tests,native-summary,build,signature,package,assets,apk-sha256}.log。editor-probe等为迭代定位记录，不是最终验收结果；全量79项以w042-a-test.log为准。Gradle已有弃用提示未屏蔽。无手机，不能把组件测试的恢复/裁剪结果写成真机通过。完成后停止于W04.2-A。
