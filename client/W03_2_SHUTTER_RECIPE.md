# W03.2 快门配方快照与一致性验证

基线：codex/a-w023-calibration，b7d223b1b109870e41f7d2f2e332e64b076f53d2，开始时工作区干净。保留R1/R2全部修复，本次不提交或推送，不进入W03.3。

## R2真机回执

已读取D:/QQFiles/胶片37.docx，并用本机既有ffmpeg抽查指定录屏的5/30/60秒画面（切镜等待、横屏取景及控件遮挡、照片分析页）。完整运行结论依据B的明确反馈：荣耀X50i+、Android14，反复拍照/回看/返回无持续黑屏和卡死，快速操作无明显卡顿，切镜/旋转/分析返回预览可恢复。
film=0.37442129850387573、ccd=0.8228013515472412，两张的Flutter快门快照和原生保存配方一致，filterAppliedToPreview=true、filterAppliedToCapture=false。横屏控件遮挡、切镜恢复速度、滤镜偶发超时仍为待优化事项，不视为已消除。

## 已有实现，继续复用

R1/R2已有150ms防抖、flush、串行原生调用和revision隔离、GL实际绘帧确认、独立requestId、快照深复制、原生按请求固定FilterRecipe/应用序号、WorkStore去重及持久化、配方一致性校验、原片回看JSON、会话重绑后完整强度恢复。FilterRecipe为val字段的数据对象；CameraBridge在快门入口按requestId固定配方，不在JPEG完成时读取变化中的全局选择。没有重复开发这些机制。

## 本次实际补缺

- filter_controller.dart：记录最新请求意图。刚选CCD尚未回执时调82%，现在明确属于CCD，不再从旧accepted配方构造强度请求。界面选中仍只按原生有效确认更新。
- 新增shutterRecipe()：等待所有待提交操作，最新应用失败/超时/未就绪时明确阻止此次快门，不悄悄按旧配方拍摄。重选有效滤镜或原色后可重试。
- capture_request.dart：快门快照递归不可修改，保留JSON深复制；camera_preview_page.dart消费确认配方，移除后续覆盖快照的写入。
- LutPreviewProcessor.kt：有有效输入纹理/输出Surface时立即绘制待确认配方，不单等下一次相机输入回调。仍以真实绘制及swap确认；保持1秒期限。LUT加载后、绘制前再次检查期限，超期先恢复旧配方，避免将过期配方绘制后才回滚。
- 超时原因新增elapsedMs、lutUploadMs、outputReady、lastFrameAgeMs，保留失败回执及原有恢复语义。没有延长期限或忽略错误。

## FILTER_TIMEOUT去重分析

原生事件按(timeMs,sessionId,code,reason)合并重复历史；Flutter事件的details.sessionId/错误与对应时间关联，不将跨层副本计为新故障。两次独立故障：

| 原生timeMs | sessionId | 失败前有效配方 | 随后同session成功 |
| --- | --- | --- | --- |
| 1797661360524 | e016db6e-b072-4287-8b97-33750bca03cc | original=0 | +1368ms，film≈0.65 |
| 1797661383800 | d1ccc64f-1002-4f20-8527-de67d0f2d3cf | film≈0.36875 | +2609ms，ccd≈0.60 |

两次均已记录previewFirstFrame=true，不是“尚未有首帧”的直接证据。R2已有资源校验/LUT解析缓存，强度修改不会按路径重复加载同一LUT。旧请求采用串行和代次保护；本轮没有发现这两份作品被旧回执或旧配方覆盖。
源码存在“只等待下一个输入回调确认”的额外等待路径，本轮针对性修复。旧诊断没有LUT上传耗时/帧龄，无法断言两次均由首次LUT加载、Surface重绑或设备调度中的哪一项导致；新增计时留待B实测，不宣称超时已彻底消除。原始抽取和去重结果见calibration/builds/w032-{feedback,timeout-analysis}.log。

## 验证

新增test/shutter_recipe_test.dart共11项：胶片37→CCD82立即拍；拍立得25%防抖内快门；四滤镜快速切回胶片；原色/0/100边界；三种失败拒拍；在途旧回执不能改最终快门；CCD82/film37两张持久记录独立、重复回调去重。原有回看/切镜/旋转、JSON复制和恢复测试完整保留。
旧回执与新选择的保护由串行提交和revision实现，原生写入不并发，测试验证迟到的旧确认不能把最终快门改回旧选择，不人为制造不存在的并发原生写入协议。

| 命令 | 实测结果 | calibration/builds/日志 |
| --- | --- | --- |
| flutter pub get | 成功，未升级依赖 | w032-pub.log |
| flutter test | 42/42通过（原31项保留） | w032-test.log |
| flutter analyze | No issues found | w032-analyze.log |
| :app:testDebugUnitTest | 30/30通过，0失败/错误/跳过 | w032-native-tests.log |
| flutter build apk --debug | 成功 | w032-build.log |
| apksigner verify | 通过，Android Debug v2，与R1/R2同证书 | w032-signature.log |

APK：D:/ai-camera-mvp-backend/client/calibration/builds/w032-debug.apk。包名com.guangji.photoguide，0.1.0(1)，compile/target36/min24。R1、R2包保留。哈希见w032-apk-sha256.log。使用既有D盘Flutter、Android SDK、JDK17、Pub及Gradle缓存；Gradle已有弃用提示仍存在。
修改文件：lib/camera/{filter_controller,capture_request,camera_preview_page}.dart；android/app/src/main/kotlin/com/guangji/photoguide/render/LutPreviewProcessor.kt；test/shutter_recipe_test.dart；HANDOFF_A.md、W03_1_R2_STABILITY.md及本报告。原片保存规则不变，不增加滤镜成片导出、相册或大模型API。

## 给B的验收消息

请用w032-debug.apk覆盖安装，荣耀X50i+ / Android14测以下组合：①胶片37→CCD82立即拍；②拍立得70调25后150ms内拍；③胶片→CCD→拍立得→胶片立即拍；④CCD82和胶片37各一张，强停重启后回看复制两张JSON；⑤回看、切镜、横竖屏和照片分析返回后继续拍；⑥原色、0%、100%。核对快门captureContext.filterRecipe、原生filterRecipe/recipeId/strength、requestId及回看JSON逐张一致。最新滤镜失败时本次应提示并不新增作品，重选成功后再拍。仍只保存原片，filterAppliedToCapture=false。若再遇FILTER_TIMEOUT，复制右侧相机诊断及对应照片JSON并附操作录屏；本版保留超时反馈且新增耗时/帧龄信息。请关注横屏遮挡、切镜速度和超时频率，均仍为待优化，不据电脑测试标记真机通过。停在W03.2。
