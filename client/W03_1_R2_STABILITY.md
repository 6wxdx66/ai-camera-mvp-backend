# W03.1-R2 实时滤镜稳定性与黑屏修复

电脑端完成，等待荣耀 X50i+ / Android 14 复测。只处理 R1 暴露的预览恢复、滤镜确认和配方记录问题，不进入 W03.2，不增加滤镜成片导出。开发基线为 A 分支 codex/a-w023-calibration 的 c6425bff208a97720742d1023a459b1b073f82f8；开始时工作区干净。本轮未提交、未推送。

## 真机证据与结论边界

读取 D:/QQFiles/胶片.docx 的两份完整 JSON。视频理解服务读取未返回，改用本机已有 ffmpeg.exe 解码用户给出的本地 MP4，没有下载或安装工具。关键帧保存在被忽略的 build/r2-evidence/ffmpeg-video-*.jpg；早先 Windows 播放器抽帧未能可靠定位时间，不作为时间证据。

| 录屏时间 | 实际检查的画面 |
| --- | --- |
| 00:05 | 原色选中，显示“滤镜未应用，已保留原生有效状态”。 |
| 01:30 | 原图回看，能看见原图。 |
| 01:32 | 返回过渡，CCD 选中，强度 60%。 |
| 01:34 | 取景黑屏，CCD 仍选中，显示正在应用。 |
| 01:48 | 取景仍黑屏，原色选中，UI 可见。 |
| 01:50 | 切镜后画面恢复，胶片 65%。 |

JSON 中胶片请求 r_662f440883b43_00ddae155a54bd9e977b8595 的原生/Flutter 配方均为 film≈0.65，预览应用为 true。B 标“ccd”的 r_662f4454f0bdb_47a26b2d43c0d8ed68594e82，两侧配方却都为 original=0，预览应用为 false；两份 requestId/sessionId 不同。现有证据未证明复制串图，也未证明用户当次 CCD 选择已成功确认。R1 缺少细分错误码和 GL 首帧信息，不能把本次黑屏或该原色样本唯一归因于某一条竞态。

## 源码确认的问题与修复

1. 旧 PlatformView.dispose 无条件 attachPreview(null)，可能清空新 PreviewView。改为按实例解除；Flutter 返回二级页面时使用新的视图代次，迟到回调不能启动旧视图。
2. R1 stop 立即返回，GL 线程仍异步释放。现在 stop 等待 GL 清理完成再回调；开始、恢复、停止均有会话代次校验。恢复过程中若又发生停止或换视图，旧恢复不能重新启动相机。
3. R1 在输出 Surface 未到时直接返回，未消费输入 SurfaceTexture，存在堵住 CameraX 输入缓冲的路径。现在无输出时也在 pbuffer context 消费输入，输出到位后尝试绘制；timestamp<=0 的纹理不算有效相机帧。
4. R1 绑定成功就报告就绪，没有确认有效输出。现在 start 等待 PreviewView STREAMING；使用 effect 时还要求一次真实输入的 GL 绘制和 eglSwapBuffers 成功。Flutter 也明确要求 previewFirstFrame=true，确认前快门与相机控件保持等待。
5. 首帧缺失/GL 停帧采用约3秒阈值、1秒检查；流状态变为非 STREAMING 也可触发检测。最多一次保留配方重绑，再一次原色回退，之后显示终止错误和重试入口。真实 GL 失败直接进入原色回退，不重复初始化坏管线；无无限重启、无固定延时冒充就绪。
6. EGL/window Surface 先解除当前绑定和销毁，再归还 CameraX 输出；每个 GL 线程释放自己的 context，默认 EGLDisplay 使用共享租用计数，避免旧 processor 终止仍被新 processor 使用的 display。关闭幂等，清理完成后退出 GL 线程。
7. R1 GL 初始化等待和 updateRecipe 的 CountDownLatch 等待发生在调用方，可能阻塞 Android 主线程；输出尚未创建时还会直接应用失败。现改为 GL 线程异步初始化/应用，配方在实际绘帧后才确认。保留约1秒事务期限并区分超时/未就绪，不靠增加超时解决问题。
8. 正式资源校验移到资源工作线程，并缓存不可变 APK 资源的校验结果；解析后的 LUT 也缓存复用，减少首次重复校验及切回同一滤镜的开销。
9. R1 重启时 select(selectedId) 会重置自定义强度，已改为恢复原生确认过的完整配方。能力表更新不再取消仍有效的强度草稿；flush 循环等待期间新产生的草稿也会提交，防止快门越过最后一次调节。
10. 离页先禁用控件、flush 最后一次强度、等待 native stop 完成，再移除 AndroidView、打开二级页面。回看/分析返回重新检查权限、创建视图和启动；正常保留镜头、画幅、滤镜及强度。拍摄期间禁用滤镜选择与滑杆。
11. 快门在 flush 后固定配方。WorkStore 对比快门确认配方与原生回调（ID/version/强度，容差0.00001），不一致不新增误导记录。仍按 requestId 保存原片和真实配方，filterAppliedToCapture=false、renderedPath=null。

