# Spec：基于 `/code-simplification` 的全仓代码精简

> 状态：**批次 1–6（全部 48 个文件）已落地并通过验证**。
> 基线：`develop @ 68a6e66`（939/939 Dart 测试通过，`flutter analyze --fatal-infos --fatal-warnings` 零问题）。
> 验证结果：`flutter analyze --fatal-infos --fatal-warnings` 0 issues；`flutter test` 939/939 通过（零测试文件修改）；6 个修改的原生 Kotlin 模板文件已逐字节同步至 `android/` 且 `:app:testDebugUnitTest` 48/48 通过；已完成双轴 `/code-review` 并修复全部检出项后复跑全绿；本机未安装 Python 解释器，`scripts/test_prepare_update_manifest.py` 未能在本地运行。

## Problem Statement

本次按 `.agents/skills/code-simplification/SKILL.md` 对仓库全部 **128 个非生成源码文件**（`lib/` 112 个 Dart、`shaders/` 1 个 GLSL、`native_templates/android/` 11 个 Kotlin、`scripts/` 4 个脚本）做了完整审查：

- 其中约 **80 个文件已足够简洁**，按「不为了精简而精简」原则保持不动。
- 其余 **48 个文件**存在四类高价值、行为等价的复杂度积压：
  1. **残留死代码与冗余封装**：如未读取的 `GlobalKey`（`_itemKeys`/`pillBoxKey`）、已删按钮残留的 `pressedScale` 与单子 `Row`、未使用的参数/常量/getter、多余的 SQL 查询与 `OverlayEntry` 生命周期布尔标记。
  2. **跨函数/跨分支重复逻辑**：如 29 处重复的 alpha 钳制缩放、4 处预测式返回状态重置、多处重复的弹窗/胶囊/卡片/JSON 解析样板。
  3. **深层嵌套与多层嵌套三元**：如 3–4 层嵌套三元表达式、5–11 层嵌套的巨型 `build()` 与状态机方法。
  4. **过长多职责函数**：如 120–374 行的单体 `build()` / `parse()` / `download()` / `performLayout()`，将状态派生、事件回调、子区域布局混在一起。

## 实施原则

1. **行为完全等价**：严格遵守 `/code-simplification` 原则 1，**不修改现有测试断言以凑通过**；以现行代码与现有测试为真源（旧 ADR 若与现行代码不一致，不盲从过时 ADR，但必须通过 Chesterton's Fence 守住真实的运行时性能与测试契约）。
2. **分批增量验证**：每批单独修改并跑通验证门禁后再进入下一批，禁止跨批次混改；单次工具写入控制适中篇幅。
3. **项目约定不变**：Material 组件统一从 `package:material_ui/material_ui.dart` 导入；Drift 实体沿用 `as db` 前缀；`native_templates/android/` 任何修改必须逐字节同步至 `android/`。

## 批次总览

| 批次 | 范围 | 文件数 | 风险 | 状态 |
|---|---|---|---|---|
| 1 | `lib/core/` 基础模块 + `lib/data/` | 12 | 低 | **已完成并验证** |
| 2 | 核心动效与液态玻璃（`page_morph`、`glass_pill_menu`、`liquid_glass_surface`） | 3 | 低 | **已完成并验证** |
| 3 | 课表壳层与缩放控制（`schedule_screen`、`schedule_bottom_bar`、`schedule_zoom_controller`、`week_ruler_math`） | 4 | 低 | **已完成并验证** |
| 4 | 课表三大重视图（`week_view`、`course_detail_sheet`、`week_ruler_overlay`） | 3 | 低–中 | **已完成并验证** |
| 5 | 课程编辑与导入（`features/course`、`features/import`） | 12 | 低 | **已完成并验证** |
| 6 | 设置、学期、更新、原生 Android 与脚本 | 14 | 低 | **已完成并验证** |

## 统一验证门禁

每批完成后执行：

```bash
flutter analyze --fatal-infos --fatal-warnings
flutter test
```

批次 6 额外执行：
- 将修改的 `native_templates/android/` 文件逐字节同步至 `android/` 对应路径；
- 原生单测：`./gradlew :app:testDebugUnitTest`（在 `android/` 下）；
- 脚本单测：`python -m unittest scripts/test_prepare_update_manifest.py`。

