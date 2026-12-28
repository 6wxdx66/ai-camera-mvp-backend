# W05.5-B1 实时视觉时间线

## W05.5-B1-R1 空窗归因修正

可控时钟测试在旧实现上实际失败。100 ms 时从可绘制转为无人，1100 ms 时重新收到主体但不能绘制，3100 ms 时恢复。旧版将 3000 ms 全计为无人。R1 按同一时间点分别记录 1000 ms 无人、2000 ms 有主体但无图元，完整连续区间仍为 3000 ms。原因变化双向切分，重复原因不切分。同一毫秒内的零时长分段不计入统计。仅使用现有 painter 的实际可绘制状态及归因，拒绝事件不会独自触发切分。

外层诊断及原生视觉协议仍为 v1。R1 用 `buildStage=W05.5-B1-R1`，时间线 `version=2`。保留 `gaps`、`gapEnded`、`openGap`，这些字段描述原因分段。原因切分的 `gapEnded` 带 `reasonChanged: true` 和原连续区间起点。新增 `segmentDurationMs` 记录各原因组的累计时间；`continuousGaps`、`continuousGapEnded`、`openContinuousGap` 描述未经原因切分的连续不可绘制区间，超阈值均严格用大于。复制只读，不关闭空窗。汇总独立于近期事件队列，不随环形缓冲区淘汰。

完整区间只在本轮首次观察到可绘制之后开始计时。关闭叠层、模式改变、前后台、重绑或新会话边界会切断连续区间，已有区间归入 `interrupted`，主动停用期间不累计。重置新一轮会清空旧统计，保留相机会话。无人是独立原因；连续不可绘制时长可以包含无人，不能视为识别故障时长。几何或裁切变化如果实际造成无图元，由 painter 记录对应段。

**旧版回执**中，`gaps`、`gapEnded`、`openGap` 可能把原因变化后的时间计进旧类别，或在切到无人时将连续空窗截短。独立的可见性事件（`overlayHidden`、`overlayUnavailable`、`overlayVisible`）、边界及原生分段性能数据仍可用。若覆盖完整的空窗起点、原因变化、结束或复制时刻，可按事件排序重新分段和合并。若事件已淘汰、缺起点或原因变更，或只有摘要，只能使用完整覆盖的局部区间，无法从旧计数还原缺失归因、总体最长值和超阈值次数。

从 W05.5-A 的取景仍有真人但叠层消失问题出发。基线 `cc392cf25c32409d78d27fe4c76cf6972c009ea3`，保留未提交的排查报告与交接记录。本阶段增加 Debug 诊断，保留视觉 v1、450 ms、0.5、模型、EMA、输入及矩阵。

## 事件与隐私

取景页只在 Debug 创建一个记录器。时间线使用 Dart 单调时钟，相对当前轮次起点计算 `tMs`。页面创建时有默认轮，手动「开始本轮诊断」清理诊断统计并重置 T+，保留相机会话、姿态和滤镜。关闭面板、切镜、变焦和后台不会重置时钟。紧凑状态区用独立 250 ms 定时刷新，显示轮次、T+、RAW／STABLE 和最近一次实际清层的事件号。导出通过轮次、毫秒值和 `seq` 对齐。原生耗时沿用事件内的同域差值，Flutter 与 Android 时间戳不直接相减；通道延时仍为未知。绘制事件描述 Flutter painter 的状态，预览首帧表示 Dart 收到现有原生确认，均不是显示器物理呈现时间。

容量固定为 240 条。普通人物结果相邻时以 350 ms 间隔留样，完整分类计数仍在；到达过期、partial、空主体、真实清层、切换和恢复等关键事件单独保留，pending 替换及推理前超龄计数从相邻可见结果计算增量并保留变更事件。导出含覆盖起止、复制时刻、覆盖和抽样计数。时间线按会话短序号记录，拒绝旧会话时短序号仍指当前归属会话。可选原生字段缺失表示未知。只有复制时组装并编码 JSON，摘要支持去掉近期事件；既有诊断快照字段继续兼容。时间线无完整骨骼、图像、文件路径或人体身份。构建用 `VISION_BUILD_STAGE` 注入阶段，本阶段为 W05.5-B1。

## 清层与空窗

- `discard` 对应过期、旧会话、旧几何、事件或帧号乱序和 skipped 等拒绝/忽略路径。记录当前结果是否仍在，不能用它直接统计画面消失。
- `resultCleared` 记录已有主体结果的业务清除；`overlayHidden` 是 CustomPainter 从可绘制到无图元的变化，`overlayUnavailable` 表示此前未观察到可绘制图元，或不可用原因变动。模型成功无人、partial、投影无图元、不能建立投影、过期空主体、Timer、推理失败等分别标记。一个无效点通常只影响相关点与连接。
- 手动关闭、校准页、切镜、后台、画幅、旋转、变焦和预览重绑作为边界处理。边界中断已有空窗，不把配置恢复或两个会话拼成一次异常。确认无人可结束前面的其他原因空窗，并分开统计无人停留。按模式、触发及恢复／中断保存最大时长和严格超过 500、1000、2000 ms 的次数，导出包含尚未恢复的空窗。
- 程序无法判断无图元时真人是否还在取景内。需配合 B 的录像判断原因。EMA 只记录现有重置原因，未改变算法；原生没有新增协议字段或调度。

