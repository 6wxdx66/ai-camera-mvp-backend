# W04.2-B 正式组合渲染接入

## Git与集成来源

开始时A分支codex/a-w023-calibration、HEAD=19640ee3bc88c4a9573cb049ceecc4c312f783f1、工作区干净。使用HTTP/1.1 fetch origin feat/w03-combined-render，未pull、merge、reset、clean或提交。

- B代码提交：35cbd07e4fefcb82147664663ba9863bfdfe35b1。
- B实际分支最新：3735654116ed73657cc2f2f6a70be14dfcd5845d（接口文档提交）。
- 共同祖先：a99ca3ca162b537ccdfb841ba89fec86a9af9c1a，正是B开发基础。
- B增量共6文件：RenderOptions、PhotoRenderer、CameraBridge、Dart bridge、RenderContractTest、正式文档；与A重叠CameraBridge.kt、PhotoRenderer.kt、camera_bridge.dart。
- A在祖先之后已有LUT缓存/预加载、GL恢复、快门保护、作品索引、缩略图和编辑草稿等大量增量；没有用B的旧文件替换A文件。

采用逐逻辑集成：A旧PhotoRenderer完整保留，B组合函数/调色/裁剪/白边逻辑迁入CombinedRenderer，像素计算抽为CombinedPixels供JVM验证；它是B组合算法的唯一实现，降采样确认预览与高清成片共用它。旧LUT-only路径不是新组合算法的替代实现。新增RenderOptions、契约测试和W03_3_COMBINED_RENDER.md取自B分支；Dart桥接以A当前文件增量扩展。没有未解决的Git冲突或目录覆盖，HEAD保持A提交，所有集成改动未提交。

## W04.1/W04.2-A回执补记

荣耀X50i+/Android14，按用户本轮提供的595f23a44baa61a47c4f616dd0c92882.mp4录屏观察转记，未把它称为本机独立逐帧验收：相册网格/历史作品、详情左右浏览、进入编辑、裁剪框调整、三项滑杆、恢复/草稿提示、重启后历史作品、返回相机预览均观察正常。

保留：强停后编辑参数精确恢复、跨作品草稿隔离仍待补验；相册冷启动缩略图短暂等待；A近似预览极端参数过曝观察。本轮增加正式算法确认预览，但不据电脑结果直接宣称这些真机问题已经全部解决。W02坐标与第三周精确GPU/JPEG颜色专项仍保持原状态。

## 协议、参数与方向

getRenderCapabilities需supported=true、version=2、cropSpace=normalized_oriented，才开放“保存成片”。旧renderPhoto(inputPath,recipe)不触发组合路径，旧拍照、回看、导出继续走原逻辑；编辑明确携带renderVersion2和组合字段。

UI归一化[-1,1]换算：exposureEv=exposure×2（-2～2，中性0），contrast=2^contrast（0.5～2，中性1），saturation=1+saturation（0～2，中性1）；warmth=0，无新增暖度控件；LUT强度0～1，original固定0。不是相机曝光补偿索引，也不把-100～100直接发给原生。

EditRecipe的oriented_original_normalized LTRB适配为normalized_oriented的{x:left,y:top,w:width,h:height}。以原片EXIF转正后的像素为基准，来源始终work.path原片，不使用屏幕坐标、黑边或前摄预览镜像。复用A/B已有EXIF1～8变换；EXIF0原值保留，按编码像素处理，不根据屏幕猜旋转。原生回传sourceOriented尺寸、cropWidth/Height、EXIF和outputExifOrientation=1语义，输出无原始旋转EXIF，不再次旋转。

固定执行顺序：EXIF→crop→曝光→对比度→Rec.601饱和度→暖度→正式LUT→拍立得白边→JPEG92。8-bit sRGB编码域，每个阶段clamp；LUT为正式17³资源与强度混合。拍立得border=max(12,floor(cropWidth×0.035))，最终宽=cropWidth+2border，高=cropHeight+2border+floor(border/2)，因此成片尺寸不等于无白边裁剪尺寸。

