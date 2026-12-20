# W03.3 原色对比、滤镜成片与 JPEG 导出

## 范围与基线

本轮在 D:/ai-camera-mvp-backend、codex/a-w023-calibration 上工作，HEAD 为 f7333acc67b4d5762c7ef83eafc6cc7fe6073819；已有 W03.2-R2 未提交修复完整保留。没有操作旧项目，没有提交、推送或进入 W04。继续使用 D 盘 Flutter、独立 JDK17、Android SDK、Pub/Gradle 缓存。

## W03.2-R2 真机回执

已读取 D:/QQFiles/新建文稿.docx；所给录屏在本机解码检查了关键帧，未将关键帧抽查称为完整视频验收。荣耀 X50i+ / Android14 的主流程通过以 B 回执为准：前后台、自定义强度、切镜/旋转/画幅、回看/分析返回均可恢复并继续拍摄；胶片约36.55%、CCD约82.14%，快门与原生配方一致；可读记录未发现 FILTER_TIMEOUT、PREVIEW_LAYOUT_NOT_READY 或 PREVIEW_STALLED。

保留观察：一条 SESSION_INVALIDATED（2026-12-20T02:46:38.605434Z，sessionId=null，applySequence=7，reason=session changed during resource verification），其含义与资源验证期间旧请求被会话变化取消相符，但现有片段不足以证明所有上下文均正常；不据此改动相机方向/坐标或扩大重构。部分首帧恢复约1～1.6秒，持续 GL 故障及手动重试尚未实测，横屏布局仍待后续处理。

## A/B 能力与接入

原有 B 实现已具备 CameraX/OpenGL 实时 LUT、正式 17³ 资源、Lut3D 三线性采样、PhotoRenderer 静态解码/EXIF/LUT/JPEG 及 renderPhoto 桥接；此前 Flutter 未正式接入成片，作品仍是原片+配方。系统相册导出原先没有接口。

本轮复用 B 的采样算法与正式资源，在原有渲染器内修复接入缺口，没有另写第二套 LUT 算法。原实现存在 LUT 失败静默回传原片、拍立得额外加白边改变尺寸、全图像素数组及多份 Bitmap 开销。本轮改为严格失败、去掉不属于实时 LUT 的额外边框、16行像素工作区与可变 Bitmap 就地处理，并显式使用 sRGB 解码。LUT 文件/版本/风格没有修改；CPU 节点量化对齐预览实际使用的8位纹理，混合仍为 original + (LUT - original) × strength。

新增 MediaStore exportPhoto；A 侧已接入必要原生接口，没有等待 B 补写的必需接口。上述原生改动仍需 B 审阅，Android 解码/EXIF/内存/图库及实际 GPU 视觉需要真机验收。

## 实际行为

- 非原色就绪预览上长按临时提交原色，确认后显示“原图”；松开、取消或移出预览恢复精确配方，并等待实际原生确认。正式选择不被临时状态改写，对比和恢复期间保护快门。单击对焦仍走原坐标接口；控件与滑杆不加入比较手势。会话/后台/离页取消旧比较，后续沿用原会话恢复；尺寸变化先结束比较，重绑继续使用代次隔离。
- 每张照片先保存私有目录原片和独立 requestId/冻结配方，然后异步排队渲染。不会等待成片才允许下一次拍摄。renderPhoto 使用这张作品持久化的配方，禁止读取最新相机选择；回执核对 requestId、ID/版本/强度、SHA及真实应用标志。
- 输出到私有 files/renders 的唯一 JPEG 文件，不覆盖原图，不截图，不叠加 UI。原片 EXIF 按已有规则转正一次，成片写正常方向；不再额外裁切、拉伸或加边框。原始 EXIF=0 仍在拍摄记录保留，渲染按原始像素方向处理，未知状态不改写为原片 EXIF=1。
- 大尺寸解码、LUT和压缩在独立后台线程；串行渲染限制并发内存，额外像素数组只保存16行。超过32MP或当前可用堆无法容纳保守估算的两份 Bitmap+16MB时明确失败，保留原片并可重试，不暗中缩小照片；真实设备峰值/耗时仍待测。
- 回看默认展示已完成成片，可切原片/成片，处理中显示状态，失败可重试。旧作品缺少配方仍可查看原片。最近照片入口与冷启动记录恢复保留。
- “保存成片”复制真实 JPEG 到系统图库，不重新截图/压缩。Android29+ 使用 MediaStore pending 行及 Pictures/光迹；24～28仅按需申请旧版写入权限（Manifest maxSdkVersion=28）。唯一文件名，同一作品并发请求合并，原生持久 URI 去重；写入/发布失败回滚新增条目，不动原片和成片。Android14不申请全盘文件访问权限。

