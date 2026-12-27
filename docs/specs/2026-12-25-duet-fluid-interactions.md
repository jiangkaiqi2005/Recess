# 交互质感与动效/触觉升级规格（Duet 级灵动体验）

> [!WARNING]
> **已取代（Superseded）**：本规格为第一版初稿，已被 [2026-12-25-living-timetable.md](2026-12-25-living-timetable.md) 取代（最新架构实现见 [ADR 0004](../adr/0004-fluid-motion-and-native-haptics.md)）。以下内容仅作为历史记录保留，请勿作为实施依据。

日期：2026-12-25  
状态：已被取代（历史记录）

## 1. 目标与设计原则

解决 Recess 当前“功能完整但交互像一摊死水”的问题：在**保持单屏极简课表效率**与 **60/120fps 真机流畅度** 的前提下，参考 Claude Duet（录屏拆解）、Apple Fluid Interfaces、Things 3 与 Material 3 Expressive，建立一套统一的**物理弹簧动效 + Android 线性马达分层触觉 + 毛玻璃景深浮层**交互体系。

核心原则：
1. **克制灵动（Operate 模式）**：高频看课表场景下，空间位移使用轻微弹性快收敛弹簧（阻尼比 $\zeta \approx 0.79\text{–}0.84$），颜色/透明度/模糊使用临界平滑过渡（无震荡），不拖慢任何操作。
2. **空间因果与景深**：菜单和弹层不再是凭空出现的默认直角白框，而是背景柔和毛玻璃退后、内容从操作锚点错峰弹起，手指可直接扫选或 1:1 拖回。
3. **语义化分层触觉**：利用 Android 现代 `View.performHapticFeedback` 语义常量在线性马达上打出清晰的刻度感、轻击感、阈值卡顿感与成败脉冲，零额外权限、自动遵循系统总开关。
4. **性能红线不可妥协**：严禁对含大量中文的整页 `WeekView` 做连续 `Transform.scale`（避免 Impeller 字形图集重建掉帧）；`BackdropFilter` 仅用于非滚动的覆盖层/弹层背景；全套动效尊重 `MediaQuery.disableAnimationsOf(context)`。

---

## 2. 完整设计决策清单

### 顶层方向（已与用户确认）
- **Q1 结构边界**：保留单屏课表架构，将 Duet 的毛玻璃悬浮胶囊菜单、长按卡片浮起操作、景深弹层与触觉语言原生融入现有界面，不强行改为多 Tab 底栏。
- **Q2 物理调性**：克制灵动（Duet / Things 3 风格），轻弹性快收敛。
- **Q3 触觉路线**：在现有 `MainActivity.kt` 扩展轻量原生 `MethodChannel` 桥接 `View.performHapticFeedback`，低版本或测试环境自动回退 Flutter `HapticFeedback`；在设置页提供默认开启的「触感反馈」总开关。
- **Q4 景深与性能红线**：允许非滚动浮层/弹层使用有界 `BackdropFilter`；禁止整张 `WeekView` 连续缩放；不引入 `LayoutBuilder` 到 `WeekView`；不引入会阻断 `pumpAndSettle()` 或耗电的常驻 60fps 无限动画。
- **Q5 首期范围**：建立全应用统一底层底座（`AppMotion` / `AppHaptics` / 灵动基础组件），首期精雕**课表主页**与**课程编辑页**，设置/学期/导入/搜索页同步接入统一触感、流体弹层与流体路由转场。

### 模块级交互决策（D1–D6，按推荐定稿）
- **D1 顶栏双菜单（已确认）**：左顶栏「日期/查看周」（`Key('schedule-week-menu')`）与右顶栏「⋮」均升级为 **Duet 风毛玻璃悬浮胶囊菜单**——背景高斯模糊 + 锚点错峰弹簧展开 + 触发图标平滑旋转/变形（展开指示箭头翻转 / `⋮` 旋变 `×`）+ 同时支持「点开后点选」与「按住直接上下扫选（跨项触发 `SEGMENT_TICK` 刻度震动，松手执行）」。
- **D2 翻周联动与「回到本周」（已确认）**：
  - 翻周跨页触发 `AppHaptics.tick()` 刻度震动；
  - 顶栏「第 X 周」采用方向性滚轮切换动画（向后翻周向上滚入，向前翻周向下滚入）；
  - 翻离当前周时，副标题旁弹簧浮现一颗可点击的软底色胶囊 **`回第 X 周`**（带返回图标，零遮挡课表网格），点击触发 `AppHaptics.confirm()` 并平滑滑回当前周；周菜单内保留「回到本周」项。
