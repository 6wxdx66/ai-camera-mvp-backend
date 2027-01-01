# W06.1 第四阶段 B · RAW 人体高度代理量与 Debug 标定诊断

基线为 `codex/a-w023-calibration` / `a7d58b50bee0e58931b5f971a4312d5bbd13956c`，起始工作区和暂存区干净。A 为全点跨度诊断参照，B 为同帧脸踝极值对照，C 为优先标定候选。坐标、公式和前期真实快照的证据范围见 [W06.1 第四阶段 A 测量研究](W06_1A_DISTANCE_MEASUREMENT_STUDY.md)。

## 数据链路与隔离

`VisionSessionController` 原样校验事件顺序、会话、几何、新鲜度和模型状态。仅在挂有现有 Debug `VisionTimeline` 的路径采集。接受帧时，W05 的 `PoseValidityEvaluator` 在同一次点筛选和坐标投影中，额外取出已通过筛选点的预览 y。过滤沿用现有点名、原生 `valid`、可选业务置信度、有限性、分析范围及可见预览范围。Debug 原生概率继续由 W06.0 记录器处理。

共享投影使用原生预览物理像素，DPR 取 1，矩阵、镜像及有效取景矩形沿用现有 mapper。所有上下端点和 `visiblePx` 同域，用 `(lowerY - upperY) / visible.height` 得到无单位占比。第四阶段 A 合成矩阵及等效逻辑坐标仍在测试中与本阶段生产提取结果逐项对照。

| 字段 | 公式 | 数学缺失示例 |
| --- | --- | --- |
| `a` | 可用点最小 y 到最大 y | 少于两点，跨度非正 |
| `b` | 最高可用脸点到较低可用脚踝 | 无脸点、任一脚踝缺失、端点倒置 |
| `c` | 可用脸点中位数到双踝均值 | 同 B。偶数脸点用中间两项平均 |

每种代理量有独立 `ratio` 和缺失原因。没有跨帧平滑、猜测端点或比值裁剪。每条记录并列展示 W05 单帧状态与理由、W05 跨帧全身候选、W06.0 全身假设准入及原因和正式开关。有数学比值的帧仍可能未确认、被拦截或等待恢复。距离诊断无需也不调用真实距离决策，正式相机入口仍无建议，`formalEnabled = false`，W06.0-3 规则、时间窗和恢复不变。

## 记录、轮次与导出

`VisionTimeline` 持有独立的 300 条 FIFO 环形记录。在已接受、仍新鲜的成功结果完成同帧资格及恢复处理后采样一次。重复、乱序、过期到达及失败事件不进入历史。新鲜无人结果记为缺失，当前不再有旧人物数值。过期、切镜、新几何、停止及后台原路径清除当前值，保留本轮历史。读当前值也检查既有 deadline，避免计时回调尚未执行时读到过期值。轮次重置立即清空历史与当前，前一轮收到但仍在等待会话确认的帧不补记到新轮次。

顶层新增 `distanceMeasurement`，版本独立为 1。摘要、剪贴板完整诊断及面板不遍历距离历史，只有「导出AI诊断文件」附加 `records`。原有 `buildStage`、`guidanceEvidence`、`guidanceAdmission` 及普通、关键时间线合同保持原样。

- 区块包含 `round`、`capacity`、`recordCount`、`overwrittenCount`、`observedCount`、任一公式有值的 `measurementCount`、三项均无值的 `missingCount`、C 有值的 `cMeasurementCount`、首末有效 T+ 和 `current`。覆盖后统计仍累计到本轮结束。没有当前帧时 `current` 为 null。
- 每条用 `round / sessionAlias / geometryId / frameId` 关联其他诊断。 `tMs` 使用与普通、关键时间线同一个 Dart 单调时钟，表示本轮收到该帧的时刻。`nativeReceivedAtMs` 是 Android `elapsedRealtime`，只供同域关联，两个时钟不能直接相减。缓冲内记录还包含镜头、画幅、可用时的相机诊断倍率、局部有效区域偏移和尺寸、点数、脸点数、双踝状态与必要纵向标量。
- 区块只保留标量和理由码，未复制整套点位轨迹、图像、文件路径或真实设备身份。Android 导出入口和本机选文件写入方式未改动。

展开 Debug 面板显示 A/B/C 占比、缺失原因、脸点及双踝和全身假设准入，保留轮次和 T+。紧凑模式维持已有一行信息，将可用空间留给轮次、T+ 和取景。

## 资源与真机待验

每个 Debug 帧复用 W05 的同一次原生尺寸 mapper、投影结果和姿态判定。不额外创建矩阵或评估姿态。新增成本为存取最多 17 个投影 y，一次聚合、排序最多 5 个脸点以及一次有界写入。电脑合成满容量区块为 **236,794 字节** UTF-8，含当前值和统计，不含旧时间线与原生触发证据。这是样本大小，真实文件大小随字段值和关联诊断变化。

Release 相机不建立 Debug 时间线，因此没有额外投影收集或写入。无新增推理、模型、事件订阅、Timer 或每帧通知。保留 W06.0-E 原交付包。