---

## 批次 1：`lib/core/` 基础模块 + `lib/data/`（已完成）

已在工作区落地并通过 `flutter analyze --fatal-infos --fatal-warnings`（0 issues）与 `flutter test`（939/939 全绿）：

- `lib/data/repositories/backup_repository.dart`：拆分 `BackupFile.parse` 为 `_parseSemester` / `_parseCourses` / `_parseFullWeekCourses`；用 `is! Map<String, dynamic>` 去掉多余强转；`exportJson` 直接构造 `semesterEntries`。
- `lib/core/theme/liquid_glass_tokens.dart`：新增 `_selectByModeAndTheme` 消除 8 处嵌套三元，收敛 `capsule`/`regularRuler` 公共镜面与描边令牌及 `borderColor` 构造。
- `lib/data/app_database.dart`：`seedDefaultSemester()` 合并多余的 `isActive` 查询为单次 `select(semesters)..limit(1)`，去掉 `now.weekday - DateTime.monday` 多余的 `% 7`。
- `lib/core/models/course_platform.dart`：抽出 `_parsePlatformItem`，消除 3 层嵌套与重复的空 URL 判断。
- `lib/core/haptics/app_haptics.dart`：`HapticThrottle.shouldPlay` 提前返回 + `_withinCooldown` 消除重复冷却窗口判断。
- `lib/core/constants/app_constants.dart`：删除未使用的死常量 `appName`。
- `lib/core/widgets/tactile_press.dart`：删除未生效的 `_nudgeVersion` / `_version` / `_velocity` / `_handledNudgeVersion` 版本号机制；`_TactilePressState` 抽出 `_releasePress()`。
- `lib/core/widgets/static_blur_backdrop.dart`：抽出 `_readyBoundary()` 消除重复的边界查找与就绪校验。
- `lib/data/repositories/semester_repository.dart`：抽出 `_findActiveSemester()`，统一改用 `.getSingleOrNull()`。
- `lib/core/utils/week_calculator.dart`：`clampWeek` 嵌套三元改为 `week.clamp(1, lastWeek)`。
- `lib/data/mappers.dart`：去掉 `_weeksFromCsv` 多余 `.where((e) => e.isNotEmpty)` 及 `CourseDomainMapper` 多余 `weeks.isEmpty ? '' :`。
- `lib/core/motion/app_motion.dart`：删除 `SpringTracker` 未使用的 `_vsync` 字段。

---

## 批次 2：核心动效与液态玻璃（已完成）

### 2.1 `lib/core/widgets/glass_pill_menu.dart`

- **删除死 `GlobalKey` 与冗余包裹（`:1026-1030, 1567-1568, 1612, 1626, 1732-1756`）**：删除从未读取的 `_itemKeys` 与 `pillBoxKey`；在 `_SpringGlassPill` 中把 `key: pillItemKey` 直接挂到 `Semantics`，去掉外层冗余 `KeyedSubtree` 与 `SizedBox(height: kGlassPillHeight)`（**必须保留内层 `Container(height: kGlassPillHeight, foregroundDecoration: hoveredDecoration)`**，`test/page_morph_test.dart:565, 671` 依赖 `find.byType(Container)`）。
- **删除死参数 `GlassPillMenuTrigger.pressedScale`（`:15, 680-845`）**：全仓零调用方（原底栏 `+` FAB 残留），删除 `pressedScale`、`_pressed`、`_setPressed`、`PressScaleSpring` 分支、`onTapDown/Cancel/Up` 与未用导入 `tactile_press.dart`；保留 `instance.onTap = () => _open(fromLongPress: false)`。
- **消除深嵌套与 3–4 层嵌套三元（`:127-235, 1651-1693`）**：为 `_SpringGlassPill` 抽出 `_resolveHoverTintOverlay` 与 `_resolveHoveredDecoration`；为 `buildGlassPillContent` 抽出 `_resolvePillForegroundColor` 与 `_buildPillLeadingIcon`。
- **简化 `openGlassPillMenu` 生命周期（`:555-605, 655-657`）**：删除与 `cleanedUp`/`rootEntry` 冗余的 `rootEntryInserted`/`rootEntryRemoved`/`rootEntryDisposed` 及单次调用的 `completeClosed`（**严禁用 `re.mounted` 保护 `re.remove()`**，同帧取消测试 `glass_pill_menu_test.dart:538` 要求未挂载前也要移除）。
- **整理 `_GlassPillMenuOverlayState`（`:1306-1606`）**：抽出 `_clearPointerTracking()`、`Listener` 4 个具名指针回调、`_awaitTicker(TickerFuture)`（保持 `whenCompleteOrCancel` 语义，不可直接 `await TickerFuture`）、`_collapsePill` / `_schedulePillExitStaggers`；抽出共享 `_computeGlassPillScale(...)` 对齐命中与视觉缩放；`computePillMenuLayout`（`:346-366`）统一 3 处 `rawLeft.clamp(...).toDouble()`。

