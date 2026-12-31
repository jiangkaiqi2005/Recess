# 课表物理弹簧动效、液态玻璃悬浮层、静态模糊与原生触觉架构

Recess 课表页采用「一切从手指下长出来」的交互体系（见 [2026-12-25-living-timetable.md](../specs/2026-12-25-living-timetable.md)）：所有空间变形都从触发元素原地长出、随时可打断反向并继承实时速度，同时配备跨厂商稳定的 Android 原生分层触觉、`StaticBlurBackdropHost` 一次性静态背景景深，以及面向课表主页 5 类悬浮控件与浮层的统一 `LiquidGlassSurface` 受控液态玻璃层；课表网格（`WeekView`）与课程卡片始终保持实色零实时模糊、零 `LayoutBuilder` 且静止零活动 `Ticker`，不触发中文字形图集重建掉帧，且不申请运行时敏感权限。

## Decision

1. **真实 `SpringSimulation` 七令牌、连续重设目标追踪器与速度继承可打断原则（`lib/core/motion/app_motion.dart`）**
   - 严禁把弹簧包装成固定时长的 `Curve`（已彻底废弃第一版 `SpringCurve`），避免中途反向跳变。
   - 全部空间位移、缩放与变形由 `SpringDescription.withDurationAndBounce` 驱动无界 `AnimationController` 或连续单 `Ticker` 的 `SpringTracker`（高频跟手目标更新不重启 `Ticker`，杜绝每帧归零停滞），切换目标时直接继承当前位置与实时速度；静止时零活动 `Ticker`；开启系统「移除动画」时直接落到终值并保留必要淡变。
   - 七个统一物理令牌：`settle`（360 ms / 0，点击触发，无过冲）、`fling`（420 ms / 0.32，单日缩放/回弹等松手落位带速度）、`pageFling`（360 ms / 0.205，翻周松手落位专用，正常力度 800–1600 dp/s 过冲收敛在 1%–2% 页宽，并由 `_SingleOvershootPageSimulation` 在过冲峰值处以 C¹ 连续切换临界阻尼 `exit` 收敛，杜绝尾帧 < 1 dp 二次下冲重挂载离屏周 30 张卡片）、`pop`（300 ms / 0.12，胶囊展开与按压松手）、`grow`（280 ms / 0，按钮长成整页）、`exit`（200 ms / 0，收起退场）、`track`（160 ms / 0，气泡/鱼眼/按压跟手追踪）。