上述为源码已确认的缺口及已实现修复。它们能解释录屏同类症状，但具体设备的 Surface/EGL 触发顺序、是否彻底消除黑屏及长期资源表现仍需 B 的 R2 日志和录屏确认。

## 失败分类与无需 adb 的诊断

- FILTER_NOT_READY：资源缺失、缩略图缺失或 SHA-256 不符；UNKNOWN_FILTER / INVALID_STRENGTH：请求参数问题。
- PIPELINE_NOT_READY：会话或输出尚未就绪；FILTER_TIMEOUT：事务期限内未输出确认帧；FILTER_BUSY：原生仍有待确认配方。
- GL_INIT_FAILED / GL_RUNTIME_FAILED / GL_UNAVAILABLE / GL_ROLLBACK_FAILED / LUT_LOAD_FAILED：GL 或 LUT 处理问题；SESSION_INVALIDATED：会话在异步操作期间已变化。
- PREVIEW_BOUND、PREVIEW_FIRST_FRAME、PREVIEW_FIRST_FRAME_TIMEOUT、PREVIEW_STALLED、恢复动作及最终失败记录在有上限的原生诊断中。失败回执含 lastValid、preservedLastValid、sessionId、applySequence、具体原因；界面不把旧会话回执作为新确认。
- debug 取景页原有右侧“复制点按坐标”按钮，同时复制 cameraDiagnostics、Flutter 配方事件、错误和点按记录；即使没有成功照片也能复制。原生事件最多48条，Flutter事件最多32条，不增加常驻调试面板。
- debug 原图回看页新增实际滤镜中文名、实际百分比、requestId短标识、预览是否应用和“当前显示：原片”。复制按钮继续输出当前作品的原始 metadata，新增 diagnosticsAtCapture 和 flutterFilterEventsAtCapture 都固定在该照片拍摄时，不以当前全局状态替换旧照片数据。

## 修改文件（相对 client）

| 文件 | 内容 |
| --- | --- |
| lib/camera/camera_preview_page.dart | 视图/操作代次、首帧确认、离页顺序、恢复事件、拍照快照与诊断复制。 |
| lib/camera/filter_controller.dart | 完整配方恢复、保留草稿、flush等待全部待处理操作、失败诊断。 |
| lib/camera/filter_panel.dart | 拍摄及重绑期间禁用选择/强度交互。 |
| lib/native/camera_bridge.dart | debug诊断查询。 |
| lib/works/work_store.dart | 原生与快门配方一致性校验。 |
| lib/works/work_review_page.dart | debug实际配方、预览应用和原片身份说明。 |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraBridge.kt | 异步资源检查、stop完成回执、错误分类、序号/诊断快照。 |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraController.kt | 首帧就绪、有限恢复、会话取消、异步滤镜确认、生命周期诊断。 |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/CameraPreviewView.kt | 按当前实例解除平台视图。 |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/PreviewFrameGate.kt | 同代次实际流/GL首帧门控、预览实例身份。 |
| android/app/src/main/kotlin/com/guangji/photoguide/camera/PreviewRecoveryBudget.kt | 同配方重绑/原色回退的明确次数限制。 |
| android/app/src/main/kotlin/com/guangji/photoguide/render/FilterPreviewEffect.kt | 异步配方、首帧及关闭完成接口。 |
| android/app/src/main/kotlin/com/guangji/photoguide/render/LutPreviewProcessor.kt | 输入消费、有效帧、异步事务、GL清理与display共享计数。 |
| android/app/src/main/kotlin/com/guangji/photoguide/render/FilterCatalog.kt | APK资源校验缓存。 |
| android/app/src/main/kotlin/com/guangji/photoguide/render/Lut3D.kt | 解析缓存。 |
| test/camera_preview_page_test.dart | 首帧前禁用/重试、两次拍照回看返回、不同配方JSON、非默认强度、分析返回、旧事件隔离。 |
| test/filter_controller_test.dart | 草稿不丢、完整配方恢复、flush在途草稿、未就绪后重试。 |
| test/work_store_test.dart | 配方不一致不入库。 |
| android/app/src/test/kotlin/com/guangji/photoguide/camera/PreviewRecoveryTest.kt | 8项首帧、有限恢复、旧会话和旧视图测试。 |