### 2.2 `lib/core/motion/page_morph.dart`

- **合并 4 处预测式返回重置（`:662-702, 773-840`）**：抽出 `_clearBackGestureState()` 供 `_onAnimationStatusChanged`、`handleCommitBackGesture`、`_abortBackGesture` 及 `handleCancelBackGesture` 回调复用（**禁止在 `handleStartBackGesture` 中调用**，中途重启必须维持 `_userGestureActive == true`，见 `page_morph_test.dart:1160`）。
- **拆分 187 行 `_MorphPageTransitionState.build()`（`:856-1044`）**：抽出 `_resolveFrame(...)` 与 `_buildAnchorOverlay(...)`（消除 `centerContent` 双分支重复的 `IgnorePointer` + `Opacity`），并提升 `borderRadius` 每帧只算一次；保持 `SnapshotWidget` 所在 `Stack` 槽位稳定不重建子页 `State`。
- **局部清理（`:486-558, 711-731`）**：`_syncSnapshotState` 改为单布尔表达式赋值；`_restoreOpaqueIfSettled` 拍平嵌套 `if`；`createSimulation` 将 `MediaQuery.sizeOf`/`Theme.of` 推迟至 `else` 回退分支。

### 2.3 `lib/core/widgets/liquid_glass_surface.dart`

- **抽取颜色透明度辅助（`:334-931` 29 处）**：新增文件私有 `Color _scaleAlpha(Color color, double factor)` 与 `_kCoolHighlightDark`/`_kCoolHighlightLight` 常量；`_LiquidGlassSpecularRimPainter.paint` 提升 `baseRRect` 只算一次。
- **拆分 135 行 `_LiquidGlassSurfaceState.build()`（`:227-479`）**：抽出 `_detachShaderCacheListener()`（消除 3 处重复）、私有 `_resolveMode(context, capability, variant)`（消除同一 `build` 内重复查 `LiquidGlassCapabilityScope.maybeOf`）、`_buildAccessibilitySolid` 与 `_buildFrostedBackdrop`。保留公开参数 `highContrastOverride` / `backdropKey` 及 `_RenderLiquidGlassShaderBackdrop` 着色器生命周期与 `bounded: true` 不动。

---

## 批次 3：课表壳层与缩放控制（已完成）

### 3.1 `lib/features/schedule/presentation/schedule_screen.dart`

- **拆分 337 行 `_ScheduleScreenState.build()`（`:433-769`）**：抽出 `_handleActiveSemesterChanged`、`_buildTitleMenu`、`_handleTitleMenuAction`、`_pushFromTitleMenuPill`（消除 `manualAdd` 与 `fileImport` 18 行完全重复的 `PageMorphCoordinator.stage` 块）与 `_buildWeekRulerOverlay`。保持 `ref.listen` 注册在 `active.isLoading` 早返回之前，且保持 `_TopActionsCapsule` 外层 `Builder` 位于 `StaticBlurBackdropHost` 与 `ScheduleAnchorScope` 内。
- **合并 3 处 `_syncingFromPageView` `try/finally`（`:301-327, 715-723`）**：抽出 `_syncSelectedWeekFromView(int week, int totalWeeks)` 供 `_handleZoomSyncPage`、`_handleRulerJumpToWeek`、`onPageChanged` 共用（`onPageChanged` 仍仅在周次变化时触发 `AppHaptics.tick()`）。
- **精简 `_ScheduleTitleContent`（`:177-216, 492-493, 1079-1226`）**：删去冗余参数 `weekSubtitle`（已传入 `now`，直接于 `AnimatedBuilder` 外计算一次避免每帧分配），并拆分 `_formatDaySubtitle` 与 `_buildTitleWidget`。
- **拍平 `_SingleOvershootPageSimulation.tryWrap`（`:1525-1587`）**：抽出 `_findFirstOvershootPeakTime(...)` 消除 4 层嵌套，数学计算逐位一致。
- **杂项（`:28-33, 646, 905-908`）**：去掉 `_openCourseSearch` 多余的 `WidgetRef ref` 参数；把相对导入统一为 `package:recess/...`。