2. **跨厂商原生分层触觉六语义与节流冷却（`MainActivity.kt` + `NativeHaptics.kt` + `lib/core/haptics/app_haptics.dart`）**
   - 通过 `io.github.jiangkaiqi2005.recess/haptics` 分发至 `AndroidNativeHaptics`（声明普通安装期权限 `android.permission.VIBRATE`，无运行时弹窗）；非 Android 或测试环境回退至 Flutter `HapticFeedback`。
   - 跨厂商多级路由（`NativeHapticsPlanner`）：
     - **小米（HyperOS）/ OPPO·一加（ColorOS）/ 魅族（Flyme）/ Pixel 等**：系统触感开启（检查 `HAPTIC_FEEDBACK_ENABLED` 及 Android 13+ `haptic_feedback_intensity`）且未明确上报无预设效果（API 30+ 仅全部返回 `VIBRATION_EFFECT_SUPPORT_NO` 时跳过，旧 HIDL HAL 返回 `SUPPORT_UNKNOWN` 如一加 8 仍保留原生路径）时，优先调用 `decorView.performHapticFeedback(constant, FLAG_IGNORE_VIEW_SETTING)` 保留原厂线性马达调校；六个语义按 API 分级映射为 `tick`（API 34+ `SEGMENT_TICK` / 33− `CLOCK_TICK`）、`press`（全版本 `KEYBOARD_TAP`）、`open`（`LONG_PRESS`）、`grab`（API 34+ `DRAG_START` / 33− `LONG_PRESS`）、`success`（API 30+ `CONFIRM` / 29− `KEYBOARD_TAP`）、`error`（API 30+ `REJECT` / 29− `LONG_PRESS`）。若 `performHapticFeedback` 返回 `false`、系统触感关闭（应用内开关仍开启）或遇无预设效果低端机（`mSupportedEffects=[]`），自动降级至 `Vibrator` 通道（系统触感关闭时标 `USAGE_MEDIA` 以响应应用内开关），不再静默失败。
     - **vivo / iQOO（OriginOS / FuntouchOS）**：OriginOS 上 `KEYBOARD_TAP` / `VIRTUAL_KEY`、`Composition` 原语与标准 `Prebaked` 会在多款机型静默丢失，且 `USAGE_UNKNOWN` 被拒为 `ignored_missing_permission`、系统默认关触摸反馈时 `USAGE_TOUCH` 被拒为 `ignored_for_settings`。因此跳过上述不可靠通道，直接经 `Vibrator` 下发带显式 `VibrationAttributes.USAGE_MEDIA`（API 33+）/ `AudioAttributes.USAGE_MEDIA`（API 24–32）的分级短脉冲/波形（线性马达 14–34 ms / 振幅 140–255，转子马达 28–70 ms），服务不可用或异常时再兜底 OriginOS 实测可用的 `CONTEXT_CLICK` / `LONG_PRESS`。
     - **华为（HarmonyOS）/ 荣耀（MagicOS）/ 三星（One UI）**：跳过不稳定的 `performHapticFeedback` 与粗粒度 `createPredefined`（避免 `press`/`open`/`success` 坍缩为同一 `EFFECT_CLICK`），按 `Composition` 原语（API 30+ 确认支持时）→ 按马达振幅校准的六档定时脉冲/波形依次派发，系统触感开时标 `USAGE_TOUCH`、关时标 `USAGE_MEDIA` 以响应应用内开关；明确无马达设备（平板 `hasVibrator() == false`）静默返回。
   - `HapticThrottle` 强制 `tick` 最小间隔 40 ms，`open`/`grab`/`success`/`error` 强震后 80 ms 内屏蔽 `tick`，防止高频刻度打断强震动；所有震动统一经 `AppHaptics` 派发并受「触感反馈」总开关控制。
   - 交互入口语义约定：底栏点击与指示器拖动跨段、开关、手指点按网格课程卡片或整周课色条打开详情（`handleTapCourse` / `_AllDayCourseBarState._handleTap`）、点课表顶栏「设置」图标、点设置页可点选项行均触发一次 `press`；长按课程卡片只走 `grab` 不在松手补 `press`；搜索结果程序化打开详情、点搜索图标、关闭浮层、删除确认框均静默。

