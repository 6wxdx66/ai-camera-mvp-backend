# W03.2-R1 实时滤镜加载性能与超时修复

电脑端完成，荣耀X50i+ / Android14性能效果待B验证。基线为A分支codex/a-w023-calibration的a99ca3ca162b537ccdfb841ba89fec86a9af9c1a，开始时工作区干净；本轮未提交或推送，不进入W03.3。

## 原始证据与定位

读取D:/QQFiles/1.快速切换滤镜拍照.docx，按原生timeMs+sessionId去重。用本机既有ffmpeg抽查指定录屏00:25和04:08，两处均可见FILTER_TIMEOUT提示且取景画面存在。切镜的短暂黑屏恢复按B反馈保留为待观察项。

| timeMs | sessionId | elapsedMs / lutUploadMs |
| --- | --- | --- |
| 1797663170910 | 64fc52b8-7567-49dc-840c-73e58d56a805 | 1989 / 1988 |
| 1797663189010 | 64fc52b8-7567-49dc-840c-73e58d56a805 | 1441 / 1434 |
| 1797663221077 | 4fc5d2d5-f0be-4fc5-b75b-b9204ab4a655 | 1301 / 1300 |
| 1797663351633 | 502c64d3-188b-4a04-b883-408afde0046e | 1623 / 1622 |

四次outputReady及previewFirstFrame均true。旧lutUploadMs包住Lut3D.load、.cube读取/解析、三通道转像素、Bitmap创建/复制和GLUtils.texImage2D，因此只证明复合加载阶段几乎占满整个请求，不能证明GPU执行占用了这些时间，也不能仅凭旧数据细分CPU/驱动占比。

源码确认：冷读取和解析在GL绘帧路径执行；每行重复创建Regex并产生字符串/装箱浮点集合；旧ConcurrentHashMap的先查后算不能合并并发；只缓存浮点LUT，切回另一滤镜仍重做像素转换/Bitmap和纹理提交；原色切换会删除LUT纹理，每次新Context也需重建。强度只变且路径不变时原本就不会重载，此行为保留。

## 最小必要修改

- Lut3D：使用StringTokenizer、预分配FloatArray，避免逐行编译正则和中间浮点装箱集合；FutureTask合并同路径解析，失败移除以供重试。正式17³ LUT数值保持不变。
- PreparedLuts：单一后台CPU线程负责读取、解析、RGBA像素准备；SharedLoadCache使同资源并发请求共享同一future，完成数据复用，失败不污染缓存。仅接受正式目录中的三个LUT路径，CPU缓存按进程保留且资源集合有界。
- 首个有效预览帧后触发后台预加载，默认原色首帧无需等待三份LUT。重绑到非原色时后台取准备数据，GL继续消费输入，不在关键GL路径同步读取或解析；初始配方未采用前不报告该预览就绪。
- RGBA直接缓冲保留旧Bitmap的b/g/r索引、g行布局、clamp和四舍五入，不创建Bitmap。正式三个LUT逐元素、逐字节验证与旧算法一致。
- GL线程仅提交已准备的数据，ContextResources按当前Context缓存纹理；切回已用滤镜只重绑纹理，强度更新不重新上传。Context销毁统一删除其所有LUT/原色纹理，重建Context重新生成GL句柄并复用CPU数据。不会把旧Context句柄带到新Context。
- 保留1秒请求期限、实际绘帧+swap确认、超时回滚与快门失败保护。期限从请求开始计算，CPU准备超期也拒绝提交；没有延长超时、跳过失败或伪造成功。后台完成后检查关闭标志及请求序号；GL线程已退出也明确回调SESSION_INVALIDATED，防止等待永久悬挂。
- 快切继续使用Flutter既有串行合并/revision；已经执行的CPU共享准备不被取消以免影响其他等待者，但过期结果不能覆盖最新有效配方。原图保存、配方冻结、requestId去重、坐标/画幅/控件/回看逻辑不变。

## 无需adb的性能诊断

现有相机诊断、照片diagnosticsAtCapture及原生事件中新增filterPerformance。取景右侧原复制点按坐标按钮可复制，回看页复制对应照片JSON也保留该快照。

| 字段 | 含义 |
| --- | --- |
| resourceReadMs / parseMs / cpuPrepareMs | 冷准备时的资源读取、解析、RGBA准备时间；已完成CPU缓存命中时为0。共享尚在准备的首次加载带准备结果时间，不把它误记为完成命中。 |
| cpuWaitMs / glQueueWaitMs | 请求等待CPU结果、随后排队到GL线程的时间。 |
| glSubmitCpuMs | CPU侧纹理创建及GLES提交调用耗时，未使用GPU计时查询；不是实际GPU执行时间。 |
| firstEffectiveFrameMs / switchTotalMs | 请求至有效绘帧、事务完成的时间。 |
| cpuCacheHit / sharedLoadHit | 准备结果已完成命中 / 已有共享加载future；后者可能仍在执行。 |
| glTextureCacheHit / firstLoad | 当前Context纹理命中 / 本次请求时准备数据尚未完成。 |
| requestSequence / expired / result | processor内请求序号、完成时是否超过期限、成功或失败原因。 |