### 3.2 `lib/features/schedule/presentation/schedule_bottom_bar.dart`

- **合并重复的分段行布局（`:667-701, 781-815`）**：抽出私有 `_DockSegmentRow` 供 `_RollingScheduleSegmentContentState._centeredRow` 与 `_RollingTodaySegmentContentState._centeredRow` 共用，保留原有 4 个 row `Key` 定位不变。
- **合并重复的标尺打开与快照逻辑（`:191-213, 242-263, 354-359`）**：抽出 `_captureDockSnapshot()` 与 `_openRulerFromSchedule({Offset? fingerGlobalPos})`。**关键顺序不变量**：`originWeek` 与 `_captureDockSnapshot()` 必须在 `widget.onPrepareOpenRuler()` **之前**执行（`week_ruler_test` S-10.4）。
- **精简 `buildScheduleDockIndicatorDecoration`（`:14-77`）**：先早返回 `!isGlass`，合并 `isGlass` 46 行重复 `BoxDecoration` 三元为单个构造。
- **删除残留单子 `Row`（`:435-456`）**：原底栏 `+` 按钮删除后的遗留单子 `Row`，让 `Padding` 直接包裹 `GestureDetector`（保留 `ExcludeSemantics`/`IgnorePointer`/`Opacity` 让长按识别器在标尺展开期间保持存活）。
- **合并分段样式解析（`:482-502, 566-585`）**：抽出 `_resolveSegmentStyle(...)` 消除 `_buildScheduleSegment` 与 `_buildTodaySegment` 19 行重复。

### 3.3 `lib/features/schedule/presentation/schedule_zoom_controller.dart`

- **拍平 87 行 `endDockDrag`（`:636-722`）**：先早返回 `_dockBlockedNoCurrentWeek`（消除无用 `resolveDockDragWantsToday` 调用），再反转 `if (!wantsToday)` 早返回以消除 3–4 层嵌套。
- **收敛 5 处 `_suppressPageSync` 与 4 处页码钳制（`:283-373, 459, 541, 611-617, 824-832, 965, 986`）**：新增 `_withoutPageSync(VoidCallback)`（保存/恢复前值支持重入）与 `int get _settledSlidePage`。
- **拆分 67 行 `exitToWeek`（`:520-586`）**：抽出 `_alignPageForExit(...)` 分离三种页码对齐策略。
- **死代码与冗余清理（`:135-136, 729-730, 859-870`）**：删除全仓零引用的 `double get day`；简化 `cancelDockDrag` 无意义的 `target` 中间变量；内联仅 2 处使用的透传包装 `_animateDayTo`。

### 3.4 `lib/features/schedule/domain/week_ruler_math.dart`

- **去重与消三元（`:29-43, 145-147`）**：`computeWeekCourseCounts` 用局部 `accumulate(List<int> weeks)` 合并普通课/整周课两份 7 行计数循环；`computeRulerBarGeometry` 嵌套三元改为 `_clampedEaseOutBack`。

---

## 批次 4：课表三大重视图（已完成）

### 4.1 `lib/features/schedule/presentation/week_view.dart`

