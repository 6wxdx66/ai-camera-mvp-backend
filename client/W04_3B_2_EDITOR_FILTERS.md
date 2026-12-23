# W04.3b-2 拍后滤镜编辑

开发基线为 `codex/a-w023-calibration` 的 `572d239fe29fa2e184ca28ff14044586a0fdc3f0`，开始时工作区干净。相机、评分清理、组合渲染和三种图库导出路径沿用已有实现。

## 交互与配方

从相册详情进入编辑，底部新增“滤镜”。横向列表显示正式资源目录中原色、胶片、CCD、拍立得的缩略图和中文名。非原色显示 0%～100% 滑杆，向原生传 0～1。首次选中取目录默认值，分别为 0、0.65、0.60、0.70。会话内记住各款最后使用的精确强度。重进时恢复当前草稿或已保存滤镜的精确值，其他款的记忆限于当前编辑会话。滤镜选择只更新配方的滤镜部分，裁剪、曝光、对比度、饱和度仍可独立编辑。滤镜工具的单项重置切回原色，恢复进入时恢复完整配方，恢复原片清空裁剪与效果。未改动的有效配方禁用正式保存。

打开时依次采用同作品有效草稿、`editing.committedRecipe`、拍摄记录中的冻结配方。草稿仍在应用私有 `works/edit_drafts`，按作品隔离。旧配方支持只有已知 ID 和有效强度的记录，也支持旧拍摄回调顶层配方字段。缺失或不完整信息以原色打开。明确遇到未知滤镜、版本或 LUT 摘要时保留引用，提示选择可用滤镜，阻止直接按未知配方出片。原始拍摄 metadata、`filterAppliedToCapture` 和已有成片继续保留。正常保存仍先写草稿，确认成片和索引均成功后处理草稿。

## 预览、保存与原片保护

沿用 B 的 `getRenderCapabilities` 和 renderVersion 2 组合渲染。降采样预览与高清成片都使用完整的当前编辑配方。350 ms 后提交最长边约 1024 的预览，附作品 requestId 及唯一 renderId。Dart 请求代次、页面销毁检查、回执匹配与私有 cache 路径检查防止旧回执更新当前画面。替换、退出或过期时清理生成的临时 JPEG。正式预览出错时提示并提供重试。拖动中显示已标注为交互预览的原片／近似调色，正式滤镜效果在原生预览返回后显示。

点击保存时同步取得最后一份不可变配方，取消待发预览。WorkStore 以持久 `work.path` 为输入，加现有裁剪、调色和滤镜后生成独立私有 JPEG。原生会后置处理拍立得白边，因此拍立得 0% 仍有白边。连续拍立得编辑始终从原片开始，切回原色也从原片开始，新成片不带前一版的边框。原生 EXIF 转正、裁剪、调色、LUT、白边和 JPEG 输出顺序沿用既有协议。

回执核对作品、原片、renderId、滤镜 ID、版本/摘要、强度、调色和裁剪。仅有效输出更新当前作品，禁止复用原片路径或将缓存预览入库。失败保留原图、旧成片及草稿。导出逻辑无需修改，保存的新版成片只重置成片导出状态，原片 URI 保留，历史图库文件保留。同时保存仍按已有 URI 检查和补缺规则执行。

## 修改文件

- `lib/editor/photo_editor_page.dart`、`editor_controller.dart`、`editor_filter_catalog.dart`。滤镜工具、会话强度和预览状态。
- `lib/editor/edit_recipe.dart`、`editor_render_adapter.dart`、`lib/works/work_store.dart`。旧配方读取、正式回执验证和提交保护。
- `test/editor_draft_test.dart`、`test/work_export_options_test.dart`。滤镜交互、迟到响应和独立导出回归。
- `HANDOFF_A.md` 和本报告。

本轮复用正式 LUT、缩略图和 native 实现，未改原生接口。B 无需补充接口。

## 电脑端结果与安装包

| 检查 | 实际结果 |
| --- | --- |
| `flutter pub get` | 成功，依赖锁文件无变更 |
| `flutter analyze` | 无问题 |
| `flutter test` | 107/107 通过，比基线增加 3 项 |
| `gradlew.bat :app:testDebugUnitTest --rerun` | 59/59 通过，零失败、错误、跳过 |
| `flutter build apk --debug --no-pub` | 成功，本轮依赖已单独获取 |
| 资源校验 | 正式三个 LUT 各 4913 条，包内 LUT、四项缩略图和目录均与源码逐字节一致 |

