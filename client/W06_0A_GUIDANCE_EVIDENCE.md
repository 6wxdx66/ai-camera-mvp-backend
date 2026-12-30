# W06.0 第二阶段 A · Debug 人体引导证据

基线为 `codex/a-w023-calibration` 上的 `459846d50a64f8ca7a3b8b0cdba9578d0185d8c5`。本阶段在现有 Debug 视觉时间线中加入有界记录器，消费控制器已接纳的 RAW 结果、单帧姿态评估、W05 跨帧资格和 W06.0 假设准入。正式引导仍关闭。

## 触发与隔离

- 位置、全身各保留最多三张真实贡献帧。只在跟踪器最新贡献帧与当前结果相同、且该能力有累计时追加。每类能力在累计归零或从一帧重启时清空近期记录。帧号可跳跃，按到达并实际参与的顺序关联。
- 首次确认和撤销后重新确认均记录，同一帧的双资格确认合在一组。连续确认不重复记录。旧候选确认但被假设准入拒绝，以及准入从允许转为拒绝，均保留对应状态与原因。
- 每轮保留最多 12 组，满后按组淘汰最早一组。同组撤销附在原确认下，按能力和变化类型保留首次并统计后续合并。确认已淘汰或来自上一轮时，撤销单独记录，关联号可用时保留。共用现有单调 T+，撤销持续时间从关联确认起算。新帧撤销可带该帧，定时器和生命周期撤销的观测帧留空。
- 原有普通环 240 条、关键环 192 条与覆盖统计各自保留。手动开始新轮清除原始点引用、编号、计数和原生时基，仅保留两类确认／准入布尔状态，避免把继承状态报成新确认。跨轮仍在累计时只导出新轮实际采到的贡献帧，并报告省略。几何、会话、后台及释放清理近期引用，同轮已冻结的组仍可导出，销毁后此前已冻结的导出快照仍独立有效。
- 记录器随现有 Debug 时间线创建，Release 取景不创建该时间线。采集时保留有界的不可变 RAW 样本引用，导出时才构建点数组和 JSON。采集过程没有文件 I/O、图像、持续点集编码或额外推理。

## 字段与隐私

| 字段 | 内容 |
| --- | --- |
| `guidanceEvidence` | `capacity`、触发观测次数 `triggerCount`、当前组数 `retained`、组覆盖 `overwritten` 和按能力合并次数 `coalescedRelated`。完整文件另带 `records`。 |
| 触发及关联 | 轮次内 `id`、`round`、`sessionAlias`、`geometryId`、可用的 `frameId`、Dart 轮次 `tMs`、撤销来源和原因。关联撤销带 `confirmationId` 与 `durationMs`。 |
| 状态与贡献 | 两类候选状态、原因、帧数和跨度，假设准入结果、原因及规则版本，单帧分类与原因。确认时列出 `contributionFrameIds`、`contributionCount`、`contributionsOmitted` 和适用的缺失原因。 |
| 原始帧 | 帧号、轮次 T+、同轮同会话及几何的原生接收时间相对值、转正 crop 宽高、旋转、坐标系、镜头、画幅、原生有效点数、Dart 可用点数及分类、点名、原生 `valid` 和未镜像的归一化坐标。 |

以下是脱敏合成字段节选，点集和导出状态字段在实际记录中完整保留。无坐标的点为 `null`。原生时间相对值只在同一原生时基内作差，与 Dart T+ 通过轮次、会话别名、几何号和帧号关联。

```json
{
  "round": 2,
  "id": 1,
  "sessionAlias": 3,
  "geometryId": 1,
  "frameId": 22,
  "tMs": 500,
  "source": "newFrame",
  "changes": [
    {"capability":"fullBody","types":["confirmed"],"contributionCount":4,"spanMs":480,"contributionFrameIds":[15,18,22],"contributionsOmitted":1,"missingReason":"lastThreeOnly"}
  ],
  "frames": [
    {"frameId":22,"tMs":500,"nativeReceiveOffsetMs":480,"uprightCropSizePx":[600,800],"rotationDegrees":90,"space":"uprightCropNormalized","keypoints":[{"name":"nose","valid":true,"x":0.51,"y":0.22},{"name":"leftEar","valid":false,"x":null,"y":null}]}
  ]
}
```

- **导出AI诊断文件**携带历史证据明细，沿用 Android 系统文档选择器。先同步创建脱离采集状态的快照并编码，再打开选择器。用户可以直接在手机保存原始 JSON。文件沿用已有的 UUID 移除处理，新增证据只含会话别名。
- **复制完整AI诊断**保留旧字段与两类时间线，新增区块只有统计，沿用 256 KiB UTF-8 超限提示和复制失败处理。**复制摘要**移除原时间线明细，新增部分同样只有统计。采集不会自动保存或上传，逐点证据不写日志。
- 本阶段复用现有原生有效点数、Dart 可用点数和姿态原因。有了原始点和对应几何后可离线复算点云跨度、躯干长度、短骨段与腿链比例，此处没有新增几何拒绝阈值或重复计算规则。

## 电脑验证

- 视觉与诊断专项 `flutter test --no-pub --reporter expanded <视觉专项>` 110/110 通过。覆盖实际贡献帧、跳号、半身和全身独立累计、同帧合并、拒绝及撤销、轮次隔离、覆盖统计、导出裁切和快照冻结。
- `flutter analyze --no-pub` 无问题。
- 满容量合成样例的证据区块为 87,133 字节，加入两类已填满的合成时间线约 179 KB。这个量级不含全部实际设备元数据，也不代表真机内存、耗时或帧率。
- 一次全量通过 222/222，串行复验 221/222。串行失败为既有 `filter_output_test.dart` 的 `export reports result and deduplicates taps, fail=true`，抛出夹具注入的 `Bad state: disk full`。上一阶段已在该用例观察到同样的间歇失败，本阶段未修改滤镜或作品导出业务。
- 最终 `flutter test --no-pub --reporter expanded` 复跑 222/222。首轮相机回看测试的 `pumpAndSettle timed out` 在最终专项及全量均未重现。
- 未运行 Android JVM 测试、APK 构建或真机验证。

## 原生对齐与真机待验

可开始 A/B 接口核对。B 需确认同帧 ML Kit 原始 `inFrameLikelihood` 的取得时机与含义、低于原生有效门槛时的坐标是否适合单独诊断、原生单调收帧时基和转正 crop 与帧号的对应关系。未来可在 Debug 证据点结构增加独立可选的 `inFrameLikelihood`，未提供即省略。当前生产 v1 未发布该值，`valid`、`confidence`、`visibility` 和姿态衍生框均不作为替代。

C3 五次误确认仍缺原始异常骨骼与真实逐点概率。P1 持续阻塞正式人体构图引导。待 B 真机核对文件保存、轮次与录屏对齐、局部及朝地复现、撤销来源和 Debug 耗时。新增 Debug 开销主要是有界引用保留与手动导出的同步编码。真机端内存、热态性能、导出暂停和帧率仍待量测。