- **拍平 `build()` 5 层嵌套与重复调用（`:308-405, 722-726`）**：新增 `static const _emptyWeekDays`（7 个空列表）、`_buildLoadFailedView()`；去掉 `_retryReload` 多余 `WidgetRef ref` 参数；用局部 `buildEmpty` / `buildGrid` 合并两份 11 参 `_buildGridBody` 调用。
- **整理 `_buildGridBody`（`:424-572`）**：将内联的 `handleTapCourse` 与 `handleLongPressCourse` 移出为 `_WeekViewState` 私有方法。
- **合并显示色与查课小重复（`:603-610, 1705-1726`）**：抽出 `_resolveCourseDisplayColor(...)` 供 `_openCourseQuickMenu` 与 `_DayColumnState._resolveLocalCourseAnchor` 共用，后者顺手抽出 `_findCourse(String id)`。
- **收敛 `_CurrentTimeIndicator.build`（`:2128-2319`）**：抽出 `_positionedIndicator(...)` 与共享 `narrowRow`。**关键不变量**：在仅周视图/仅单日视图分支必须保持 `ValueListenableBuilder` 在 `Positioned(key: Key('week-view-now-indicator'))` **外层**（隐藏时不挂载该 Key，见 `today_zoom_test`、`current_time_line_settings_test`）。
- **合并 `CourseCard.build` 重复的 `Semantics` 外壳（`:2682-2709`）**：两分支分别构建 `cardBody`，末尾统一包裹一次 `Semantics`。

### 4.2 `lib/features/schedule/presentation/course_detail_sheet.dart`

- **拆分 `_RenderCourseDetailCardBox`（`:141-156, 736-738, 1559-1858`）**：
  - 在 `_DetailCloseSession` 上新增 `fractionAt(double progress, {double max = 1.0})` 复用 4 处进度比计算；
  - 抽出 `_panelTop`、`_paintSlot`、`_hitTestSlot`（将 `hitTestChildren` 3 份 11 行重复压成 7 行）与 `_resolveAnimatedGeometry`（合并 `targetGone` 与 `!_hasOrigin` 两处缩淡逻辑）。
- **合并耦合可空字段（`:180-182, 252-262, 281-319`）**：`_CourseDetailRoute` 三个同步读写的 `_pendingDragClose*` 合并为单条 Dart 3 记录 `({Rect layoutRect, double scale, double normalizedVelocity})? _pendingDragClose`。
- **简化拖拽判断（`:464-495, 520-580`）**：新增 `bool get _canScrollBody`，合并 `dy > 0` 与 `else` 重复体，抽出 `_springDragBack({double velocity = 0.0})`。
- **局部清理（`:602-606, 653-657, 947-1059, 1930-1957`）**：抽出 `_courseDisplayColor`（**禁止替换为 `courseCardColor`**，避免额外自定义色压暗改变行为）；`_CourseDetailFooter` 用 `if (isGlass)` 替代 3 组嵌套三元；`_PlatformSection` 抽出 `_buildPlatformTile` 用局部 `url` 消除 5 处 `platform.url!`；局部绑定 `final c = course;` 消除 `as FullWeekCourse` 强转。

### 4.3 `lib/features/schedule/presentation/week_ruler_overlay.dart`

- **精简 `WeekRulerController`（`:163-543`）**：
  - 抽出 `_beginOpen(...)` 合并 `openFromLongPress` / `openPinned` ~25 行重复；
  - 抽出 `_rulerWidthFor(Size)` + `_weekAtGlobalX(double globalX, double rulerWidth)` 合并 4 处坐标换算；
  - `_commitWeekChange` 内部加 `if (week == _activeWeek) return;` 替代 7 处调用侧判重；
  - 抽出 `_pinOpenAndHideLens`、`_revertToOriginAndDismiss`、`_clearInteractionFlags`（`cancelDrag` 中严格保持 `_inCancelZone` 优先于 `!_trackingFinger`）；
  - `_syncActiveWeekFromLens()` 返回 `bool`，`_expandController` 直接监听 `_syncVisibilityNotifiers` 去掉单行透传 `_handleExpandTick`。
- **拆分 317 行 `WeekRulerOverlay.build`（`:601-918`）**：拆为 `_buildBackdropSlot`、`_buildRulerBarSlot`、`_buildBubbleSlot`（保持固定 `ValueKey('week-ruler-backdrop-slot')` 槽位与共享 `BackdropGroup`）。
- **精简 `_MorphingDockGhost` 与 `_WeekRulerBarsPainter`（`:935-1073, 1334-1406`）**：`scheduleIcon` 改为 `switch (dir)` + 共享 `buildSegment`；`_WeekRulerBarsPainter` 抽出 `_resolveBarColor` 并将循环不变量 `tickShadows` 提到 `for` 循环外减少逐帧分配。

