# W04.1 作品索引与详情

## 基线与范围

仓库 D:/ai-camera-mvp-backend，分支 codex/a-w023-calibration，开始时HEAD=6463a74f9a63a00002125d9d380f94f4bd569ca8、工作区干净。保留W01～W03相机、滤镜、配方快照、渲染和导出。本阶段不提交/推送，不进入W04.2，不做调色、场景识别、推荐、删除或云同步；未操作旧项目。

第三周最终人工回执已补记HANDOFF_A.md、W03_3_FILTER_EXPORT.md：荣耀X50i+/Android14，长按恢复、强停后查看原片/成片、重复保存保护、横屏导出方向通过；连续拍摄无明显卡顿/闪退/黑屏，B表示体验可接受，第三周核心验收通过。继续保留CCD单次5462ms、胶片JSON尾部截断、同输入GPU/JPEG精确色彩专项、W02坐标校准；人工体验不等同内存压力测试。

## 现状核查与存储选择

原方案已经以requestId的UTF-8十六进制为文件名，在getApplicationSupportDirectory()/works保存一份JSON及一份原片JPEG；成片由B的PhotoRenderer输出到files/renders，metadata以requestId和冻结filterRecipe关联，后台完成只更新该记录。原片/配方持久化、去重、失败不入库、MediaStore去重已有实现；之前按JSON修改时间排序，缩略图只是Flutter缩小解码原片，没有完整相册页。

本轮保留这套权威记录，增量升级为schemaVersion=2，不引入第二套数据库。path 1.9.1原先是传递依赖，本轮声明为直接依赖用于跨平台路径处理，没有升级其版本或加入大型存储依赖。

## 作品索引结构与路径

JSON根保留requestId、file、createdAt、metadata，增加schemaVersion、updatedAt、captureTimeSource、index。workId沿用requestId。新拍摄时间优先取快门冻结captureContext.createdAt，其次已有拍摄时间，最后才是记录创建时间，保留来源标记；历史记录没有时间则保持未知，排在已知时间之后，以ID稳定排序，不伪造历史拍摄时间。

index保存或关联：workId/requestId、capturedAt/updatedAt/时间来源、originalRelativePath、renderedRelativePath、thumbnailRelativePath/thumbnailRoot/thumbnailKey、原片及成片尺寸、orientation、原片与成片EXIF、预览/成片镜像、画幅、cropRect/sourceCropRect/cropSpace、lens、filterId/filterName、精确strength、recipeVersion、lutSha256、renderStatus、exportStatus。完整原生metadata、诊断、快门快照、矩阵和filterRecipe继续保留，未知字段为null或unknown。

- 原片和唯一索引：应用私有持久files/works/<编码ID>.jpg与.json，均不在缓存。
- 成片：私有持久files/renders/<唯一文件名>.jpg，索引相对works记录为../renders/...；原片不被覆盖。
- 缩略图：可重建cache/work_thumbs/<版本键SHA256>.jpg；索引用thumbnailRoot=cache和相对路径关联。清缓存不丢作品。
- 原生历史metadata中的诊断绝对路径保留；运行时基于当前私有根解析索引相对路径。已知旧私有/works、/renders前缀可重定位，非本应用已知布局的旧路径保留原值，不随意搬移用户文件。

首次load扫描每份JSON一次，升级并建立内存目录；再次打开相册使用目录缓存，捕获/渲染/导出/缩略图更新以同一requestId维护目录并通知页面。排序只按拍摄时间，后台任务完成不会把旧照片排到首位。元数据仍按记录串行原子更新，渲染和缩略图任务独立，不阻塞下一张拍摄。

## 旧作品升级与中断恢复

W01原片、W02缺少metadata、W03配方待渲染/已有成片均沿用原记录。升级不解码、不压缩、不删除或覆盖JPEG；重复升级不会新增作品，原始metadata不被补造。旧成片文件存在但状态/配方不完整时仍可查看和导出，renderStatus保持unknown，不标记renderApplied=true，不擅自重新渲染。

写入先落.tmp并flush；替换前保存上一份有效.json.bak，再原子rename。读取优先主记录，损坏/缺失时尝试有效.bak和.tmp；主记录有效时不会盲用未提交临时版本。迁移失败仍尽量提供内存中的旧记录，保留原记录和恢复路径。完全损坏记录不影响其他作品，页面提示部分记录异常，文件留存，不清空数据。相同ID的.json/.bak/.tmp合并为一个候选。