- **D3 课程卡片按压与长按（推荐定稿）**：
  - 仅对**当前被按下的单张卡片**施加弹性微缩（`0.96`），零闲置卡片 `Ticker` 开销；
  - 点击抬起触发 `AppHaptics.tap()` 并打开景深课程详情弹层；
  - 长按触发 `AppHaptics.threshold()` 阈值震动，呼出 **Duet 风卡片长按毛玻璃浮层**：背景模糊，被按卡片以 1.04× 轻微抬升+柔和投影悬浮在原位上方，紧邻卡片弹簧错峰展开 3 个快捷胶囊（**编辑课程 / 复制课程 / 删除课程**，支持不松手直接扫选，也支持松手点选）。
  - 整周课色条同样具备按压微缩与轻触震动。
- **D4 周视图“此时此刻”生命力（推荐定稿）**：
  - 仅在 `isCurrentWeek == true` 时启用：
    1. 今天列星期表头的星期与日期文字采用主题色加粗标注（无圆角胶囊底色；2026-12-27 按用户要求由实心胶囊改回原版文字加粗）；
    2. 在今天列绘制一条极简的 **1.5dp 当前时间指示线 + 左侧 7dp 圆点**（由纯函数 `currentTimeOffsetY` 按 `sectionTimes` 与 `now` 精确映射，涵盖课中与课间，每分钟定时刷新，无 60fps 耗电循环）；
    3. 当前正在上的课（`CourseStatus.ongoing`）卡片增加柔和亮白细边与右上角 5dp 实心高亮小圆点，一眼识别此刻所在课程。
- **D5 景深底部弹层与「今日课程」修复（推荐定稿）**：
  - 统一 `showFluidModalBottomSheet`：定制弹簧入场曲线 + 与拖拽关闭进度 1:1 联动的柔和背景毛玻璃模糊（下拉时背景同步清晰化）+ 24dp 顶部圆角与深色模式微弱玻璃顶边 + 弹出轻触震动；内部仍包裹标准 `BottomSheet`，兼容高度自适应、拖拽关闭与弹层内 `SnackBar`。
  - 应用于「课程详情」「今日课程」「选周网格」「节次时间编辑器」「学期编辑」「节次模板」。
  - 「选周网格」新增轻触刻度震动，并用细环/标记区分「当前周」与「当前选中周」。
  - 「今日课程」修复时间列 `14:55-16:45` 折行问题（使用 `tabularFigures` 等宽数字 + `softWrap: false` + 合理列宽/布局），补上课程色点与微错峰入场。