---

## 批次 5：课程编辑与导入（已完成）

### 5.1 课程编辑（`lib/features/course/`）

- **`presentation/course_mini_timetable.dart:28-401`**：将 374 行 `build` 拆为 `_MiniWeekdayHeader`、`_FullWeekPreviewBar`、`_MiniTimetableGrid`（合并重复的 `rawTop` 计算）与 `_MiniStatusBanner`。**测试契约**：保留 `ref.watch(courseFormProvider.select(...))`；`Key('course-edit-day-$day')` 内不可含 `Container`/`DecoratedBox`；`course-edit-mini-col-$d` 与 `course-edit-fullweek-preview` 须保持 `Container`；`course-edit-live-block` 须保持 `DecoratedBox`。
- **`presentation/course_weeks_selector.dart:75, 84-354`**：将 271 行 `build` 拆为 `_WeeksHeader`、`_QuickWeeksBar`、`_buildWeekGrid`；抽出 `_maxWeek` 复用 `math.max(40, _lastTotalWeeks)`；去掉 `Listener` 纯字段赋值前的冗余 `if (!mounted) return;`。保留 `course-edit-weeks-header`、`course-edit-weeks-wrap`、`course-edit-week-$week` 与 5 个快捷按钮文案。
- **`presentation/course_edit_screen.dart:38-292, 589-600`**：抽出 `_isCopy` / `_isEdit` / `_isFullWeek` / `_appBarTitle`（消嵌套三元）、`_initFormOnce`、共享 `_AppBarCircleButton`（**须保持 `course-edit-close-button` 与 `course-edit-save-button` 直接挂在 `CircleBorder` `Material` 上**，`course_edit_mini_timetable_test.dart:138-145`），以及 `_SoftCompactField` 局部 `border(Color)`。
- **`domain/course_edit_helpers.dart:183-199`**：抽出 `_isStepTwo(List<int>)` 并合并 `coversSemesterParity` 重复的 `sorted.last + 2 > totalWeeks`。

### 5.2 课表导入（`lib/features/import/`）

- **`presentation/webview_import_screen.dart:43-45, 111-145, 163-469, 524-528, 687-735`**：
  - 将选校搜索态（`_schoolSearchController`/`_schoolQuery`/`_matchesSchool`）与 `_buildSchoolSelector` 移入独立 `_SchoolSelectorView`（同时避免每次键入重建整页 `AppBar`）；抽出 `_WebviewPreviewView` 并复用 `build` 已 watch 的 `semester`（去掉重复 `ref.watch(activeSemesterProvider)`）；
  - 抽出 `_isPreviewValid(preview, semester)` 合并 3 处重复校验；
  - `AppBar.title` 嵌套三元改为穷尽 `switch (state.phase)`，合并两个 `if (state.phase == WebviewPhase.login)`；
  - `_startLogin` 用局部 `final platform = controller.platform;` 替代 `as AndroidWebViewController` 强转；`_showDebugInfo` 去掉多余 `BuildContext` 参数。保留 `Key('school-search-field')` 与 `setMediaPlaybackRequiresUserGesture(false)`。
