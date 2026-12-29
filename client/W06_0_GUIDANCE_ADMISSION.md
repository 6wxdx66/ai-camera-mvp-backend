# W06.0 第一阶段 · 人体引导准入与证据接口

本阶段从 `codex/a-w023-calibration` 的 W05 归档 `6f9d440ba1cb80e9fcb538ec45d994cd219543f0` 开始。工作区和暂存区起始均干净，归档相对 C1 业务基线 `80843dab47f841e117c22d63ee0af85630909eb6` 的差异均为文档。正式人体引导关闭，Debug 面板与诊断导出可观察两类假设准入。手动快门、普通网格和其他相机功能沿用既有路径。

## 规则与撤销

| 层 | 规则 |
| --- | --- |
| W05 会话与帧选择 | 只接纳当前会话、当前几何和递增事件序号及帧号。现有 450 ms 有效期扣除已知原生耗时和 Dart 本地等待，读状态时也检查期限。 |
| W05 RAW 单帧 | 单主体、合法映射及可用点。位置要求可靠肩髋躯干和上部支持。全身在此基础上要求面部、双踝、至少一条可靠髋膝踝链，并检查贴边、投影或裁切及腿链压缩。现有短骨段、躯干比例和点有效性检查由原评估器负责。 |
| W05 连续证据 | 位置 ≥2 帧且跨度 ≥220 ms，全身 ≥3 帧且跨度 ≥300 ms。原生接收与 Dart 收包在各自时域计算跨度，取较小值。继续使用 350 ms 最大相邻间隔和既有主体连续性检查。 |
| W06.0 位置 | 位置候选必须 `confirmed`，其最新贡献帧必须就是当前接纳的 RAW 帧，并且该帧 `canGuidePosition`。 |
| W06.0 全身 | 全身候选必须 `confirmed`，其最新贡献帧必须就是当前接纳的 RAW 帧，并且该帧 `canAssessFullBody`。 |

两项决定分别返回假设准入、消费侧原因及候选原因。追踪未启用、候选未确认、当前证据缺失、证据不满足该能力、候选关联帧与当前帧不一致均可区分。规则版本为 `W06.0-1`，正式输出在代码中固定关闭，调试界面与开关均无法打开。

无人、证据不足的局部或遮挡、过期、切镜、旋转、几何变更、会话重建及后台沿用现有撤销路径。全身退化到可靠半身时，全身立即撤销，位置在自身证据仍成立时继续。真实失效后，新入镜从新证据重新累计。旧会话、旧几何、重复和乱序帧在现有接纳入口被丢弃，保留当前有效结果。期限检查使用现有时钟与定时器，EMA 仍仅用于绘制。

本阶段增加的是消费边界、当前证据绑定、能力检查和原因记录。头肩髋拓扑、成组点重合、异常骨段的进一步几何规则留待实测对比。姿态衍生框、固定 `subjectId`、原生 `valid` 及 `inFrameLikelihood` 单独均不足以证明真人存在。

## 给 B 的证据字段

以现行 [视觉 v1](W05_VISION_CONTRACT_V1.md) 为基础。下表中的留空表示 JSON 字段省略或为 `null`，按未知处理。

| 字段 | 当前来源 | 需 B 确认与缺失处理 |
| --- | --- | --- |
| `sessionAlias` | 已有 Dart 时间线短号 `session`，使用 v1 的 `sessionId` 在内存关联。 | B 确认可沿用 A 侧别名关联原生样本。缺少同会话关联时留空，导出不含原生 UUID。 |
| `geometryId`、`frameId` | 已有 v1 和时间线字段。几何定义以同会话的 `vision.geometry` 为准。 | 撤销时可关联被清除的帧，现有时间线以 `frameRole: cleared` 标识。边界若无对应帧则留空。 |
| 轮次及 `tMs` | 已有 Dart 诊断轮次及单调 T+ 毫秒，记录事件在 Dart 的时刻。 | 录屏按同一轮 T+ 对照。无同步锚时留空，避免按相近帧号猜测。 |
| `nativeReceiveOffsetMs` | 已有 v1 `frameReceivedAtMs`，使用 Android `elapsedRealtime()` 记录分析收帧。 | B 确认取样源与帧号对应，导出可减本轮同会话首个已知原生收帧时间。v1 另有可选 `capturedAtMs`，当前未发布，留空。 |
| `uprightCropSizePx`、`rotationDegrees`、`space` | 已有 v1 `analysisCropPx`、`rotationDegrees`、`space`。裁切边差为原始宽高，旋转 90° 或 270° 时交换宽高。 | B 确认推导尺寸与同帧模型输入一致。几何映射缺失或关联不明时留空。 |
| 点名、原始归一化 `x/y`、原生 `valid` | 已有 v1 的 17 点名称与原生有效标记。有效点带未镜像的转正 crop 归一化坐标。 | 无效点坐标按现行 v1 留空。若排查需要过门槛前的原始坐标，请 B 确认取得方式与语义。无点对象时整组留空。 |
| 真实 `inFrameLikelihood` | 目前仅在 Kotlin 中使用，v1 实际事件和 Dart 导出缺失。解析器接受可选 `confidence`／`visibility`，两者当前原生均省略。 | B 确认能否按同帧同点取得 ML Kit 原值及不可用场景，建议使用独立、可选的诊断字段。缺失留空，不从 `valid` 反推。该值描述点在画幅内的模型估计。 |
| 位置与全身状态、原因及规则版本 | 已有 W05 `guidanceEligibility`，本阶段新增 `guidanceAdmission`。同一 `guidanceEligibility` 事件携带两层结果，可对比候选确认与假设准入。 | 几何指标及分类原因由 Dart 产生。尚未定义或缺少输入的指标留空。 |