## 性能及真机限制

高频路径只计数并用常数容量队列；已有 painter 的投影结果用于检测状态变化，无第二次几何投影。取景页和原生预览不因时间锚定时器整体重建。仍有 Debug 事件 Map、观测分支、紧凑 UI 刷新及复制时编码的额外开销。设备剪贴板、三分钟运行和详细面板开关对帧耗时的影响待 B 实测。长时间运行应分段复制；120 秒以前是否仍可查由实际事件密度和导出的覆盖范围决定。

[B 手机步骤](W05_5B1_B_DEVICE_CHECK.md) · [上一阶段排查](W05_5A_REALTIME_VISION_AUDIT.md)

## 电脑端验证与交付

以下为 B1 历史交付记录，R1 独立交付见文末。

| 检查 | 实际结果 |
| --- | --- |
| Flutter 依赖 | `flutter pub get` 成功。[日志](calibration/builds/w055-b1-pub.log) |
| 静态分析 | 无问题。[日志](calibration/builds/w055-b1-final-analyze.log) |
| Flutter | 全量 185/185，时间线、视觉状态、相机和校准专项 40/40。[全量](calibration/builds/w055-b1-test.log) · [专项](calibration/builds/w055-b1-focused.log) |
| Android 原生 | 全量 74/74，无失败或跳过。[Gradle 日志](calibration/builds/w055-b1-native.log) |
| APK | Debug 构建成功，`com.guangji.photoguide`，0.1.0 / 1，v2 验证通过，证书与 W05.4-A-R1 一致。[构建](calibration/builds/w055-b1-build.log) · [签名](calibration/builds/w055-b1-signature.log) |
| 资源 | 两份 TFLite 和上一版字节一致；正式 17³ LUT、缩略图、原色图及滤镜目录通过核验。[资源日志](calibration/builds/w055-b1-assets.log) |

[w055-b1-debug.apk](calibration/builds/w055-b1-debug.apk) 为 257,647,899 字节，SHA-256 为 `7C99886110195E956B230E76BB0CD456CEBFB0B66DD410C5714C4ED8D86E60BF`。上一版 `w054-a-r1-debug.apk` 的 SHA-256 仍为 `C5B7EB9BDD28E2435ABBC407DD2E86B0694FB1F2855CB21DC5B7D28E3DAF38E9`。

修改范围为取景页、视觉状态控制器、诊断面板、现有姿态叠层和稳定器诊断计数；新增独立时间线模块。测试覆盖事件分类、Timer 替换、剪贴板、空窗和边界、容量与隐私，继续运行原有回归。B 需核对录像与 JSON 对时、实际空窗原因、原始／稳定显示、恢复与诊断对设备性能的干扰。

## R1 验证与独立交付

旧实现复现失败，实际输出为一个 3000 ms 的无人区间。[失败复现日志](calibration/builds/w055-b1-r1-repro.log)

R1 三轮专项均为 14/14，Flutter 全量 188/188，原生全量 74/74（零失败、零跳过），依赖获取和静态分析通过。覆盖双向和连续的原因切分、同一毫秒、严格阈值、连续复制、恢复后再次空窗、会话与主动操作边界、重置及淘汰后的汇总。 [专项第 1 轮](calibration/builds/w055-b1-r1-focused-1.log) · [第 2 轮](calibration/builds/w055-b1-r1-focused-2.log) · [第 3 轮](calibration/builds/w055-b1-r1-focused-3.log) · [Flutter 全量](calibration/builds/w055-b1-r1-test.log) · [原生](calibration/builds/w055-b1-r1-native.log) · [静态分析](calibration/builds/w055-b1-r1-analyze.log)

[w055-b1-r1-debug.apk](calibration/builds/w055-b1-r1-debug.apk) 为 257,649,241 字节，SHA-256 为 `BA4D731941E8F7F976E831BB30441A50A2FE90B4B304BC56AC8D1DF6F3E541F2`。包名 `com.guangji.photoguide`，版本 0.1.0 / 1。Debug v2 证书与 B1 一致，两份 TFLite 和 B1 字节一致，正式 LUT 及缩略图通过校验。B1 安装包摘要与原交付一致。 [构建日志](calibration/builds/w055-b1-r1-build.log) · [签名日志](calibration/builds/w055-b1-r1-signature.log) · [资源日志](calibration/builds/w055-b1-r1-assets.log)
