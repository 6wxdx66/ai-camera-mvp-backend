# W05.4-A 分析帧与取景画面几何校准

## 既有校准与本轮范围

W02.3/R1 使用截图、点按和快门元数据比较 JPEG 与取景画面。后摄竖幅三种输出尺寸后来有真机回执，旧数据中的重复请求和来源裁切问题已处理。历史横屏方向存在待确认记录，前摄六组和 ≤3% 专项仍未结案。该照片管线涉及 JPEG 裁切、EXIF 和成片镜像。W05 的输入来自独立 CameraX ImageAnalysis，经裁切和转正后进入 ML Kit，使用 v1 的 `upright_crop_normalized` 与 `toPreviewPx`。旧 JPEG 矩阵和旧编号仍服务原专项。

## 方案审查

选用方案 C。自动找标记还需要证明对屏幕摩尔纹、过曝、不同画幅和前摄镜像的鲁棒性。手机端先实现可核对的冻结双帧与人工点按。原生在 ML Kit 成功接收 Bitmap 后取得当前转正分析帧副本，另在主线程从 CameraX `PreviewView.getBitmap()` 读取它实际显示的内容。两张 PNG 在标注页的内存中呈现。参考点直接点在第二张实拍预览图的 A–E 中心。预测点从第一张实拍分析图提取独立点，再经过正式 VisionCoordinateMapper。结果在完成标注后才计算。 [PreviewView.getBitmap](https://developer.android.com/reference/androidx/camera/view/PreviewView#getBitmap())

两路相机帧无共同的可证实截图时间戳。工具只记录分析到达和预览读取时间，超过 250 ms 拒绝。这个门限约束操作链路，不能视为两个曝光严格同步。要求固定手机及电脑，画面模糊、被挡或可能移动时保存为待重测。不同会话、几何、显示转角或画布尺寸不匹配也会拒绝或标为待重测。点按误差、系统实际读帧时间和真机 PreviewView 显示行为仍需 B 验证。本轮没有假定标尺铺满预览，也没有引入人体关节作为参考。

## 操作与数据

调试入口在脉搏图标面板底部的「坐标校准」。组号按后摄、前摄，每种镜头依次四比三、方形、十六比九的竖屏和横屏编号。可以分批完成，历史 W02 编号保留。默认 1.0×，如果用户调过变焦，使用已有相机控件设回 1.0×后进入。采集临时切原色，完成后复用已有滤镜恢复。校准期间暂停 EMA、叠层和快门入口，恢复时沿用用户原有叠层开关。相机分析频率、模型和协议保持原样。

每组冻结一次双帧，先点分析图 A–E，再点预览图 A–E，各 5 次。可撤销上一点。按钮支持取消、重新采集、复制当前组和复制整个报告。相同 UUID 不可二次入库。不同组分文件保存，同组重测替换该组。Debug 应用支持目录的 `debug_vision_calibration/G01.json` 等文件只存派生坐标及诊断数据。原始 PNG 不入作品索引、文件和报告。报告记录快照帧号、会话、几何、镜头、画幅、方向、镜像、变焦、分析裁切、ModelInput 尺寸、绘制尺寸和矩阵。

误差统一为 PreviewView 局部 Flutter 逻辑像素。预测和参考点差值除有效区短边，最大值 ≤0.03 且没有方向异常时记录本组测量达标。记录逐点和平均误差、最大误差、横纵平均偏移与方向诊断。标记不足、位置重复或共线时重测。数学测试用固定目标独立坐标检出错误平移、缩放、镜像和旋转，它只证明工具能识别夹具错误。

当标尺清晰且固定时，可用重复采集比较人工点按误差。报告的几何指标不包含 ML Kit 检测误差。真机先试 G01、G04、G07，工具与操作稳定后再补其他组合。

## 电脑端验证与交付

| 检查 | 实际结果 |
| --- | --- |
| Flutter 依赖与静态分析 | 依赖获取成功，静态分析无问题。 [日志](calibration/builds/w054-a-analyze.log) |
| Flutter 测试 | 全量 175/175，校准及相机专项 23/23。夹具覆盖 12 组编号、三画幅、镜像和旋转、DPR、有效区域与黑边、3% 边界、故障矩阵、错会话／几何、独立标注、组内重测和记录恢复。 [全量日志](calibration/builds/w054-a-test.log) · [专项日志](calibration/builds/w054-a-calibration-test.log) |
| Android 原生单测 | 74/74，零失败、零跳过。双帧入口已编译，PreviewView 真机截图及双帧有效性待测。 [日志](calibration/builds/w054-a-native.log) |
| APK 构建 | Debug 成功，诊断值 APP_VERSION=0.1.0+1。 [日志](calibration/builds/w054-a-build.log) |
| APK 签名和资源 | 包名 com.guangji.photoguide，0.1.0（versionCode 1）。v2 证书与 W05.3-B-R1 一致，两份 TFLite 与旧包及官方 AAR 字节一致，正式 LUT 和缩略图均通过。旧包摘要保持一致。 [签名日志](calibration/builds/w054-a-signature.log) · [资源日志](calibration/builds/w054-a-assets.log) |

[w054-a-debug.apk](calibration/builds/w054-a-debug.apk) 为 257,604,142 字节。SHA-256 为 `05BE4B9A17411B67F73F60933AD4A50D9FE6481DA54797653596504FA3C519DD`。

离线标尺由 [HTML](calibration/w054-vision-ruler.html) 与 [SVG](calibration/w054-vision-ruler.svg) 构成。旧 W02 标尺继续用于 JPEG 校准。本轮增加带标签和可在镜像后区分的 1–5 个小点的五组十字，[手机操作手册](W05_4A_B_DEVICE_CHECK.md) 说明对应关系。