## 记录与诊断

保留 requestId、recipeId/filterRecipe.id、version、strength、lutSha256、原生拍摄上下文和校准矩阵。新增 renderedPath、renderRecipe、renderStatus(processing/ready/failed)、renderApplied、renderDurationMs、renderWidth/Height、renderExifOrientation、renderColorSpace、renderLutSha256、renderError；另存 exportStatus、exportUri/exportError。原始拍摄没有应用滤镜，因此 filterAppliedToCapture 保持 false，不能把后处理成功混成拍摄时应用。

回看 debug 复制按钮复制当前作品的完整记录，包括原片保存路径、成片状态和导出结果；显示实际滤镜、强度、预览应用状态及当前展示原片/成片。数据库写入和渲染队列分离；更新处理状态保留记录原时间，避免旧作品渲染结束后抢占“最近一张”。渲染/导出重试不重复新增作品。

## 修改文件（W03.3，另保留既有 R2 文件）

- lib/camera/filter_controller.dart：临时原色、确认恢复、取消/失败保护。
- lib/camera/camera_preview_page.dart：预览手势、快门保护、异步成片与回看接入。
- lib/native/camera_bridge.dart：renderPhoto requestId、exportPhoto。
- lib/works/work_store.dart：独立路径/配方验证、串行渲染、幂等导出、兼容记录。
- lib/works/work_review_page.dart：成片/原片切换、处理/重试、相册保存及复制状态。
- android/app/src/main/AndroidManifest.xml：仅旧系统写权限。
- 原生 camera/CameraBridge.kt：后台 render/export 入口与明确错误。
- 原生 render/PhotoRenderer.kt、Lut3D.kt：复用并修正静态渲染路径、复用采样缓冲/预览量化。
- 原生 render/FilterPixels.kt、GalleryExporter.kt（新增）：共享颜色混合、MediaStore 写入。
- test/filter_output_test.dart（新增）、test/camera_preview_page_test.dart：比较、配方不变、取消/失败恢复、渲染失败重试与原片保留、导出结果/重复点击和原有相机回归。
- 原生测试 render/FilterExportColorTest.kt（新增）：10组固定色卡算法对照。
- calibration/w033-fixed-chart.png、本报告、HANDOFF_A.md。

## 一致性验证与边界

固定输入为16块 RGB 色卡，128×128，测试产生 build/w033-evidence/fixed-chart.ppm；同像素 PNG 保存于 calibration/w033-fixed-chart.png。可复现测试覆盖原色以及胶片/CCD/拍立得各0%、50%、100%共10组。独立按 GPU atlas 字节布局、R/G 双线性+B线性采样计算预期，与复用 B 三线性采样的 CPU 输出逐通道比较（允许浮点取整1个8位色阶），0%精确保持输入。检查了RGB次序、混合、边界色块；没有用渲染器自己的输出作预期。