待独立 Debug 包获批后在真机使用现有「开始本轮诊断」和文件导出。结合轮次及 T+ 对齐真人画面、A/B/C 和 W06.0 资格，比较同距站立／举手、低头、脚踝不对称、脸踝掉点、裁切、横竖屏、三画幅、前后摄及非 1.0×。复查误报 P1，顺便核对满轮导出大小、取景流畅度、离场和切镜清零。电脑端合成大小不提供手机性能结论，正式摄影阈值仍待真机标定。

## 电脑验证与交付状态

- 变更的 Dart 文件已格式化，`flutter analyze --no-pub` 无问题。
- 使用 `flutter test --no-pub --concurrency=1 --reporter expanded` 执行测量研究与生产等价、距离控制器与面板、几何准入、诊断导出和相机页五个测试文件，最终 42/42。已有视觉、准入和拍摄引导相关专项 136/136。
- 首轮专项 41/42，后续两种全量的首次执行各 276/277。唯一失败为新增面板内容使旧摘要点击位置滚出可见范围，测试在刷新帧后定位可点击控件并滚动到位后通过，保留原断言。旧脚本和仅补 `ensureVisible` 的两次专项均保留失败日志。
- 最终分别运行 `flutter test --no-pub --concurrency=2 --reporter expanded` 和 `flutter test --no-pub --concurrency=1 --reporter expanded`，均 277/277。
- W06.0-E 阶段交付包 SHA-256 仍为 `6349F6F04EFE0E92DA1CB4098C7D96417FFBF3B41317A9D4DF2FDE9FFC6F392E`。电脑验证已满足提交独立 Debug APK 打包审阅的条件，待规划端授权后再构建。本轮没有打包、暂存、提交或推送。

## W06.1 第五阶段 · 独立 Debug APK 交付核验

- 构建基线 `codex/a-w023-calibration` / `69721255d12e12664189b45c459c785116ad9e9f`，起始工作区及暂存区干净。构建前 `flutter analyze --no-pub` 无问题，指定测量、准入、导出和相机五文件专项 42/42。沿用源码验收的全量记录 277/277，本轮未重跑全量。
- 从 `client` 执行 `flutter build apk --debug --no-pub --dart-define=VISION_BUILD_STAGE=W06.1-B`。默认输出 `build/app/outputs/flutter-apk/app-debug.apk` 保留，为 227,633,046 字节，SHA-256 `3D9057ED0865287993E099A2F360423E89BE910D1A83D28BB016667A5B4FA8E4`。
- 唯一交付副本为 [w061-b-debug.apk](calibration/builds/w061-b-debug.apk)，**199,924,190 字节（190.6626 MiB）**，SHA-256 `3B1B758A51BEC7FDDA770F2EF392A30E6693AD6EDAD9FB237F47B0BD41103792`。相对 E 减少 **27,688,761 字节（12.164844%）**，差异主要来自压缩条目数据外的 ZIP 开销。两版压缩条目数据总量差为 +71,439 字节。交付副本仍被 Git 忽略。
- 默认输出证书与 D/E 不同，仅交付副本使用历史 Debug 证书重新对齐、签名。最终证书 SHA-256 `2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1`，与 D/E 一致。`apksigner verify --verbose --print-certs` 验证 v2、v3，`zipalign -c -P 16 4` 通过。默认输出和交付副本的 **542 个非签名 ZIP 条目**按解压后 SHA-256 逐项一致。
- `aapt dump badging` 核实包名 `com.guangji.photoguide`、Debug、版本 `0.1.0 (1)`、minSdk 24、targetSdk 36、启动 `com.guangji.photoguide.MainActivity` 与 ABI `arm64-v8a`、`armeabi-v7a`、`x86_64`。权限与 E 一致，包括 CAMERA、INTERNET、ACCESS_NETWORK_STATE、WAKE_LOCK、RECEIVE_BOOT_COMPLETED、FOREGROUND_SERVICE、应用动态接收器权限及仅至 SDK 28 的存储读写权限。与 E 比较，两个离线模型、三份 LUT、四个缩略图、滤镜清单、Flutter 资源清单和 16 个原生库逐项同摘要。非签名条目中仅 Debug `kernel_blob.bin` 内容不同。
- 包内 kernel 找到阶段 `W06.1-B`、规则版本 `W06.0-3`、`distanceMeasurement` 及要求的计数、端点、准入字段，五个既有准入原因和轮次、文件导出、普通及关键时间线标识均在。源码与电脑测试确认正式人体引导关闭、测量版本 1 和容量 300。静态字符串用于存在性检查。真机启动后仍须核对版本、正式开关实际值、导出和测量行为。
- E 包再次核验为 227,612,951 字节、SHA-256 `6349F6F04EFE0E92DA1CB4098C7D96417FFBF3B41317A9D4DF2FDE9FFC6F392E`。历史包均保留。本包具备覆盖 D/E 的同包名、版本及签名静态条件；覆盖安装、启动、旧作品、手动拍照、运行时导出和 P1 表现待真机验证。本阶段未改生产代码、签名配置或准入规则，未执行 Git 写操作，未对外发送。