同requestId重放沿用原记录；若只有恢复记录则先恢复，已有原片也不会被重写。拍摄失败/取消不新增记录。部分图片丢失时目录条目保留；成片缺失可看原片，有配方时详情可重新处理；原片缺失但成片仍在可看成片；二者均缺失则友好提示，不崩溃、不影响其余作品。

## 相册、缩略图与详情

默认仍进入取景。快门左侧最近照片入口进入“相册”，空时保留56像素小相册图标，无大空卡。相册深色紧凑网格，竖屏三列，横屏按宽度3～7列；按需构建，优先最近拍摄。空相册显示“还没有照片 / 拍下你的第一张照片 / 返回拍摄”。普通网格不显示ID、路径或JSON，也不扫描系统图库或申请读取系统相册权限。

可见格子才请求缩略图。新增原生createThumbnail(inputPath,key)->私有缓存路径，在专用单线程后台执行，与滤镜GL及全尺寸渲染线程分离。先读JPEG边界、按2的幂采样到最长边约640以内，复用B已有EXIF变换，再缩到最长边320、JPEG质量82。不会为网格一次性解码全量原图。缓存版本键含来源路径、大小、修改时间、渲染状态；新成片选择新来源。并发相同请求合并，旧原片任务不能覆盖成片任务；旧缓存可替换清理，丢失则重建。

点任意格子进入对应WorkReviewPage详情，优先存在的成片，可切原片、双指缩放和拖动。详情左右滑动使用相册当次排序快照，放大后禁用翻页以优先拖图，缩回后恢复翻页。普通信息只显示拍摄时间、滤镜及百分比、当前原片/成片；requestId/JSON留在debug复制入口，不常驻。保留渲染状态/失败重试和系统相册保存。返回相册保留原ScrollController和滚动位置。

相机→相册整段复用原_openSecondary：先flush和stop/取消旧事件，保持AndroidView直到原生停止完成，再进入相册；详情嵌套导航不重启相机；回到取景时才恢复原镜头、画幅、滤镜和自定义强度。最近作品恢复增加代次保护，早先读取不能覆盖刚拍的新照片。照片分析调用相机返回原片的原行为保留。

## 修改文件

- lib/works/work_index.dart（新增）：版本化投影、路径与旧私有根解析。
- lib/works/work_store.dart：增量索引、目录缓存、迁移/恢复、拍摄排序、通知与缩略图单次任务；复用原渲染/导出。
- lib/works/work_gallery_page.dart、work_thumbnail.dart（新增）：网格、空态、按需缩略图、详情分页与滚动保留。
- lib/works/work_review_page.dart：兼容文件缺失、普通拍摄信息、翻页/缩放协调和实时索引更新。
- lib/camera/camera_preview_page.dart：相册入口、最近照片读取代次保护，复用已有生命周期。
- lib/native/camera_bridge.dart、原生camera/CameraBridge.kt：新增缩略图桥接与独立线程释放。
- 原生render/PhotoThumbnails.kt（新增）、PhotoRenderer.kt：采样缓存；只开放既有EXIF助手给缩略图复用，不改正式滤镜算法。
- pubspec.yaml/pubspec.lock：现有path转为直接依赖。
- test/work_gallery_test.dart（新增）、test/camera_preview_page_test.dart、原生PhotoThumbnailsTest.kt（新增）：索引/升级/缓存/界面/生命周期及采样边界回归。
- HANDOFF_A.md、W03_3_FILTER_EXPORT.md、本报告。

## A/B接口核查

已有renderPhoto(inputPath,recipe,requestId)保留，返回路径、实际配方、SHA、状态、尺寸、EXIF和耗时；继续核对对应作品后更新，filterAppliedToCapture=false语义不变。MediaStore导出保持Android29+ pending/发布及Pictures/光迹，minSdk24下24～28仅按需旧版写权限。没有新增全盘/图库读取权限。

本阶段必要的原生缩略图接口已实现，无需B补写阻塞接口。B可审阅PhotoThumbnails的采样、EXIF和低内存实机行为。场景分类/滤镜推荐映射留给后续，不是本阶段依赖，未接入。

