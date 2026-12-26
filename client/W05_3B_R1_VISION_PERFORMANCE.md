# W05.3-B-R1 视觉结果过期排查

## 设备证据

荣耀 X50i+，Android 14 / MagicOS 8.0。Word 回执中的第一组是普通相机诊断，第二组是稳定模式视觉诊断。模型 ready，1 人、17 点。最近推理 112 ms，近窗均值 363.25 ms、2.5738 Hz，首次推理 694 ms，首次原生接收到发送 750 ms。33,048 ms 会话内 141 次成功，126 次有人、15 次无人、0 次部分识别和推理失败。到达过期 23 次（16.31%），定时清除 42 次。页面累计成功 511 次，到达过期 92 次（18.00%）、定时清除 161 次。定时清除不是丢帧或推理失败。

根据 B 的录屏观察，00:35–00:50 和 02:40–02:46 人物仍在画面时出现过期及图层消失，03:32 离场显示无人，03:35 重入恢复。录屏观察采用 B 的回执。Word 原件及私人素材未纳入工程。

## 已确认的缺口

- CameraX 从 KEEP_ONLY_LATEST 把分析帧交给单线程分析器。150 ms 限流后在分析线程转换 YUV、裁切并转正，finally 关闭 ImageProxy。完成的 Bitmap 进入单个可替换 pending 槽，旧 Bitmap 在替换时回收。主线程启动异步 ML Kit 任务，每会话最多一项进行中。主线程回调转换关键点、发布事件并释放在途 Bitmap，停止后迟到回调走清理路径。
- 原先没有启动前帧龄检查。在途任务或主线程延迟后，已经满 450 ms 的 pending 仍可能进入昂贵推理。R1 在提交任务前丢弃并释放这种输入，之后的最新新鲜帧仍可进入。阈值只排除当时已失效的输入，未预测下一次推理时间。持续慢于有效期的推理仍可能产生过期输出。
- 原先先裁切生成 Bitmap，再用旋转生成第二张。R1 合并裁切和旋转，保留 YUV 全帧转换及现有分辨率。真机 GC、GL 竞争、设备热态、冷初始化与 ML Kit 内部耗时占比仍待测。旧平均推理 363.25 ms 不能归因于单一阶段。
- Dart 解析在 UI isolate，单调时钟只用于本地已测等待和计时器。450 ms 预算扣 Android 接收至发送及 Dart 已知握手等待各一次。新结果替换时取消旧计时器，明确无人清除骨骼。没有证据指向重复扣时或计时器误清新结果。
- EMA 保持 360 ms gap 和原参数。2.5738 Hz 的平均接收间隔约 389 ms，但原生帧间隔与 Flutter 接收间隔并不等价。增加 resetCounts 诊断，区分 expired、sampleGap、noPerson、几何/会话、位移、尺度及失效点等原因。它统计显示层重置，独立于会话推理计数。

## 分段字段

| 字段 | 时间或计数口径 |
| --- | --- |
| preprocessMs | Android elapsedRealtime，分析链收到帧至 Bitmap 就绪，含几何准备 |
| pendingWaitMs | Bitmap 就绪至准备提交推理，含主线程等待 |
| ageAtInferenceStartMs | 上述两项的累计值 |
| inferenceMs | 保留旧定义，从准备提交到完成回调取时，含 InputImage 准备和派发，并非纯模型耗时 |
| callbackDispatchMs | ML Kit 完成监听器的执行器被调用至主线程开始运行，包含在 inferenceMs 内 |
| nativeReceiveToEmitMs | Android 同时基从接收至发出，含完成回调中的结果转换 |
| ageAtFlutterValidationMs | 原生接收到发送时长加 Flutter 已知本地握手等待，未知的通道传输时间未计入 |
| pendingReplacedCount、droppedBeforeInferenceCount、droppedStaleGeometryCount | 原生运行时累计，替换、提交前过期和几何失效分别计数 |

附加字段只在可测的原生成功结果上提供。原有 v1 必填字段与时间语义保持。Flutter 复制时计算最近最多 40 个当前会话成功结果的 nativeReceiveToEmitMs 最近秩 P50、P90、P95 和最大值。没有样本时报告未知。面板复制提示明确为「复制AI视觉诊断」，普通点按校准和拍摄元数据仍使用原入口。

## 电脑验证

依赖获取成功，静态分析无问题，Flutter 169/169，原生 74/74（零失败、零跳过）。Flutter 状态及稳定专项重复两次，均为 13/13。原生帧龄专项和全量均通过，用例覆盖 150 ms 输入间隔下的 60、150、300、450、700 ms 及恢复。Dart 可控时钟校验原始时间、旧结果保护和百分位。真实 Bitmap 回收、CameraX 与 ML Kit 回调竞态及热态收益仍需设备观察，JVM 测试验证的是准入规则。构建及验证日志为 calibration/builds/w053-b-r1-*.log。

APK 为 calibration/builds/w053-b-r1-debug.apk，257,572,060 字节，com.guangji.photoguide 0.1.0（versionCode 1）。v2 签名与上一版证书一致，两份 TFLite 与官方 AAR 一致，正式 LUT 和缩略图检查通过。SHA-256 为 BD5A490EC5118D6238E4000DD5CBE812DACB7C03523EB8879F1D309969D12D17。旧包摘要一致。
