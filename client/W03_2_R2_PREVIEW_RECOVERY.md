# W03.2-R2 相机生命周期、布局就绪与滤镜恢复

基线：codex/a-w023-calibration，f7333acc67b4d5762c7ef83eafc6cc7fe6073819；开始时工作区干净。保留R1全部性能优化，不提交/推送，不进入W03.3。

## 真机资料核对

已读D:/QQFiles/1..docx，并用本机现有ffmpeg检查所给录屏01:54、02:00、02:10关键帧（build/w032-r2-evidence/，受忽略规则保护）。01:54确有PREVIEW_LAYOUT_NOT_READY启动错误；02:00已恢复实时原色画面并提示降级，02:10正式滤镜仍未就绪。不能把这三者未经验证视为同一根因。
可读JSON按timeMs/sessionId/code去重：非原色成功应用68次，CPU缓存命中68次，GL纹理命中57次，成功switchTotalMs为2.659615～76.284077；未发现FILTER_TIMEOUT。另有一次PREVIEW_STALLED、recovery=REBIND。CCD82%、拍立得25%的配方正确，沿用B验收结论。不能由该次STALLED记录直接证明是后台暂停，也不能由成功记录证明GPU耗时。

## 已确认的源码缺口

1. AndroidView创建回调只说明平台视图已创建，不保证PreviewView已attach和具有正尺寸；原生原先直接用0尺寸判失败，未做布局等待。
2. Flutter先前仅在权限未授权的resumed状态检查权限，已授权的inactive/pause没有配套暂停/恢复链；原生停帧监控也可能在页面生命周期转换时继续执行。实际那次STALLED的触发原因仍待设备新日志确认。
3. effectsDisabled在安全降级后保留到Controller实例销毁；普通新会话不复位，因此查询能力仍只返回原色。此源码行为能解释需要杀App才恢复的现象，但原录屏未提供触发首次GL失败的具体堆栈，不能认定布局错误必然导致GL异常。

## 实际修复

- CameraController.startAttempt等待OnAttachStateChangeListener和OnLayoutChangeListener，要求attach且宽高均大于0；3秒有界超时只用于失败判定，不以固定延时冒充布局就绪。Provider就绪后、真正绑定前再次检查尺寸。停止、销毁、后台会移除监听及超时任务，旧generation不能完成新等待。
- 合并相同配置的并发启动回调；已真实就绪且配置相同则复用会话，不重复绑定。配置不同的并发启动明确拒绝。保留旧视图身份解除、GL关闭完成和所有旧会话代次保护。
- Flutter将inactive/paused/hidden的停止串行化；resumed等待停止完成再校验权限/启动。native生命周期onStop停止会话，watchdog不在非STARTED状态触发恢复。正常后台不作为GL资源永久损坏处理。
- 新的显式会话重置临时effectsDisabled，再进行原有有次数限制的GL尝试；内部自动回退仍沿用原budget，不无限重启。正式恢复仍需真实绘帧、首帧及能力查询确认。
- 降级时保存已确认的完整滤镜/强度。恢复失败仍可原色拍摄，并显示临时“重试实时滤镜”入口；用户重试新会话，成功后复核能力并提交保存配方，再由原生确认。未就绪条目保持禁用，恢复成功清理降级入口。
- 布局等待超时显示可理解的重试提示，不把PREVIEW_LAYOUT底层异常原样展示。没有改正式风格或重构布局；重试入口只在降级时出现。

R1的后台CPU准备、解析/像素/纹理缓存、Context隔离、1秒滤镜期限、回滚、实际swap确认、快门冻结和requestId去重均未更改。

## 诊断

原有无需adb复制入口增加Flutter应用生命周期、后台标志、视图创建标志和generation。原生诊断增加lifecycle、viewAttached、实际viewWidth/viewHeight；记录PREVIEW_LAYOUT_WAIT/READY、GL_RETRY_ENABLED及首帧elapsedMs。原有sessionId、generation、绑定镜头/画幅、STALLED原因、恢复动作、effectsDisabled和分段性能诊断继续保留。页面创建标志不冒充Android实际attach，二者分开记录。