## 电脑验收与待真机事项

自动化覆盖：新拍/同ID去重、120条连续记录隔离及倒序/重启/热目录读取、W01～W03及绝对路径兼容、重复升级保持图片字节、损坏与中断恢复、渲染只更新一条作品、未知旧成片直接导出且不伪造成功、缩略图丢失重建/并发合并/成片竞争、空相册、120格按需构建、选中正确详情/左右浏览/缩放禁止翻页、返回保留滚动、缺失照片提示。原相机、快照、滤镜、导出及原生测试覆盖全部保留。

组件测试使用真实本地JPEG与独立D:/DevTemp/w041-*合成目录，未混入用户作品。测试等待真实文件I/O并继续推进Flutter帧；临时目录删除前等待后台句柄结束，未用生产固定延迟、跳过测试或降低断言。120条桌面样本测量包含生成/写入/冷和热读及重新加载，不代表手机速度。

最终命令、计数、签名与APK校验结果见本报告交付补记及calibration/builds/w041-*.log。实机迁移、缩略图方向、滑动/缩放手感、长相册内存、快速进出及相机恢复等待B复验；不能由JVM/组件测试直接判为真机通过。

## 给B的消息

请在荣耀X50i+/Android14保留现有数据覆盖安装client/calibration/builds/w041-debug.apk，勿清数据。默认仍进取景，点快门左侧缩略图进入“相册”：核对旧原片、已有滤镜成片都在，新增连拍不同滤镜后倒序正确、不重复/串图；缩略图方向、横竖网格和滚动正常。点不同格子进详情，左右翻页，双指放大后拖动应只拖照片、缩回再翻页；切原片/成片并保存系统相册，debug复制仍对应当前作品。返回相册应保留滚动位置，再返回取景应自动恢复镜头/画幅/精确强度并继续拍，无持续黑屏或永久降级。快速进出、后台/旋转、强停重开多次；测试副本中清缩略图缓存及模拟缺失文件，确认可重建/友好回退，不删除正式原片。请记录大量作品滚动、内存和恢复耗时，异常附操作步骤、录屏和对应JSON。旧GPU/JPEG精确色彩与W02坐标专项状态保持，勿据此扩大本轮验收。

## 最终交付补记

| 检查 | 实际结果 |
| --- | --- |
| flutter pub get | 成功；仅将已锁定path 1.9.1转直接依赖；19项可用新版提示未擅自升级 |
| flutter analyze | 无问题 |
| flutter test | 65/65通过；保留原53项覆盖，新增12项索引/迁移/缓存/相册测试 |
| Android原生全量 :app:testDebugUnitTest | 53/53通过，零failure/error/skipped；保留原51项，新增2项缩略图采样/非法尺寸 |
| flutter build apk --debug | 成功 |
| 签名 | apksigner verify通过，Android Debug v2，同旧证书 |
| 正式资源 | 三个17³ LUT各4913 RGB行，SHA与正式目录一致；APK中LUT/三个正式缩略图逐字节匹配 |
| git diff --check | 通过；未提交/推送 |
| 真机安装与本阶段验收 | 待B确认 |

最终120条合成作品样本为1894ms，包含写入、冷/热索引读取及重载，记录在w041-test.log；只是一轮桌面验证，不是设备性能指标，也不是单次打开相册的耗时。原生Gradle保留现有弃用特性提示，未屏蔽检查规则。

APK：D:/ai-camera-mvp-backend/client/calibration/builds/w041-debug.apk，190969670字节。SHA256=3A35714062312669D7E5FE2D7D8056C0BC028C957EBE3F039494A74D7F756DA5。

aapt核实包名com.guangji.photoguide、versionName=0.1.0/versionCode=1、compile/targetSdk36、minSdk24；无新增图库读取权限。签名证书SHA256=2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1。旧w033包SHA256保持89D7D155D1ACB705866C85A5BAFBC2391417D6B8BA28C21CF0F089795D6235A6，旧安装包均保留。

日志：calibration/builds/w041-{pub,analyze,test,native-tests,native-summary,build,signature,package,assets,apk-sha256}.log；源码工作区保留未提交修改，未加入测试私人材料。仅完成W04.1，等待B真机回执。