模拟平台测试验证最后一笔强度立即保存、拍立得切回原色立即保存、迟到预览回执和离页清理。导出用合成 JPEG 验证五次不同配方均读取原片、原片字节保持一致，持久索引仍为一条作品，且原片导出 URI 保留。测试替身的 JPEG 用于文件与回执流程验证，设备上的白边像素、JPEG 颜色和图库写入等待真机确认。

安装包 `D:\ai-camera-mvp-backend\client\calibration\builds\w043b-2-debug.apk`，包名 `com.guangji.photoguide`，版本 `0.1.0 (1)`，minSdk 24，compileSdk 和 targetSdk 均为 36。Android Debug v2 签名验证通过，证书 SHA-256 与 W04.3b-1 一致，值为 `2fc779853744dcfdef9935fa78ceb536dcac057be43d96e32e79a4bbb4e202a1`。

APK SHA-256 为 `520C16FF4278198726379F0225CF529A52CE41B4B5F4AEEB4CD8DC88F76B44B9`。上版 `w043b-1-debug.apk` 的 SHA-256 仍为 `EAB2424CCD522BA59BC59EBCFF7455E586FA45DEF9750A1E825D090C8750411B`。构建、测试、资源核对和签名日志保存在同目录。

## 保存前自动化覆盖审计

表中“模拟”表示使用平台替身或模拟的原生回执。“否”包含 Dart 纯逻辑及真实桌面文件读写。真机列说明剩余的验证范围。

**测试索引（文件与实际用例名）**

- E1，`test/editor_draft_test.dart`，`catalog resolves legacy recipes and remembers exact per-filter strengths`
- E2，同上，`short landscape editor saves the last slider value before preview`
- E3，同上，`late previews cannot replace latest filter or survive page exit`
- E4，同上，`normalized color boundaries, tool retention, neutral reset and entry/original restore are distinct`
- E5，同上，`gallery detail enters editor, keeps tool values, and save writes only a draft`
- E6，同上，`Android back prompts only for changes, discard cannot be recovered, old photos still edit`
- E7，同上，`per-work draft persistence/reload does not create works or modify originals and capture metadata`
- E8，同上，`foreign request IDs and original references cannot overwrite another work draft`
- E9，同上，`committed edit recipe is read separately and is not overwritten by draft saving or discard`
- E10，同上，`old draft without a filter keeps crop and adjustments on reload`
- C1，`test/combined_edit_test.dart`，`commit isolation, reload, draft and old image protection: $failure`（含 none、render、mismatch、original、outside、params）
- C2，同上，`late capture render cannot replace a committed edit for the same work`
- X1，`test/work_export_options_test.dart`，`successive filters always use original bytes and only latest render state updates`

“新增自动化”包含 W04.3b-2 新增用例或为本阶段扩展的断言。“部分覆盖”明确保留缺少的环节。