## 必要原生修复与保留

- 保留A路径约束、低内存前置检查、原EXIF助手、单线程renderExecutor，以及旧PhotoRenderer、CameraX/GL缓存、快门快照、缩略图接口，未改相机方向/对焦坐标。
- 组合输入限制私有持久文件，输出限制私有renders；A不传outputPath，原生使用唯一renderId并避免同名覆盖。预览输出只进cache，不能被正式提交。
- 修正B nullable LUT SHA与Map<String,Any>返回类型冲突，允许实际nullable回执；原色回传空SHA。
- B原裁剪会把不足一像素的框强行扩大，已改为按floor计算后拒绝空框。
- B整图IntArray和额外Bitmap开销改为16行缓冲；像素公式保持原样，曝光增益预计算、LUT采样数组复用，减少每像素分配。设置sRGB解码，保留保守内存门控，低内存可能明确拒绝高清任务，不偷偷缩小正式输出。
- 非有限参数在夹紧前拒绝，避免Infinity被夹紧伪装正常。输出flush后rename；内存不足/IO与B RenderException保留失败回执，不返回成功。磁盘不足目前归IO写入失败而非独立STORAGE_FULL枚举。

## 正式预览

停止调整350ms后请求同一CombinedRenderer，输入仍原始JPEG但采样到最长边约1024以内；裁剪、调色、LUT、白边顺序与高清一致，不在每次拖动处理全尺寸。拖动期间保留明确标注的Flutter交互预览，Rec.709合成矩阵与正式分阶段Rec.601算法并不完全相同，不能当作导出效果。

非裁剪工具在有效回执到达后显示正式算法预览。裁剪工具保留原片裁剪框，通过“查看正式预览/返回裁剪”核对包含LUT/白边的实际结果，避免把裁后预览再裁一次。原生跳过尚未开始的过期预览任务，运行中的过期输出不被采用且清理缓存；Flutter另有请求代次、销毁和文件清理保护。不能取消已经进入CPU循环的任务，只能丢弃其结果；预览和最终JPEG仍有降采样、取整及有损压缩差异。

## 非破坏性保存、恢复与导出

保存成片先冻结EditRecipe及workId/requestId，真实保存草稿，再以独立renderId调用原片组合渲染。同作品进行中任务合并，UI忙时不能重复提交或修改，原生渲染串行；不会把不同任务的回执绑定到别张作品。原生与Flutter都保持旧调用兼容。

核对success/renderVersion/renderId/requestId/originalPath、私有renders独立路径、文件存在/非空/JPEG头、滤镜ID/已知版本/SHA、强度/调色、cropSpace/裁剪各字段和正尺寸后，才原子更新原作品。新文件与原片必须不同，不允许缓存预览入库。根editing.committedRecipe保存已提交编辑，原capture metadata/filterRecipe保持原义，filterAppliedToCapture不改为true。详情显示已提交滤镜，索引更新触发新来源缩略图；重新编辑从committed或持久草稿恢复。

索引成功后才清理草稿；清理失败仍保留有效已提交图及可恢复草稿，不把照片成功伪装为旧图损坏。渲染/校验/索引写入失败保留原片、旧成片、草稿并提示重试；新输出尚未入库不会覆盖旧引用。原生未提供耗时字段时不沿用旧耗时，另记录A实际调用editRoundTripMs（含排队，不是GPU耗时）。

清理只针对私有renders内本应用编辑renderId命名、超过10分钟且没有任何作品主记录/备份引用的文件；多编辑任务并发时跳过。保留备份引用的旧成片与全部原片，不递归清空目录，失败不影响保存。最近未引用输出可能暂留，后续成功保存再安全检查。

导出复用WorkStore和GalleryExporter，重新读取当前成功路径，重置新版本exportStatus，导出最新成片而非预览/原片。MediaStore维持Pictures/光迹、29+ pending完整发布、24～28旧写权限与失败回滚；无需全盘访问。不同版本路径是不同导出对象，同版本重复点击仍去重。电脑只模拟状态/重试，实际图库事务待B。