原生样本用 `sessionId + geometryId + frameId` 在内存对齐。导出键使用轮次内的 `sessionAlias + geometryId + frameId`。Dart T+ 用来对齐录屏与诊断事件，原生时间差只在原生单调时域内计算，两时钟不直接相减。确认后发生定时或生命周期撤销时，`frameRole: cleared` 对应先前的帧，事件 T+ 对应当次撤销。

### 最小采集方案与样例

现有 Debug JSON 导出可携带资格与准入状态变更。后续在同一导出内增加有界触发证据，沿用系统文档选择器。每轮最多保留 12 次触发，记录覆盖数。触发包含首次确认、失效后的重新确认及后续异常撤销。即使消费侧挡下旧候选，也记录该候选的确认触发。每次确认最多关联确认帧和实际参与连续证据的前两帧，关联不上就留空。仅在内存短暂保存所需帧的低精度关键点及必要指标，触发时保留小快照，由用户主动导出到本地，不做逐帧持久化，不存图像或身份数据，不上传。以下为提议中的合成字段样例。

```json
{
  "round": 1,
  "sessionAlias": 2,
  "geometryId": 1,
  "frameId": 22,
  "tMs": 1730,
  "nativeReceiveOffsetMs": 1580,
  "trigger": "candidateConfirmed",
  "evidenceFrameIds": [20, 21, 22],
  "uprightCropSizePx": [600, 800],
  "rotationDegrees": 90,
  "space": "upright_crop_normalized",
  "keypoints": [
    {"name": "nose", "valid": true, "x": 0.51, "y": 0.22, "inFrameLikelihood": null},
    {"name": "leftEar", "valid": false, "x": null, "y": null, "inFrameLikelihood": null}
  ],
  "guidanceEligibility": {
    "position": {"state": "confirmed", "reason": "confirmed", "frames": 3, "spanMs": 320},
    "fullBody": {"state": "confirmed", "reason": "confirmed", "frames": 3, "spanMs": 320}
  },
  "guidanceAdmission": {
    "ruleVersion": "W06.0-1",
    "formalEnabled": false,
    "position": {"wouldAdmit": true, "reason": "supported", "candidateReason": "confirmed"},
    "fullBody": {"wouldAdmit": true, "reason": "supported", "candidateReason": "confirmed"}
  }
}
```

本阶段交给 B 的内容为字段表、采集方案、合成样例和已接入的 Dart 状态诊断。触发帧样本池、真实概率的原生传递及生产 v1 字段变更留待 A/B 对齐。

## 电脑验证

从 `client` 使用现有 D 盘 Flutter、JDK、Android SDK 和缓存，临时目录设为 `D:\DevTemp`。现有依赖可用，测试和分析均使用 `--no-pub`。

| 命令 | 结果 |
| --- | --- |
| `flutter test --no-pub --reporter expanded <视觉专项>` | 106 项通过，0 失败。专项选择文件名匹配 `vision\|pose_validity\|guidance_eligibility\|camera_preview_page` 的测试。 |
| `flutter analyze --no-pub` | 0 问题。 |
| `flutter test --no-pub --reporter expanded` | 首轮 217 项通过、1 项失败。失败用例是 `filter_output_test.dart` 的导出并发失败分支，收到用例注入的 `Bad state: disk full`。当前工作区全量复跑 218/218 通过。 |
| 在 D 盘 W05 归档副本运行 `flutter test --no-pub --reporter expanded test/filter_output_test.dart` 和全量测试 | 导出专项 7/7、归档全量 212/212，均未复现首轮失败。 |

新增与扩展测试覆盖默认关闭、候选确认但当前 RAW 证据不适用或帧不匹配、正常全身、举手、侧身、远处、可靠半身、下肢局部、空主体、独立撤销、超时、生命周期、旧帧过滤及重新确认。合成数据验证的是 Dart 决策，真实模型的误放行仍需用真机证据核对。本轮未执行 Android 原生 JVM 测试、APK 构建或真机验证。

## 真机待验

C3 已确认四次下肢构图误获全身以及一次朝地无人误获两类资格。异常触发及参与确认的帧没有完整原始坐标、逐点真实 `inFrameLikelihood` 和可核对的逐帧姿态细节，本轮无法复现这五次模型输出或定位漏拦点。错误姿态如果满足现有单帧和跨帧条件，仍可能通过假设准入。P1 仍阻塞正式人体引导。真机待复核正常全身、举手、可靠半身、侧身／坐姿与远处，以及下肢、朝地无人和离场重入，核对两层确认与撤销并与 C1 正常轮的有效更新和空窗对照。12 组静态坐标矩阵沿用第五周验收。 [C3 审计](W05_5C3_PERFORMANCE_AND_FALSE_POSITIVE_AUDIT.md)