另更新 HANDOFF_A.md、W03_1_FILTERS.md、W03_1_FILTER_NATIVE.md 和本报告。保留构图评分修正、R1的所有测试和正式资源；未修改现有方向/裁切/坐标公式、生产评分算法、依赖和锁文件。

## 电脑验收

| 命令/检查 | 实际结果 | calibration/builds/日志 |
| --- | --- | --- |
| flutter pub get | 成功；仅提示19个包有受当前约束限制的新版本，未升级 | w031-r2-pub.log |
| flutter test | 31/31通过，保留原25项覆盖 | w031-r2-test.log |
| flutter analyze | No issues found | w031-r2-analyze.log |
| :app:testDebugUnitTest | 30/30通过，0失败/错误/跳过，保留原22项 | w031-r2-native-tests.log、w031-r2-native-summary.log |
| flutter build apk --debug | 成功 | w031-r2-build.log |
| APK资源 | 三个17³ LUT和三个正式缩略图全部逐字节匹配 | w031-r2-assets.log |
| APK签名 | apksigner退出0，Android Debug，v2=true，与R1同一证书 | w031-r2-signature.log |
| APK包信息 | com.guangji.photoguide，0.1.0(1)，compile/target36，min24 | w031-r2-package.log |

五项命令退出码均0（w031-r2-results.log）。继续使用现有D盘Flutter/SDK/JDK17/Pub/Gradle缓存。Gradle已有的弃用特性提示仍存在，不影响本次成功构建。测试覆盖状态机和模拟桥接，不等于设备 GPU/相机测试。

新包：calibration/builds/w031-r2-debug.apk。
SHA-256：41ADD492CB4BD77C0853EC0B63C45DC17A6D4C396F26E4B2E84D27853709D722。
证书SHA-256：2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1。
R1包 calibration/builds/w031-r1-debug.apk 完整保留，SHA-256仍为7E9F0D331CC0F216ED4C3A5D5F76D5BCA0B1F8CD035293E06EDEE91728EAE500。APK、日志和build/r2-evidence均受已有.gitignore排除。

## 可直接发送给 B

请覆盖安装 A 发来的 w031-r2-debug.apk，继续用荣耀X50i+ / Android14，保留原作品。先选胶片，把强度调到37%，拍照→缩略图原图回看→返回→继续拍，连续往返至少5次，不手动切镜救预览；核对每次自动恢复及37%保留。再测CCD82%、拍立得及原色，快切滤镜后立即拍照、拖强度后立即拍照或打开照片分析再返回；核对每张回看页的实际滤镜/强度/短requestId/预览生效状态。回看仍为原片，filterAppliedToCapture=false属于预期。另测切镜、三画幅、横竖屏、闪光/曝光/变焦/点按对焦，确认无黑屏且滤镜强度保留。若等待、失败或原色回退，先点取景右侧原“复制点按坐标”按钮取诊断JSON，不要先切镜；有照片时也复制该照片的完整JSON。请一并回传操作步骤、连续录屏、失败时诊断及相应两张照片JSON。A已通过31项Flutter/30项原生测试，但实际GL画面、长期Surface/线程资源和故障回退均待本轮真机确认；W02坐标精度与前摄六组校准不因此提前验收。

## W03.1-R2真机回执与W03.2（2026-12-19）
已读胶片37.docx及抽查所给录屏。B在荣耀X50i+ / Android14确认反复拍照/回看/返回无持续黑屏卡死、快速操作无明显卡顿、切镜/旋转/照片分析返回可恢复。film=0.37442129850387573，ccd=0.8228013515472412；快门与保存配方一致，预览true、成片false。历史诊断按时间/session去重仅两次FILTER_TIMEOUT，之后同session分别1368ms、2609ms成功。横屏遮挡、切镜恢复速度、偶发超时继续待优化。
W03.2复用已有去重/快照/原生确认/持久化链路；修复待确认滤镜的强度归属，失败后阻止快门，快照递归不可修改；GL复用有效纹理立即绘制、过期先回滚，增加上传耗时/帧龄诊断，没有延长超时。Flutter42/42、原生30/30通过，analyze无问题，pub get和debug构建成功、v2签名通过。新包calibration/builds/w032-debug.apk，R1/R2保留。完整文件清单、两次超时分析及B复测消息见W03_2_SHUTTER_RECIPE.md。未提交或推送，停在W03.2，不进入W03.3。