- **D6 课程编辑页微交互与全应用流体转场（推荐定稿）**：
  - 星期 `ChoiceChip` / 周次 `FilterChip` 点击触发 `AppHaptics.tick()`；
  - 上课周次支持**按住横向/纵向滑动涂抹连续勾选/取消**（保持 `FilterChip` 结构与 `Consumer + select` 隔离，确保输入文本时 0 重建，每划过一周触发 `AppHaptics.tick()`）；
  - 卡片颜色点选带弹簧微放大（1.12×）+ 按压微缩 + `AppHaptics.tick()`；
  - 保存成功触发 `AppHaptics.confirm()`，表单校验失败或确认删除触发 `AppHaptics.reject()`；
  - [router.dart](file:///d:/Hormone/lib/app/router.dart) 所有次级路由升级为统一 `buildFluidTransitionPage`（弹簧减速水平共享轴滑入 + 下层微幅视差退后与极轻压暗，完整保留 Android 系统返回手势）。

---

## 3. 底层架构与文件规划

| 层级 | 文件路径 | 职责 |
| :--- | :--- | :--- |
| 原生触觉桥 | `native_templates/android/.../MainActivity.kt`（并同步到本机 `android/`） | 注册 `io.github.jiangkaiqi2005.recess/haptics`，调用 `decorView.performHapticFeedback` 按 API 级别映射 7 种语义触感 |
| 物理与动效令牌 | `lib/core/motion/app_motion.dart` | 弹簧参数（`springSnappy` / `springFluid` / `springGentle` / `springWeekPage`）、归一化 `SpringCurve`、时长常量与 `reduceMotion` 判断 |
| 流体路由转场 | `lib/core/motion/fluid_page_route.dart` | `buildFluidTransitionPage` 供 `go_router` 统一使用 |
| 语义触觉服务 | `lib/core/haptics/app_haptics.dart` | `tick` / `tap` / `toggle` / `threshold` / `confirm` / `reject` 静态接口 + 原生通道调用 + Flutter 兜底回退 + 开关门控 |
| 触感设置持久化 | `lib/features/settings/application/haptics_settings_provider.dart` | `hapticsEnabledProvider`（`SharedPreferences` 键 `haptics_enabled`，默认 `true`），由 `_AppEffects` 同步至 `AppHaptics.enabled` |
| 按压回弹容器 | `lib/core/widgets/tactile_press.dart` | `TactilePress`：按下弹簧微缩、抬起弹性回弹、可选轻触震动、尊重 `disableAnimations` |
| Duet 毛玻璃胶囊菜单 | `lib/core/widgets/glass_pill_menu.dart` | `GlassPillMenuTrigger` + `showGlassPillMenu` + `GlassPillMenuItem`：模糊背景、错峰弹簧展开、点击与长按扫选、高亮与跨项刻度震动、越界自动翻转 |
| 景深弹簧弹层 | `lib/core/widgets/fluid_bottom_sheet.dart` | `showFluidModalBottomSheet` + `FluidStaggeredReveal`：1:1 联动背景模糊的 `ModalBottomSheetRoute` 派生类 + 轻量列表微错峰 |
| 纯计算逻辑 | `lib/features/schedule/domain/schedule_helpers.dart` | 新增纯函数 `currentTimeOffsetY` 计算当前时刻在课表网格中的纵向像素偏移 |

---

## 4. Android 原生触觉映射表

通道名：`io.github.jiangkaiqi2005.recess/haptics`，方法：`play`，参数：`type: String`。

| `type` | API 34+ (Android 14+) | API 30–33 (Android 11–13) | API < 30 / Flutter 回退 |
| :--- | :--- | :--- | :--- |
| `tick` | `SEGMENT_FREQUENT_TICK` (27) | `CLOCK_TICK` (4) | `HapticFeedback.selectionClick()` |
| `tap` | `SEGMENT_TICK` (26) | `KEYBOARD_TAP` (3) | `HapticFeedback.lightImpact()` |
| `toggle_on` | `TOGGLE_ON` (21) | `KEYBOARD_TAP` (3) | `HapticFeedback.lightImpact()` |
| `toggle_off` | `TOGGLE_OFF` (22) | `CLOCK_TICK` (4) | `HapticFeedback.selectionClick()` |
| `threshold` | `GESTURE_THRESHOLD_ACTIVATE` (23) | `GESTURE_START` (12) | `HapticFeedback.mediumImpact()` |
| `confirm` | `CONFIRM` (16) | `CONFIRM` (16) | `HapticFeedback.mediumImpact()` |
| `reject` | `REJECT` (17) | `REJECT` (17) | `HapticFeedback.heavyImpact()` |

---

## 5. 验证计划

1. **新增单元测试与组件测试**：
   - `test/current_time_offset_test.dart`：覆盖课前、课中、课间、午休、最后一节后、缺失时间表等边界条件。
   - `test/app_haptics_test.dart`：验证通道分发、开关关闭静默、原生 `MissingPluginException` 自动回退 Flutter `HapticFeedback`、`hapticsEnabledProvider` 持久化。
   - `test/glass_pill_menu_test.dart`：验证点击展开/选中、按住扫选跨项触发刻度震动、松手取消与返回键关闭。
   - `test/course_edit_week_drag_test.dart`：验证上课周次按住滑动涂抹连续勾选/取消及不破坏文本输入零重建约束。
   - 更新受交互升级影响的既有测试（`schedule_screen_chrome_test.dart`、`current_week_flow_test.dart`、`perf_regression_test.dart`），并新增「回本周胶囊直达」「课程卡片长按弹出快捷胶囊菜单（编辑/复制/删除）」「今日课程时间不折行」等回归断言。
2. **全量门控**：
   - `flutter analyze --fatal-infos --fatal-warnings` 零告警零提示；
   - `flutter test` 全量通过；
   - `flutter build apk --debug` 验证 Android 原生 Kotlin 模板代码编译通过。