## 修改文件

- android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt：布局等待/取消、启动合并、生命周期监控、GL重试及诊断。
- 同目录PreviewLayoutPolicy.kt（新增）：正尺寸/attach门控和可取消代次状态。
- lib/camera/camera_preview_page.dart：前后台串行停止/恢复、保存配方、能力恢复及临时重试入口。
- lib/camera/filter_controller.dart：按真实能力恢复指定完整配方。
- test/camera_preview_page_test.dart：后台取消启动、迟到回执、连续快速往返、持续降级可拍及显式恢复能力。
- test/filter_controller_test.dart：能力撤销后完整强度恢复。
- android/app/src/test/kotlin/com/guangji/photoguide/camera/PreviewLayoutPolicyTest.kt（新增）：5项未attach/零尺寸/取消/旧代次门控测试。
- 本报告及HANDOFF_A.md。

## 电脑验收与交付

flutter pub get成功；flutter analyze无问题；Flutter45项及原生41项全量测试通过，原有42/36项覆盖保留，无跳过或降低断言；debug构建成功。原生布局测试验证门控/取消策略，平台回调与GPU实机行为仍待B，不将JVM测试视为设备验证。
测试过程中修复了异步平台替身的expect调度，使用expectSync保持相同断言；连续恢复测试等待真实异步取消完成，没有在生产代码增加等待延时。
日志：calibration/builds/w032-r2-{pub,analyze,test,native-tests,native-summary,build,signature,assets,apk-sha256}.log。
APK：D:/ai-camera-mvp-backend/client/calibration/builds/w032-r2-debug.apk。Android Debug v2签名通过，与此前同证书；正式LUT及缩略图字节检查通过。包名/版本/SDK配置未改。此前安装包均保留，R1哈希不变。使用现有D盘Flutter、Android SDK、独立JDK17、Pub和Gradle缓存；没有操作旧项目。

## B真机复测

覆盖安装w032-r2-debug.apk，荣耀X50i+ / Android14：冷启动、首次快速切镜/旋转/画幅，确认不立即出现底层布局异常；后台/前台连续往返、锁屏返回、回看/分析返回各多次，确认自动恢复、无重复绑定或持续黑屏。选择CCD82%或拍立得25%后重复上述操作，核对实际确认状态和逐张JSON。
若降级为原色，确认快门仍可拍、正式滤镜不会假启用；点“重试实时滤镜”，观察是否恢复能力并保留原强度，无需杀App。持续真实GL故障下应保持原色及重试入口，不自动无限重启；故障注入需B原生测试环境，不能以正常设备没遇到故障当作故障路径通过。
遇问题先复制右侧相机诊断及对应照片JSON，附录屏、操作时间，检查应用lifecycle、viewAttached/尺寸、session/generation、首帧elapsed、降级及重试记录。重点判断那次STALLED是否由正常后台引起、布局是否曾归零、真实GL失败原因。本机不能证明荣耀上布局/Surface竞争已经消除，均待本轮回执。继续观察CPU/GL缓存命中和切换耗时，不破坏R1已验收性能。停在W03.2-R2。

## 后续真机回执（W03.3 开始时补记）

资料：D:/QQFiles/新建文稿.docx，及483b52715898d968f0667518c92d2442.mp4。荣耀X50i+/Android14，B确认前后台恢复、自定义强度恢复、切镜/旋转/画幅、回看和分析返回继续拍摄主流程通过；胶片36.55%、CCD82.14%，快门与原生配方一致。可读诊断未见FILTER_TIMEOUT、PREVIEW_LAYOUT_NOT_READY、PREVIEW_STALLED。

仍观察：SESSION_INVALIDATED一条，reason=session changed during resource verification、sessionId=null、applySequence=7，符合旧验证请求被会话变化取消的语义，尚缺完整配对证据；不认定为新故障或据此扩大重构。部分首帧恢复1～1.6秒，持续GL故障和手动重试未实际触发；横屏布局后续处理。上述待验项不自动改为通过。新阶段功能及验收见W03_3_FILTER_EXPORT.md。