## 改动与电脑结果

新增：CombinedRenderer.kt、CombinedPixels.kt、RenderOptions.kt、RenderContractTest.kt、CombinedPixelsTest.kt、test/combined_edit_test.dart、B正式接口文档、本报告。
修改：CameraBridge.kt、camera_bridge.dart、editor_render_adapter.dart、photo_editor_page.dart、work_store.dart、work_review_page.dart、HANDOFF_A.md。

pub get成功；analyze无问题；Flutter90/90通过（原79保留，新11项包含映射两端/中性、旧桥接、重复请求、成功/失败/旧ID/原片路径/目录越界/参数错配保护、重启恢复、导出失败重试）；原生59/59通过（原53+B契约4+真实共享像素计算2），无跳过或降低断言。固定测试JPEG用于Dart文件/索引链路，JVM固定色块检查曝光clamp/中性/Rec.601；这些不是Android Bitmap/真实JPEG端到端测试。旧LUT色卡测试保留。

当前技术限制：未接安卓设备，未执行真实Android JPEG/MediaStore仪器测试；EXIF1～8、未知0、前后摄、横竖实际裁切、拍立得白边/高清内存/存储故障与正式预览视觉都须真机复验。没有声称完成物理GPU/JPEG逐像素色彩验收，原有相册冷启动等待仍观察。普通UI失败提示以保留/重试为主，精细错误码在原生异常中；并非每个底层存储故障都有独立枚举。

## 给B的验收清单

请保留数据覆盖安装w042-b-debug.apk，先从已保存草稿进入编辑（应能保存成片），再测原色+裁剪调色、胶片/CCD强度和拍立得白边。检查±2EV、对比度0.5/1/2、饱和度0/1/2，拖动后等待正式预览；裁剪模式点“查看正式预览”，对照高清输出范围/白边。连续编辑同一作品并重启，参数/最新成片应恢复，作品数量不增加，原片/拍摄配方不变。

验证前后摄×横竖方向、EXIF1～8及未知0的测试副本，原片/新图/图库方向一致，无重复镜像；最新成片导出Pictures/光迹，重复点击不重复，故障后旧图和草稿可用。验证多次保存、快速退出、切作品、滑杆快拖与迟到预览，不能串图/回滚。对低内存、大图、存储不足做可控失败，记录错误码/操作/JSON，勿删除正式原片。再回相册/相机验证会话、滤镜强度和连拍。W04.1/A精确草稿恢复与隔离请独立补回执，不因本包自动全通过。

仅W04.2-B，未进入W04.3，未提交或推送。最终APK/签名/哈希与日志补记如下。

## 交付核验

- APK：D:/ai-camera-mvp-backend/client/calibration/builds/w042-b-debug.apk。
- SHA256：3CF2257EE59396561F883BF977747DCCC6F338B209EE7A04FF96EE52D950BC33。
- apksigner验证通过，Android Debug v2，同此前证书SHA256 2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1。
- 包名com.guangji.photoguide，0.1.0(1)，compile/target36、min24，无新增权限。
- 三个正式LUT 17³与三个正式缩略图在APK中逐字节匹配，SHA与目录一致，未改正式资源。
- 旧w042-a哈希保持A34B837D91D742F6B01C506F964B76D470FD0EF3DFF4C5A053C44C8E0CB1F12A，w041保持3A35714062312669D7E5FE2D7D8056C0BC028C957EBE3F039494A74D7F756DA5，之前安装包保留。
- 日志calibration/builds/w042-b-{pub,analyze,test,native-tests,native-summary,build,signature,assets,package,apk-sha256}.log。最终90项Flutter与59项JVM均通过，分析零问题、构建成功；保留已有Gradle弃用提示，未屏蔽规则。
- 安装状态、实际组合成片视觉及系统相册写入：待B真机确认。
