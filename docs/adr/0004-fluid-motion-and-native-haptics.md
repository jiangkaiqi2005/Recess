# 课表物理弹簧动效、静态模糊与原生触觉架构

Recess 课表页采用「一切从手指下长出来」的交互体系（见 [2026-12-25-living-timetable.md](../specs/2026-12-25-living-timetable.md)）：所有空间变形都从触发元素原地长出、随时可打断反向并继承实时速度，同时配备 Android 线性马达分层触觉与零 `BackdropFilter` 静态景深，确保在 Impeller（以一加 8、Android 13、90 Hz、30 门课为基准）上不触发中文字形图集重建掉帧，且不申请敏感权限。

## Decision

1. **真实 `SpringSimulation` 七令牌与速度继承可打断原则（`lib/core/motion/app_motion.dart`）**
   - 严禁把弹簧包装成固定时长的 `Curve`（已彻底废弃第一版 `SpringCurve`），避免中途反向跳变。
   - 全部空间位移、缩放与变形由 `SpringDescription.withDurationAndBounce` 驱动无界 `AnimationController`，切换目标时直接继承当前位置与实时速度；静止时零活动 `Ticker`；开启系统「移除动画」时直接落到终值并保留必要淡变。
   - 七个统一物理令牌：`settle`（360 ms / 0，点击触发，无过冲）、`fling`（420 ms / 0.32，单日缩放/回弹等松手落位带速度）、`pageFling`（360 ms / 0.205，翻周松手落位专用，正常力度 800–1600 dp/s 过冲收敛在 1%–2% 页宽，并由 `_SingleOvershootPageSimulation` 在过冲峰值处以 C¹ 连续切换临界阻尼 `exit` 收敛，杜绝尾帧 < 1 dp 二次下冲重挂载离屏周 30 张卡片）、`pop`（300 ms / 0.12，胶囊展开与按压松手）、`grow`（280 ms / 0，按钮长成整页）、`exit`（200 ms / 0，收起退场）、`track`（160 ms / 0，气泡/鱼眼/按压跟手追踪）。

2. **原生 `HapticFeedbackConstants` 六语义与节流冷却（`MainActivity.kt` + `lib/core/haptics/app_haptics.dart`）**
   - 通过 `io.github.jiangkaiqi2005.recess/haptics` 调用 `decorView.performHapticFeedback`，零 `VIBRATE` 权限，自动遵循系统触感开关；低版本、非 Android 或测试环境回退至 Flutter `HapticFeedback`。
   - 六个语义及 Android API 分级映射：`tick`（API 34+ `SEGMENT_TICK` / 33− `CLOCK_TICK`）、`press`（全版本统一 `KEYBOARD_TAP`：原 `GESTURE_END` 在 HyperOS 4 仅为与 `tick` 同档的极轻 `TICK`、在 ColorOS 13 上不振，已弃用）、`open`（全版本 `LONG_PRESS`）、`grab`（API 34+ `DRAG_START` / 33− `LONG_PRESS`）、`success`（API 30+ `CONFIRM` / 29− `KEYBOARD_TAP`）、`error`（API 30+ `REJECT` / 29− `LONG_PRESS`）。
   - `HapticThrottle` 强制 `tick` 最小间隔 40 ms，`open`/`grab`/`success`/`error` 强震后 80 ms 内屏蔽 `tick`，防止高频刻度打断强震动；所有震动统一经 `AppHaptics` 派发并受「触感反馈」总开关控制。
   - 交互入口语义约定：底栏点击与指示器拖动跨段、开关、手指点按网格课程卡片或整周课色条打开详情（`handleTapCourse` / `_AllDayCourseBarState._handleTap`）、点课表顶栏「设置」图标、点设置页可点选项行均触发一次 `press`；长按课程卡片只走 `grab` 不在松手补 `press`；搜索结果程序化打开详情、点搜索图标、关闭浮层、删除确认框均静默。

3. **一次性静态模糊背景，全仓零 `BackdropFilter`（`lib/core/widgets/static_blur_backdrop.dart`）**
   - 浮层打开前通过 `StaticBlurBackdropHost` 对课表 `RepaintBoundary` 以低像素比（0.33）同步 `toImageSync` 截屏一次，并用 `PictureRecorder` 离屏模糊（`sigma 5`）一次生成静态 `ui.Image`，作为 `RawImage` + 主题压暗（浅色 17%、深色 40%）淡入；截图失败或无宿主时静默退化为纯压暗，全仓零 `BackdropFilter`。