- **`data/ics_parser.dart:70-87, 130-170, 211-261`**：删除 `_expandWeeks` 未使用的 `semesterStart` 参数；合并 `_parseInterval`/`_parseCount` 到接受可空 `String? rrule` 的 `_intParam`；`_parseDateTime` 先守卫 `v.length < 8` 后只解析一次 `y/mo/d`；`_sectionFromTime` 抽出 `_parseMinutes`；`_parseByDays` 改用 `.nonNulls`。
- **`data/json_importer.dart:135-161`**：早返回 `rawWeeks is! List` 去掉 `as List` 强转，并用单次循环同时收集 `weeks` 与 `outOfRange`（**禁止改动 `:174-181` 的 `hasTimeSemantics` 空串保留逻辑**，`course_clock_flow_test.dart:76`）。
- **`application/webview_import_provider.dart:68-81`**：抽出 `_enterPreview(...)` 让 `showValidatedPreview` 只触发一次状态发射。
- **`application/import_provider.dart:51-67, 91-98`**：`pickAndParse` 传入 `copyWith(errorMessage: null)` 实为无效空操作（`errorMessage ?? this.errorMessage`）。按原则 1 严格保持原行为，删去误导性的 `errorMessage: null` 实参（保留 `mode` 与原错误字段语义不变，见 `import_diagnostics_flow_test.dart:233`）。
- **`application/webview_extraction_protocol.dart:82-167`**：为 4 条活跃提取退出路径抽出 `_exit<T>`（保留 `catch`、代数交接与 `wait` 后早退分支不动，确保 `onExtracting(false)` 不重复触发）。
- **`data/cqu_adapter.dart:115-128, 351-365`** & **`domain/import_course.dart:216-223`**：`CquAdapter.extractJs` 抽出等价 ES5 `keepDeepest(elements)` 合并 2 处 13 行重复；`conflictNames` 用 `dayExisting.any(a.overlaps)` 拍平 2 层嵌套。

---

## 批次 6：设置、学期、更新、原生 Android 与脚本（已完成）

### 6.1 设置、学期与更新（Dart）

- **`lib/features/settings/presentation/settings_screen.dart:38-282, 341-624`**：抽出 `_SegmentedOptionCard<T>` 合并 `_AppearanceCard` 与 `_CoursePaletteCard` ~45 行重复骨架；`_AppearanceCard` 嵌套三元改为 `switch (mode)` 表达式；抽出 `_toggleReminder` 与 `_ReminderLeadPicker`；`_updateSubtitle` 改为 `switch` 表达式；`_restoreData` 将 `result2` 改名为 `restored` 并内联 `backup.semesters.length`（**保留异步前捕获的 `ScaffoldMessenger.of(context)`**）。
- **`lib/features/settings/presentation/section_time_editor.dart:26-217`**：抽出 `_SectionTimeRow` 并提升静态 `_durationOptions` 列表为常量/静态缓存；`_pickTime` 反转 `if (picked == null || !mounted) return;` 拍平 33 行缩进。保留 `ValueKey('section-start-$section')` 与 `SwitchListTile` 位置。
- **`lib/features/semester/presentation/semester_screen.dart:108-110, 226-388`** & **`semester_providers.dart:31-41`**：抽出 `_defaultOverrideWeek`、`_pickStartDate`、`_setOverrideEnabled`（把 Riverpod `setCurrentWeekOverride` 移出 `setState`）、`_weekStatusLabel`（保留 `_openEdit` 中的 `ref.invalidate(semesterFormProvider)`）；`semester_providers.dart` 把错位文档注释移回 `scheduleCoursesProvider` 上方。
- **`lib/features/update/presentation/update_dialog.dart:8-142`**：抽出 `_AppUpdateDialog`（缓存 `theme`/`notifier`/`isBusy`）与扁平 `_primaryActionLabel` 替代 4 层嵌套三元。
- **`lib/features/update/data/update_downloader.dart:64-166`**：将 103 行 6 层嵌套 `download()` 拆为多源调度 + `_downloadFromSource(...)` + `_failureMessage(...)`（保持 `finally` 清理顺序与末源关闭慢速检测不变）。
- **`lib/features/update/application/app_update_controller.dart:79-214`**：抽出 `_claimAutomaticCheckSlot()`、`_hasUsableDownloadedApk()`、`_onDownloadProgress()` 与 `_formatSpeed()`。

### 6.2 原生 Android（`native_templates/android/`，修改后逐字节同步至 `android/`）