| # | 场景 | 分类 / 用例 | 实际断言与边界 | 模拟 | 仍需真机 |
| --- | --- | --- | --- | --- | --- |
| 1 | 原色作品进入编辑 | 部分覆盖，E1/E6 | 旧无配方作品可进入，模型回原色。无显式原色拍摄记录入页断言 | 部分 | 相机拍摄后入页 |
| 2 | 胶片 37% 作品入页 | 部分覆盖，E1/E5 | 控制器从胶片 37.01% 初始化并精确恢复。页面覆盖胶片 37% 保存草稿，未覆盖胶片拍摄入页 | 部分 | 是 |
| 3 | CCD 82% 作品入页 | 新增自动化，E2 | 高清模拟保存 82% 后重进，滑杆恢复 82%。初始拍摄样本为 81.57% | 是 | 正式 JPEG 和拍摄后的 82% |
| 4 | 拍立得作品入页 | 部分覆盖，E1/E2 | 25% 配方解析、页面选择和调强度。无拍立得拍摄样本入页测试 | 部分 | 是 |
| 5 | 旧作品缺少滤镜 | 已有自动化，E6；新增 E1 | 旧作品进入、调整、独立退出，空配方解析为原色 | 部分 | 旧包真实数据升级 |
| 6 | 原色切胶片 | 新增自动化，E2 | 原色隐藏滑杆，切胶片后恢复 37% | 是 | 真实预览 |
| 7 | 胶片切 CCD | 新增自动化，E2 | 切到 CCD 后立即保存，回执和持久记录为 CCD 82% | 是 | 真实成片 |
| 8 | CCD 切拍立得 | 新增自动化，E2 | 重进 CCD 82% 后切拍立得 25%，通过滑杆更新 | 是 | 真实预览及白边 |
| 9 | 非原色切原色 | 新增自动化，E2 | 拍立得 25% 切原色，立即保存请求为 original / 0 | 是 | 验证无残留白边 |
| 10 | 0 / 37 / 82 / 100% | 新增自动化，E1/E2 | 两端钳位、37% 记忆和 82% 提交，保留非原色 0% 的 ID | 部分 | 边界真实效果 |
| 11 | 会话强度记忆 | 新增自动化，E1/E2 | 分别恢复胶片 37.01% 和 CCD 82%，原色往返后页面仍为胶片 37% | 部分 | 设备输入交互 |
| 12 | 换滤镜保留裁剪调色 | 新增自动化，E1/E5 | 控制器切滤镜保留 crop/exposure，草稿保留调节值和滤镜 | 部分 | 组合成片 |
| 13 | 调裁剪保留滤镜强度 | 新增自动化，E1 | 更新 crop 后仍为 CCD 82% | 否 | 裁剪手势与成片 |
| 14 | 恢复进入状态与原片 | 已有自动化，E4；新增 E1 | 完整进入配方恢复，恢复原片回全幅、中性和原色 | 否 | 恢复后的预览和 JPEG |
| 15 | 草稿保存后重载 | 新增自动化，E5/E10 | 新实例读出胶片 37%，缺滤镜旧草稿保留裁剪和曝光 | 部分 | 强停重启 |
| 16 | 放弃修改 | 已有自动化，E6/E9 | 返回提示、放弃后不恢复已撤销草稿，既有提交保留 | 部分 | Android 返回键交互 |
| 17 | 正式保存后重载 | 新增自动化，E2/X1 | 已提交强度重新入页，独立 WorkStore 读出最终原色配方 | 是 | 真机重启和 JPEG |
| 18 | 作品草稿隔离 | 已有自动化，E7/E8 | A 草稿不会出现在 B，拒绝跨作品 ID 或原片引用 | 否 | 强停与实际作品 |
| 19 | 拍摄配方保持不变 | 新增自动化，E2/X1；已有 E7/E9 | 拍摄 CCD 81.57% 独立于编辑 CCD 82%；记录保持原值 | 部分 | 捕获的真实 metadata |
| 20 | 更新同一件作品 | 新增自动化，X1 | 多次提交、重载仍只有一件作品 | 是 | 真机网格刷新 |
| 21 | 快切后迟到预览 | 新增自动化，E3 | 较早 CCD 预览晚于胶片返回，旧文件清理且胶片仍显示 | 是 | 设备渲染队列及耗时 |
| 22 | 调强度立即保存 | 新增自动化，E2 | 四款连续选择后，防抖完成前保存用最后的 CCD 82% | 是 | 实际成片 |
| 23 | 原生预览失败 | 新增自动化，E2 | 失败后显示“重试预览”，仍能正式保存；未断言点重试后恢复 | 是 | 真实失败及恢复 |
| 24 | 正式渲染失败留旧图与草稿 | 已有自动化，C1 | 模拟抛错或回执不匹配时保留旧引用、草稿和原片文件 | 是 | 低内存、存储与 JPEG 写入失败 |
| 25 | 防重复保存 | 已有自动化，C1 | 同作品并发两次 commit 只调用一次原生渲染 | 是 | 连点 UI |
| 26 | 退出后回调安全 | 新增自动化，E3 | 退出后完成拍立得预览，删除临时 JPEG，无已销毁页面更新 | 是 | 真机路由及前后台 |
| 27 | 至少三次编辑原片字节一致 | 新增自动化，X1 | 五次提交每次读取并比较合成原片的完整字节，重载后仍相同 | 是，文件字节比较真实 | 手机私有原片逐字节检查 |
| 28 | 每次正式渲染使用持久原片 | 新增自动化，E2/X1 | 每次检查 inputPath 都等于 work.path，包括连续拍立得和回原色 | 是 | Android 实际解码路径与结果 |
| 29 | 拍立得白边不叠加 | 仅源码审查，`CombinedRenderer.kt`；X1 部分验证输入隔离 | 组合原生代码按拍立得 ID 单次加边，测试有连续两次拍立得但输出是夹具 | 是，限 X1 | 白边像素、尺寸及切原色 |
| 30 | 换滤镜后原片、成片与导出状态 | 部分覆盖，X1 / C2 | 顺序编辑验证原片 URI 保留、旧导出回执不标记新版本、合并导出用最新文件。并发拍摄渲染与编辑渲染另由 C2 检验 | 是 | 实际 MediaStore 与并发流程 |