3. **一次性静态背景景深 + 受控液态玻璃悬浮层边界修订（`static_blur_backdrop.dart` + `liquid_glass_surface.dart` + `liquid_glass_tokens.dart` + `shaders/liquid_glass.frag`）**
   - **全屏静态景深背景（`StaticBlurBackdropHost` / `StaticBlurBackdrop`）**：浮层（胶囊菜单、课程详情卡片）打开前对包住顶栏、课表网格与悬浮底栏的 `RepaintBoundary` 以低像素比（0.33）同步 `toImageSync` 截屏一次，并用 `PictureRecorder` 离屏模糊（`sigma 5`）一次生成静态 `ui.Image`，作为 `RawImage` + 主题压暗（浅色 17%、深色 40%）淡入；截图失败或无宿主时静默退化为纯压暗。`StaticBlurBackdrop` 自身严格零 `BackdropFilter`，且打开浮层时底栏随课表网格一并退入该静态模糊与压暗层下方。
   - **局部修订（Spec #19，将原「全仓零实时 `BackdropFilter`」调整为有边界的悬浮层例外）**：**课表网格（`WeekView`）与全部课程卡片严禁使用实时模糊、零 `LayoutBuilder`、零静止活动 `Ticker`**；仅允许课表主页 5 类悬浮控件与浮层——① 底部双段导航胶囊（取消后方 88% 淡出遮罩）、② 顶栏右侧搜索/设置胶囊、③ 周标尺及悬浮气泡、④ 标题与课程卡片胶囊菜单、⑤ 课程详情卡片正文（普通课与整周课共用）——经核心统一组件 `LiquidGlassSurface` 使用受控实时 `BackdropFilter` / Impeller `ui.ImageFilter.shader`，禁止各业务页面散落手写模糊或高光参数。
   - **按信息密度三级光学档位与 `BackdropGroup` 共享**：`capsule`（底栏、顶栏胶囊、菜单胶囊，低模糊高通透 + Capsule SDF 边缘透镜折射 + 双弧镜面高光环）、`regularRuler`（周标尺与气泡，`.regular` 护眼衬底 + 边缘曲率折射）、`thickDetail`（课程详情卡片正文，82%–88% 高可读厚磨砂 + 镜面高光倒角边，显式禁用边缘透镜位移以免扭曲正文）。同层互不重叠的多颗悬浮胶囊（胶囊菜单多项、周标尺与气泡）经 `BackdropGroup` 共享单次 backdrop 读取；在局部透明淡入/退场期间自动暂停实时 `BackdropFilter`，避开 `OpacityLayer` `saveLayer` 隔离。
   - **解除一加 8 90 Hz 硬性阻塞并强制保留三级自动降级**：解除早期「以一加 8 90 Hz 为上限禁止任何悬浮面使用实时玻璃滤镜」的硬性阻塞，以现代 Impeller 机型作为液态玻璃体验基准，同时强制保留运行期三级自动降级——系统开启高对比度或减弱透明度时降级为 `accessibilitySolid`（高对比不透明表面 + 清晰边框，全页零 `BackdropFilter`）；非 Impeller / 着色器未就绪或 `thickDetail` 档自动走 `frostedFallback`（有界高斯磨砂 + 提饱和 + 镜面高光边）；Impeller 就绪且允许折射时启用 `liquidShader`。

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
- **全屏压暗层使用逐帧 `BackdropFilter` 模糊 vs 仅 5 类悬浮面受控使用统一液态玻璃**：全屏浮层背景景深若用逐帧 `BackdropFilter`（且放进 `Opacity` 内会触发 `saveLayer` 隔离）开销高且易失效，因此背景景深继续维持一次低分辨率离屏静态模糊；而课表主页 5 类面积受控的悬浮控件与浮层经统一 `LiquidGlassSurface` + `BackdropGroup` + 三级自动降级启用液态玻璃，解除一加 8 90 Hz 硬性阻塞的同时保住 `WeekView` 与课程卡片零实时模糊底线。
- **仅使用 `View.performHapticFeedback` 或 Flutter 内置 `HapticFeedback`**：实测在 vivo/iQOO（OriginOS）、华为（HarmonyOS）、荣耀（MagicOS）、三星（One UI）及 `mSupportedEffects=[]` 的低端机型上大量常量会静默无振；改用普通 `VIBRATE` 权限（无运行时弹窗）+ 厂商分级路由后，既保留小米/ColorOS 等原厂手感，又保证全机型稳定出振。
- **给整张 `WeekView` 做 `Transform.scale` 或引入 `LayoutBuilder`**：一加 8 真机实测会引发 Impeller 中文字形图集反复重建与大量卡片重建，已由 `CustomMultiChildLayout` + `SnapshotWidget` 替代。

## Consequences

- 仅声明普通安装期权限 `android.permission.VIBRATE`（无运行时敏感弹窗），所有震动统一受应用内「触感反馈」开关控制，并在无马达设备与测试环境透明处理。
- **`native_templates/android/` 与本机 `android/` 双同步约束**：`MainActivity.kt`、`NativeHaptics.kt` 与 `AndroidManifest.xml`（含 `VIBRATE` 权限与 `enableOnBackInvokedCallback="true"`）均以 `native_templates/android/` 为源码真源，任何修改必须同步到已生成的本地 `android/` 目录并保持逐字节一致。
- 后续扩展课表交互必须守住以下红线：**课表网格（`WeekView`）与课程卡片零实时 `BackdropFilter`、零 `LayoutBuilder` 与零整页缩放/`Opacity`**；静态背景景深（`StaticBlurBackdrop`）保持零 `BackdropFilter`；仅课表主页 5 类悬浮控件与浮层允许经统一 `LiquidGlassSurface` 使用受控实时 `BackdropFilter` / Impeller `ui.ImageFilter.shader`（同层互不重叠多胶囊共享 `BackdropGroup`），并强制保留无障碍高对比/减弱透明度零 `BackdropFilter` 降级与非 Impeller 自动降级；整页缩放必须经 `SnapshotWidget`；所有空间动画走真实 `SpringSimulation` 且静止零活动 `Ticker`；`AppBar` 保持 `automaticallyImplyLeading: false` 并用 `ModalRoute.registerPopEntry` 管理返回键。