该测试不运行真实 GPU 或 Android Bitmap/JPEG。数学规则通过不能等同真机视觉一致：相机ISP、外部纹理色彩转换、GL精度、Android EXIF路径及JPEG编解码需 B 验证。JPEG质量92会有独立的有损误差，原色/0%后处理JPEG也不承诺与原片字节相同；本机未测实际JPEG误差，不虚报数值。没有 UI 叠图的源码路径已核对，真实成片尺寸/方向/边缘/有无花屏仍待真机。

## 验证与交付

flutter pub get 成功；flutter analyze 无问题；flutter test 53/53、原生全量单元测试51/51通过，0失败/跳过，保留原45/41覆盖；flutter build apk --debug成功。没有降低断言或跳过失败项。Gradle仍提示已有弃用特性，未关闭检查规则。

APK：D:/ai-camera-mvp-backend/client/calibration/builds/w033-debug.apk。
最终APK SHA-256：89D7D155D1ACB705866C85A5BAFBC2391417D6B8BA28C21CF0F089795D6235A6。
包名 com.guangji.photoguide，versionName=0.1.0，versionCode=1，compile/target=36、min=24（最终aapt检查）。Android Debug v2签名验证通过，与已有包同证书（SHA256 2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1）。安装状态：待 B 真机确认。

三个 LUT 均为17×17×17、4913行，SHA与正式目录相符；APK中的三个LUT和三个正式缩略图与工作区逐字节一致。资源无换行修改。详见 calibration/builds/w033-assets.log。

日志位于 calibration/builds/w033-{pub-get,analyze,test,native-tests,native-summary,build,signature,package,assets,apk-sha256}.log。旧 R1/R2 等安装包保留；w032-r2 SHA256仍为07514DC8A22E3C7CB6D72534387339CB5F4FED508C09BC6F90EC8804906DF6E5，w032-r1仍为7108CCA0E073812F4F0B78A8C97BE714C3449525EB934869ACE4E919215EDD49。

## 可转发 B 的验收消息

请在荣耀X50i+/Android14覆盖安装 client/calibration/builds/w033-debug.apk，仍停在W03.3：

1. 胶片36.55%/CCD82.14%下长按画面看原色，松开恢复精确强度；试移出、手势取消、后台、旋转；确认比较时不能误拍，单击仍对焦，点控件/拖滑杆不会触发比较或对焦。
2. CCD82%拍一张，马上换胶片37%拍第二张；回看默认成片、切原片对比，每张复制JSON核对requestId和配方独立、renderStatus=ready、renderApplied及renderedPath，filterAppliedToCapture仍为false。返回继续拍摄，强停重开后仍能查看。
3. 用 calibration/w033-fixed-chart.png 固定输入色卡作取景参考（保持固定机位/曝光），检查原色和三滤镜0/50/100%，前后摄、三画幅、横竖屏的方向/裁切/镜像、边缘和无UI叠图。实景拍摄不是同一像素输入，不能代替无损算法对照；请分别记录视觉差异和JPEG误差。
4. 每张点“保存成片”，系统图库 Pictures/光迹应出现正确JPEG；连续点击不重复导出。确认原片/成片/图库三者内容和方向。Android24～28旧版权限、存储不足/拒权/写失败需另有对应设备或可控故障环境验证，失败不损坏已有照片。
5. 回看/分析返回、后台、切镜/画幅/旋转多次，检查原有预览恢复和缓存性能。若处理失败，可回看重试；复制该照片JSON及相机诊断并附操作时间/录屏。GL持续故障和手动恢复原待验状态保留。

未接设备，不宣称真机视觉、图库写入或峰值内存已经通过。完成电脑工作后停在 W03.3，等待 B 回执。

## 第三周阶段性收尾：W03.3 真机回执

本节补记后续回执，更新上述电脑端交付时的待验状态；历史测试和构建记录保留。本次仅整理记录与本地 Git 备份，没有修改业务逻辑、重新构建或扩展到 W04。