关于旧滤镜叠加，E2/X1 证明 Flutter 每次下发当前单一配方并使用同一持久原片输入。原生 JPEG 的颜色及拍立得白边只做源码核查，未以文件夹具替代视觉验收。

### 阻塞保存的并发问题

C2 控制同一作品的两次渲染回执顺序。先启动 CCD 编辑，再入队拍摄时的胶片渲染。CCD 成片先写入作品索引，随后胶片回执写回，重载发现 `committedRecipe` 仍记录 CCD，`renderedPath` 却从 `edited-ccd.jpg` 变成了 `capture-film.jpg`。两个 JPEG 使用合成夹具，断言直接检查重载后的索引，不依赖视觉判断。

`WorkStore.commitEdit` 和 `WorkStore.render` 使用独立任务表。后者在发起渲染之前读取作品，回执成功和失败分支更新索引时均未验证期间是否已生成新的正式编辑版。真实入口包括拍摄后的后台渲染，以及详情打开缺少成片的作品时发起的补渲染。若顺序吻合，详情和图库可能使用拍摄版文件，成片导出状态也可能被重置。此次复现未改写原片。设备上出现的频率及真实 JPEG 仍待确认。

依据本次保存要求，保留失败测试及现有开发修改，停止暂存、提交和推送。下一次修复应在作品索引写入队列内核对渲染任务对应的版本，保护已经成功的编辑结果，覆盖旧拍摄渲染成功和失败回写，再进行真机回归。

本轮静态分析无问题。Flutter 109 项，108 通过、1 失败，唯一失败为 C2。Android 原生重新执行 59/59 通过，零失败、错误或跳过。差异检查通过。本轮未重新打包，交付 APK 的 SHA-256 仍为 `520C16FF4278198726379F0225CF529A52CE41B4B5F4AEEB4CD8DC88F76B44B9`。通过单次代理参数只读核对 GitHub，远程 A 分支与本地仍同为 `572d239fe29fa2e184ca28ff14044586a0fdc3f0`。工作区包含之前未提交的开发成果和本轮测试、文档，暂存区为空。

上述为修复前审计记录。后续在 [W04.3b-2-R1](W04_3B_2_R1_RENDER_CONCURRENCY.md) 复现并修复该问题，保留原 C2 断言，并增加迟到成功、迟到失败、导出、缩略图和草稿的并发覆盖。R1 有独立安装包及验证记录。

## 真机待验

荣耀 X50i+（Android 14）覆盖安装本次 APK，保留旧作品。操作胶片 37% → CCD 82% → 胶片并核对 37%，随后选 CCD 82% 立刻保存。检查裁剪、调节值和成片。对同一作品连续保存拍立得两次，再设拍立得 0% 检查白边，最后切原色立刻保存，确认没有残留边框。关闭并重开应用，检查草稿与正式配方恢复、不同作品不串用，以及原片和成片仍可打开。先导出原片，再编辑生成新版本并选同时保存，核对仅新增新版成片。补测横竖屏、快速切换时的预览、真实 JPEG/EXIF、MediaStore 和内存。降采样、裁剪取整与 JPEG 压缩可造成细微差异，电脑端测试无法确认设备上的视觉一致性及耗时。