4. **按钮/胶囊/卡片长成整页与 Android 14+ 预测式返回（`lib/core/motion/page_morph.dart` + `AndroidManifest.xml`）**
   - `PageMorphCoordinator` 与 `go_router` 的 `state.extra` 解耦，在二级页进出时经 `MorphPageRoute` 驱动等比缩放；缩放全程启用 `SnapshotWidget`（动画期开、静止期关），规避 Impeller 缩放大量中文文本反复重建字形图集。含 WebView 的 `/import/webview` 及二级进三级页面保持平台默认转场。
   - 清单 `<application>` 声明 `android:enableOnBackInvokedCallback="true"`，`MorphPageRoute` 借助 `WidgetsBindingObserver` 承接 Android 14+ 预测式返回进度（缩至 0.90 + 28 dp 圆角，提交无缝衔接 `exit`，取消弹回全屏，并严格尊重 `PopScope`）。

5. **七列单日变形、路由级胶囊宿主与零标题位移返回键**
   - 整周放大到单日由 `ScheduleZoomController` 持有唯一连续数值 `zoom` 与 `day`，七列变形走 `CustomMultiChildLayout`（`relayout` 监听弹簧），`WeekView` 零 `LayoutBuilder`、零整页缩放/`Opacity`，宽版卡片仅在 `|index - focus| < 1.5` 的列挂载，实现 30 门课翻周、单日放大缩小、标尺滑动全过程零卡片逐帧重建。
   - 胶囊菜单挂载在路由级 `GlassPillMenuHost`（位于 `StaticBlurBackdropHost` 之上、同一路由子树之内），既避免 `Navigator.push` 打断 280 ms 长按不松手直接扫选，又保证 `growsIntoPage: true` 推入 `MorphPageRoute` 时新页面在 `_RenderTheater` 中恒定绘制于菜单与模糊层之上。
   - 添加与导入收纳进左上角标题周菜单前三项（底栏仅保留水平居中的 `192×56` 双段胶囊，不渲染 `+`，周标尺展开也不含加号吸收图形）：`手动添加` 与 `文件导入` 以 `growsIntoPage: true` 从选中胶囊长成 `/course/edit`、`/import` 并返回缩回标题菜单锚点（锚点带同源标题内容、底色与 AppBar 一致、圆角 0，保证末段文字原位交接无空白块跳变）；`教务系统导入` 走平台默认转场进入 `/import/webview`。
   - 课表顶栏固定 `AppBar(automaticallyImplyLeading: false)`，菜单、标尺与单日态统一通过 `ModalRoute.registerPopEntry`（`ModalBackPopEntry`）拦截返回键，绝不写入 `LocalHistoryEntry`，确保任何浮层开关全过程不长出返回箭头且标题零位移。

## Considered Options

- **继续使用归一化 `SpringCurve` 与自定义横移路由**：固定时长曲线无法在动画中途继承速度反向，打断必跳变；自定义横移路由还破坏 Android 14+ 系统预测式返回，已废弃删除。
- **使用逐帧 `BackdropFilter` 模糊**：放在 `Opacity` 内无效，逐帧改模糊半径在低中端 GPU 上耗时高；改为一次低分辨率离屏静态模糊后，帧耗时与纯图淡入相当。
- **仅使用 Flutter 内置 `HapticFeedback` 或 `VibrationEffect.Composition`**：前者缺少现代线性马达分级语义，后者需申请 `VIBRATE` 权限且各厂商振幅调校成本高。
- **给整张 `WeekView` 做 `Transform.scale` 或引入 `LayoutBuilder`**：一加 8 真机实测会引发 Impeller 中文字形图集反复重建与大量卡片重建，已由 `CustomMultiChildLayout` + `SnapshotWidget` 替代。

## Consequences

- 原生触觉通道不新增任何敏感权限，天然遵循系统触感开关并在测试/老系统透明回退。
- **`native_templates/android/` 与本机 `android/` 双同步约束**：`MainActivity.kt`（原生触觉通道）与 `AndroidManifest.xml`（`enableOnBackInvokedCallback="true"`）均以 `native_templates/android/` 为源码真源，任何修改必须同步到已生成的本地 `android/` 目录并保持逐字节一致。
- 后续扩展课表交互必须守住以下红线：全仓零 `BackdropFilter`、`WeekView` 零 `LayoutBuilder` 与零整页缩放/`Opacity`、整页缩放必须经 `SnapshotWidget`、所有空间动画走真实 `SpringSimulation` 且静止零活动 `Ticker`、`AppBar` 保持 `automaticallyImplyLeading: false` 并用 `ModalRoute.registerPopEntry` 管理返回键。
