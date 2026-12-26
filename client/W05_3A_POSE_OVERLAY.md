# W05.3-A 人体姿态调试叠层

基线为 `codex/a-w023-calibration` 的 `7474e1d8b8ba8d37cd1987e27fffed1f14400e5a`，初始工作区干净。沿用 W05.2 唯一事件订阅、会话和几何筛选，以及原生 ML Kit 基础版 `18.0.0-beta5`。本轮 Flutter 调试可视化复用正式 v1 模型。Kotlin、识别阈值、CameraX、正式协议和照片处理均沿用既有实现。

## W05.2 设备回执

荣耀 X50i+、Android 14、MagicOS 8.0。只读核对 B 的诊断文档，以下四份均为后摄 4:3、独立会话的近期窗口。`expired` 是旧版本计数，无法从历史值还原两类过期各占多少。

| 样本 | 人数 | 有效点 | 均值 ms | 实收 Hz | expired | inferenceFailed |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 无人 | 0 | 0 | 114.22 | 6.13 | 18 | 0 |
| 完整人体素材 | 1 | 17 | 81.89 | 6.22 | 38 | 0 |
| 半身素材 | 1 | 17 | 89.00 | 6.33 | 44 | 0 |
| 三分钟测试对应样本 | 1 | 17 | 59.06 | 6.22 | 138 | 0 |

手机上的真实模型推理链路已工作，Flutter 可接收识别结果，样本可区分有人和无人。根据 B 的录屏回执，后摄主要是电脑屏幕素材，前摄观察到真实人物及部分有效点，约 03:00 横屏面板高度不足。这些观察由回执记录。半身诊断原始字段包含双膝和双踝，17 点有效不能证明人物完整入镜。完全离线首次启动、真实人全身和半身定位、左右及镜像、坐标误差、完整三分钟趋势和热态均待实测。原始私人资料未放入仓库。

## 映射与绘制

- `vision_coordinate_mapper.dart` 以 `upright_crop_normalized` 为输入，行优先矩阵乘列向量，除齐次 `w` 后得到 PreviewView 本地物理像素，再分别乘 AndroidView 局部逻辑尺寸 / 原生物理尺寸。DPR 只检查原生尺寸与当前布局是否匹配，允许 2 个物理像素的取整差。镜像、FILL_CENTER 和转正来自原生矩阵。矩阵与 JPEG、屏幕原点或外层工具栏无关。拒绝奇异矩阵、非有限输出及近零 `w`。
- `vision_pose_overlay.dart` 的局部 CustomPainter 位于 AndroidView 同一个预览 Stack，并使用独立重绘边界。关闭开关后撤掉绘制，开启时通过 `IgnorePointer` 让手势继续到原取景层。仅绘制同会话且同几何的现有有效结果，直接复用 W05.2 清除状态，450 ms 规则保持。无插值或位置预测。
- 青绿色框来自原生 `box` 和 `boxSource`，四角变换后重新取包围范围并与有效 `contentRectPx` 相交。有效关键点使用黄点，界外点不吸附。浅蓝骨骼在同一主体内连接两个可映射有效点，按有效可见区域裁切。前摄不会交换解剖学名称，缺少框或点时保留缺失。
- 快门页闪光灯旁的脉搏图标打开 Debug 面板，可分别切人体框、关键点、骨骼和点名称，默认全关。全开、全关也包含点名称。退出面板仍使用当前开关，退出相机页后回到默认。横屏面板在左侧，可滚动，复制与关闭位于固定顶部。纵向仍在原控件之间，面板开合不改变预览尺寸。

## 诊断

`counts.expiredOnArrival` 是进入有效状态检查时，450 ms 预算已耗尽的成功结果数，包括等待启动确认消耗的本地时间。`counts.expiredByTimer` 是先被接受后自然过期的结果数，沿用原规则，包含无人成功结果。原 `counts.expired` 保留为两者之和，都是取景页控制器生命周期累计，切镜或重绑不会清零。推理失败保持单列，帧缺号和定时清理不计为推理失败。

复制视觉诊断新增 `overlay`，记录开关、Flutter 局部逻辑尺寸、原生物理尺寸、实际参与映射的 `geometryId`、局部有效矩形、映射框/点和骨骼数量。尺寸或会话不符时无投影结果，点坐标的原始数据仍由现有 `currentResult` 提供。JSON 仍不复制图像或路径。B 可在后续提出可选的 `inFrameLikelihood`，它仅表示点位于画面内的可能性，不能当成坐标准确度或遮挡可见度。本轮无需 B 修改接口。

## 验证与交付

| 检查 | 实际结果 |
| --- | --- |
| `flutter pub get` | 依赖获取成功。 [日志](calibration/builds/w053-a-pub.log) |
| `flutter analyze` | 无问题。 [日志](calibration/builds/w053-a-analyze.log) |
| `flutter test` | 161/161 通过，专项 27/27。包含前后摄矩阵、横屏、布局拒绝、裁切、四角、骨骼隔离及相机交互回归。前后摄夹具的物理结果为 `(180,960)` 和 `(900,960)`，使用 540×960 的逻辑视图时为 `(90,480)` 和 `(450,480)`。 [全量日志](calibration/builds/w053-a-test.log) · [专项日志](calibration/builds/w053-a-focused.log) |
| `gradlew.bat :app:testDebugUnitTest` | 原生全量 73/73，零失败和跳过。另强制执行同一测试任务复核，Gradle 保留现有弃用提示。 [日志](calibration/builds/w053-a-native.log) |
| `flutter build apk --debug` | 成功，向诊断提供 `APP_VERSION=0.1.0+1`。 [日志](calibration/builds/w053-a-build.log) |
| 包与签名 | `com.guangji.photoguide`，`0.1.0`（`versionCode=1`），Android Debug v2 签名通过，证书与 W05.2 一致。 [签名日志](calibration/builds/w053-a-signature.log) |
| 包内资源 | 两个 TFLite 与 W05.2 和官方 AAR 逐字节一致。三份正式 LUT、目录和缩略图检查通过。 [资源日志](calibration/builds/w053-a-assets.log) |

小屏测试复现 1 个逻辑像素的水平溢出，缩减面板内边距和开关占宽后通过 320×510、600×300、480×260 的模拟布局验证，复制、关闭、快门和切镜可点。电脑端夹具验证矩阵和独立绘制，实拍偏位、闪烁、镜像与热态仍需 B 复测。严格的 12 组标尺及误差测量留待 W05.4。

安装包 [w053-a-debug.apk](calibration/builds/w053-a-debug.apk) 为 257,552,558 字节，SHA-256 `68DF377876ECCDE5A11598438E43874E261ADAD0CD32DBF188D1CB35A51D11BC`。W05.2 APK 摘要保持一致。手机复测见 [给 B 的清单](W05_3A_B_DEVICE_CHECK.md)。