- **`WidgetData.kt:51-99`**：抽出 `private inline fun <T> parseJsonArray(...)` 合并 `parseOccurrences` / `parseDays`，并新增 `loadSelection(context)` 供 `CourseWidgetProvider.kt:142-149` 与 `CourseWidgetService.kt:69-77` 共用（保持 `HomeWidgetPreferences` 键名不变）。
- **`WidgetSelector.kt:136, 173-188`**：`NEXT` 模式直接传 `nextRefresh = midnight`；`nextAfter` 的 `.sortedWith(sectionOrder).firstOrNull()` 改为 `.minWithOrNull(sectionOrder)`。
- **`NativeHaptics.kt:45-114, 442-450, 480-540`**：`vibratorAvailable` 复用 `hasVibrator` 避免重复 `hasVibrator()` Binder IPC；为 `HapticVendor` 枚举加默认值去掉 7 个厂商重复的 21 行默认参数；可选抽出 `createExecutor(decorView)`。**严禁改动任何厂商路由标记、HIDL `SUPPORT_UNKNOWN` 判断或 `USAGE_MEDIA`/`USAGE_TOUCH` 规则**。
- **`MainActivity.kt:21-89`**：抽出 `private fun handleInstallApk(path: String?, result: MethodChannel.Result)`（保持 `canonicalFile` 路径校验与错误码不变）。

### 6.3 脚本

- **`scripts/prepare_update_manifest.py:13`**：去掉 `release_url` 无占位符的 `f` 字符串前缀。

---

## 不动清单与 Chesterton's Fence（重要护栏）

以下模块经完整审查属于**性能关键路径、测试契约或已足够简洁**，后续批次不要随意“顺手简化”：

1. **高性能渲染与交互契约**：
   - `shaders/liquid_glass.frag` 与 `_RenderLiquidGlassShaderBackdrop`（单实例着色器复用、`dispose` 先置 `layer = null`、冷启动保持节点稳定防重建子 `State`、`bounded: true`）。
   - `week_view.dart` 零重建链路（`_DaysGridLayoutDelegate`、`_AnimatedRRectCardBox`、`_FixedWidthClipSlot`、`_WeekScrollController`、`_LiveTodayColumn`、列级 `Listener` + `RawGestureDetector`、`_AllDayCourseBarState` 故意不监听 `onPointerUp` 以在 0.97 态直接 morph、`Opacity(0.0)` 占位防网格跳动）。
   - `course_detail_sheet.dart`（`PopupRoute`、`onDismissed` 同帧还原卡片、`_CourseDetailPositioner` 中心缩放、透明度动画期暂停实时 `BackdropFilter`、两遍测量 `RenderBox`、内嵌 `ScaffoldMessenger`）。
   - `week_ruler_overlay.dart`（零 slop `_ImmediateRulerDragRecognizer`、固定 `week-ruler-backdrop-slot`、`SpringTracker` 相对偏置、共享 `BackdropGroup`、`Opacity` 在 `LiquidGlassSurface` 内部）。
   - `schedule_zoom_controller.dart`（`_pageRefCounts` 先获取后释放、负向回弹钳制、`syncSemester` 帧后同步）。
2. **仅测试依赖的公开 API（不可删除）**：`week_calculator.dart` 的 `courseOnWeek`；`section_time.dart` 的 `timeRange`；`section_times_provider.dart` 的 `setAllTimes`；`app_release.dart` 与 `UpdateDownloadProgress` 构造参数；`RecessApp.build` 内的 `ErrorWidget.builder = buildErrorFallback`。
3. **学校 WebView 实时抓取 JS**：除 `cqu_adapter.dart` 逐字重复的 `keepDeepest` 外，其余各校 adapter JS 不合并、不改写 DOM 选择逻辑。
4. **已审查确认干净的文件（约 84 个）**：`main.dart`、`lib/app/`、`core/models/{course,full_week_course,import_diagnostic,semester}`、`core/theme/{app_theme,course_card_color}`、`core/utils/{json_parsing,lists_equal}`、`core/widgets/{action_feedback,fluid_bottom_sheet,load_failed_view}`、`data/providers/`、`data/tables/`、`data/repositories/{course,course_platform,full_week_course}`、`schedule/{application,domain/{course_detail_motion,schedule_helpers,today_zoom_math},presentation/{course_search_delegate,schedule_anchor_registry}}`、`features/notification/`、`features/widget/`、`features/course/` 其余 8 文件、`features/import/` 其余 17 文件、`features/settings/` 其余 8 文件、`features/semester/` 其余 2 文件、`features/update/` 其余 4 文件、`native_templates/android/` 其余 5 个 Kotlin 文件、`scripts/` 其余 3 个脚本。