gpuExecutionMs明确为not_measured。旧lutUploadMs现只代表GL侧提交CPU开销，不能与旧版复合计时直接计算手机性能提升。失败后的回滚不覆盖该失败请求的性能数据。迟到旧会话回执保持隔离，不用其诊断覆盖新请求。

## 可验证的优化前后数据

| 对比 | 已验证结果 |
| --- | --- |
| 桌面JVM正式film解析，5次中位数 | 旧逐行Regex 3.5042ms，新解析器2.6194ms；仅本次桌面小样本，不外推手机/GPU，日志w032-r1-desktop-benchmark.log。 |
| 同LUT的32个请求 | 测试中只执行1次解析/准备，共享同一结果；旧先查后算没有此保证。 |
| 准备像素 | 进程内每个正式LUT准备一次；旧版不同路径切回仍重新转像素和创建Bitmap。 |
| 同Context纹理资源 | 测试替身验证命中不重建、清理只释放一次、清理后重新创建；真实GL命中和释放待手机核对。 |
| 正式视觉输入 | 三份LUT的float值及转换后的全部RGBA字节与旧实现完全相同；APK内原始LUT与缩略图字节校验通过。 |

没有优化后真机耗时，四次旧超时不会被描述为已在新包中消除。桌面测试不证明设备驱动上传/实际GPU执行性能。

## 文件与验收

修改：render/Lut3D.kt、render/LutPreviewProcessor.kt、render/FilterPreviewEffect.kt、camera/CameraController.kt。
新增：render/PreparedLuts.kt、render/SharedLoadCache.kt、src/test/.../render/LutPerformanceTest.kt。以上原生路径均在android/app/src/main/kotlin/com/guangji/photoguide/下（测试除外）。另新增本报告、更新HANDOFF_A.md。Flutter状态管理及42项原测试保留，无业务扩展。

| 检查 | 结果 | calibration/builds/日志 |
| --- | --- | --- |
| flutter pub get | 成功，未升级依赖 | w032-r1-pub.log |
| flutter analyze | No issues found | w032-r1-analyze.log |
| flutter test | 42/42通过 | w032-r1-test.log |
| Android原生全量 | 36/36通过，原30项保留，0失败/错误/跳过 | w032-r1-native-tests.log、w032-r1-native-summary.log |
| flutter build apk --debug | 成功 | w032-r1-build.log |
| APK资源及签名 | 正式资源字节匹配，Android Debug v2通过，同此前证书 | w032-r1-assets.log、w032-r1-signature.log |

六项新增测试覆盖旧/新解析与全部像素一致、共享加载、失败重试、Context资源生命周期、坏LUT拒绝及桌面对比；既有快切、超时拒拍、迟到回执、作品配方一致性回归全部保留。Context测试使用句柄替身，不冒充真实GPU测试。

新APK：D:/ai-camera-mvp-backend/client/calibration/builds/w032-r1-debug.apk。
SHA-256：7108CCA0E073812F4F0B78A8C97BE714C3449525EB934869ACE4E919215EDD49。
包名com.guangji.photoguide，0.1.0(1)，compile/target36/min24。此前w031-r1、w031-r2、w032三个APK哈希保持不变。
独立JDK17.0.21.1+2来自Adoptium官方索引，压缩包在D:/Downloads/Codex且SHA-256匹配官方索引，安装D:/DevTools/Java/jdk-17.0.21.1+2。Flutter已指向此目录，本次不访问或改动旧项目。Flutter、Android SDK、Pub/Gradle缓存继续使用原D盘目录；Gradle已有弃用提示保留。

## B真机步骤与剩余风险

请用w032-r1-debug.apk覆盖安装荣耀X50i+ / Android14。冷启动后尽快选胶片/CCD/拍立得，各调37%/82%/25%；再反复切回同一滤镜、快切四项后立即拍照，重复回看返回、前后摄及横竖屏/三画幅重绑。核对最后选择/强度与逐张JSON一致、失败时不误拍、无持续黑屏、0/100%和原色正常。先测试冷启动首选，再测试暖缓存与切镜后首次选择，分别复制诊断，比较cpuCacheHit/sharedLoadHit/glTextureCacheHit及各阶段耗时。切镜重建Context后首次GL缓存未命中属预期，CPU缓存应仍可复用；同Context重复选择应命中纹理或沿用当前纹理。若再出现超时，保留提示并立即复制诊断和录屏，不先重启；记录冷/暖状态及操作顺序。另确认颜色风格未变及长时间反复操作无资源增长。手机驱动提交、实际GPU时间、重建及低内存行为仍待验证，不能以桌面测试作为通过。停在W03.2-R1。