资料为 D:/QQFiles/1.(1).docx、D:/QQFiles/4.色卡测试 (1).docx；设备为荣耀 X50i+、Android14。原始文档和私人测试照片仅在原位置读取，没有复制进提交。通过文档 XML 核实可读字段，并从内嵌 JPEG 文件头读取实际尺寸：前一份有2张普通照片，后一份有10张色卡照片，12张均为2978×3970。文档有重复诊断内容，按两张独立作品记录，不把重复 requestId 文本视为新增拍摄。

| 项目 | 本轮结果与证据边界 |
| --- | --- |
| CCD实际强度 | 0.8156828880310059，即81.57% |
| 胶片实际强度 | 0.36782723665237427，即36.78% |
| 作品隔离 | 两张照片的 requestId 及成片文件路径各自独立 |
| CCD成片 | 可读记录 renderStatus=ready、renderApplied=true，renderWidth=2978、renderHeight=3970 |
| CCD处理耗时 | renderDurationMs=5462；列入后续成片渲染性能优化，不在本次修改算法或放宽标准 |
| 系统相册 | 根据 B 本轮回执，导出主流程已验证；不等同重复保存及横屏方向已通过 |
| 照片观察 | 本轮回传未观察到明显花屏、黑边、相机UI叠图；此为回传观察，不是颜色精确一致性验收 |
| 胶片JSON | 尾部截断；只记录可读取的强度、requestId和路径，不能套用CCD字段补造胶片渲染状态、耗时或导出结果 |

保持待确认：长按原色及松手恢复；强制停止后重新读取原片和成片；重复保存保护；横屏导出方向；真实预览与JPEG颜色精确一致性；连续拍摄内存和渲染性能；W02遗留坐标校准（≤3%专项验收及暂缓的前摄六组）。单张5462ms不是连续拍摄性能结论，10张色卡照片也不能直接证明真实GPU与JPEG颜色精确一致。

第三周已形成的成果：紧凑滤镜栏及强度控制、B正式LUT/实时预览接入、GL/预览生命周期恢复、LUT后台预加载和缓存、快门配方冻结与异步隔离、原色长按比较、独立JPEG成片/原片回看、失败重试、MediaStore系统相册保存、作品持久化及无需adb的诊断复制。电脑端原有53项Flutter和51项原生测试、静态分析与构建/签名/资源校验记录保留；本次只有文档更新及Git备份，没有重新运行测试或声称新增验收通过。

当前无阻塞第三周已交付功能、必须由 B 补写的接口；已有 renderPhoto/exportPhoto 和实时滤镜确认接口可用。B后续重点回传上述待验项，配合真实GPU、JPEG方向、存储异常及内存性能验证。之前的SESSION_INVALIDATED观察、部分首帧恢复约1～1.6秒、持续GL故障/手动重试未实测和横屏布局事项继续保留。

本地备份纳入所有未提交有效源码、测试、固定测试色卡及交接报告；正式LUT和缩略图此前已受Git跟踪且没有改动，不重复制作或覆盖B资源。排除APK、构建产物和日志、缓存、临时/备份文件、本机配置、密钥及私人资料。不推送、不强推、不合并main，停止等待下一阶段指令。

## 第三周最终验收结论（B最新人工回执）

荣耀X50i+、Android14：长按原色与松手恢复、强停重开读取原片和成片、快速重复点击保存去重、横屏导出方向均由B人工确认通过。连续拍摄没有明显卡顿、闪退、黑屏，B表示实际体验可以接受。以上对应历史待验项正式更新为真实人工回执结果，第三周核心功能验收通过；不将人工体验写成电脑端实测或内存压力测试结论。

继续保留CCD单次渲染5462ms的性能观察、胶片JSON尾部截断的证据限制、同输入GPU预览/JPEG精确颜色一致性专项验证、W02遗留坐标校准。此前持续GL故障/手动恢复、部分首帧耗时等未报告的异常场景没有因此自动通过。本次补记不修改既有滤镜渲染算法。
