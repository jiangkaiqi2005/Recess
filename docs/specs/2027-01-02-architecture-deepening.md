# Spec：基于 `/improve-codebase-architecture` 的两项深模块架构优化

> 基线：`develop @ b4ba87e`（939/939 Dart 测试通过，`flutter analyze --fatal-infos --fatal-warnings` 零问题，Gradle `:app:testDebugUnitTest` 48/48 通过）。
> 架构评审报告：`%TEMP%\architecture-review-20270102.html`。

## 目标与范围

按 `codebase-design`（**module / interface / depth / seam / adapter / leverage / locality**）与 `DEEPENING.md` 原则，对高频变更区域落地两项 `Strong` 级深度重构，分两次独立提交，随后统一执行双轴 `/code-review`：

1. **Commit 1 — `AppPreferences` 深模块（标量偏好持久化统一）**
2. **Commit 2 — `CourseEditSession` 深模块（课程/整周课编辑会话统一）**

不触碰 `WeekView` / `ScheduleZoomController` / `WeekRulerOverlay` / `LiquidGlassSurface` / `PageMorphRoute` 渲染热路径，完整守住 `docs/adr/0004` 与 `perf_regression_test.dart`。

---

## 1. `AppPreferences` 深模块

### 问题（Shallowness & Leakage）
- 5 个浅层 `SharedPreferences` 模块（`theme_mode_provider.dart`、`haptics_settings_provider.dart`、`course_palette_provider.dart`、`current_time_line_provider.dart`、`reminder_settings_provider.dart`）分散实现 3 套不一致并发策略：
  - `ThemeModeNotifier` 缺少 `mounted` 检查、缺少本地编辑防覆盖保护、无写队列；
  - `HapticsSettingsNotifier` 缺少本地编辑防覆盖保护与写队列，且把初始化副作用泄漏到 `main.dart` 的空监听 `ref.listen(hapticsEnabledProvider, (_, __) {})`；
  - `ReminderSettingsNotifier` 缺少 `mounted` 检查、缺少本地编辑保护与写队列，且 `ReminderSettings` 缺少 `==`/`hashCode` 导致启动加载即使为默认值也误触发提醒防抖计时器；
  - 5 个模块均首帧以硬编码默认值渲染再异步回填，存在首帧闪烁。

### 深模块设计（Seam & Interface）
- **新增**：`lib/features/settings/application/app_preferences_provider.dart`
- **删除**：上述 5 个浅层 Provider 文件（彻底通过 deletion test，不留透传包装文件）。
- **值对象**：
  - `AppPreferences`（`themeMode`、`coursePalette`、`hapticsEnabled`、`currentTimeLine`、`reminder`，完整 `copyWith` / `==` / `hashCode`）；
  - `CurrentTimeLineSettings`（保留原公开字段与 `==`/`hashCode`）；
  - `ReminderSettings`（保留原公开字段与 `reminderLeadOptions`，补齐 `==`/`hashCode`）。
- **预热 Seam**：
  - `initialSharedPreferencesProvider = Provider<SharedPreferences?>((ref) => null);`
  - `main()` 改为 `Future<void> main() async`，在 `runApp` 前读取 `SharedPreferences.getInstance()`（异常时静默降级为 `null`）并注入 `ProviderScope`；
  - 同步构造时首帧即完成水合与 `AppHaptics.enabled` 同步；未注入时（如单测直接创建 `ProviderContainer()`）平滑回退到异步 `_load()`；
  - 删除 `main.dart` 中冗余的 `ref.listen(hapticsEnabledProvider, (_, __) {})`。
- **统一并发不变量（单一 Locality）**：
  - 保留全部 7 个原有 `SharedPreferences` 键名与解析兜底完全不变；
  - 统一 `_dirty` 集合（7 字段粒度）、`mounted` 守卫、非投毒串行 FIFO 写队列（单次写错向调用方抛错但不阻塞后续写入）、`_load()` 仅在 `next != state` 时更新并仅对未脏字段回填（含 `AppHaptics.enabled` 同步）。
- **只读切片派生 Provider**（保持 UI 精准重建隔离）：
  - `themeModeProvider`、`coursePaletteStyleProvider`、`hapticsEnabledProvider`、`currentTimeLineSettingsProvider`、`reminderSettingsProvider` 均基于 `appPreferencesProvider.select(...)` 派生。
- **测试策略（Replace, don't layer）**：
  - 以接口级 `test/app_preferences_provider_test.dart` 替代 `test/theme_mode_provider_test.dart`，覆盖同步预热、异步回退、未知/越界持久化值、加载前 `dispose`、7 字段加载前本地修改不被覆盖、快速连写串行化、写失败不污染队列、`AppHaptics.enabled` 同步及 `ReminderSettings` 值相等性；
  - 更新直接调用旧 `*.notifier` 写方法或子类化旧 notifier 的集成测试（如 `schedule_liquid_glass_dock_test.dart` 改为 `coursePaletteStyleProvider.overrideWithValue(...)`）。

---

## 2. `CourseEditSession` 深模块

### 问题（Shallowness & Leakage）
- 路由字符串前缀协议（`copy:` / `fullweek:` / 裸 id / `null`）泄漏在 `router.dart`、`course_form_provider.dart`、`course_edit_screen.dart`、`week_view.dart`、`course_detail_sheet.dart` 5 处；
- 编辑态拆散在 4 个浅层 Provider（`courseInitialProvider`、`courseFormProvider`、`coursePlatformsFormProvider`、`courseHasUnsavedChangesProvider`/`watchCourseUnsavedChanges`）与 `_CourseEditScreenState` 4 个影子字段（`_initialized`、`_formReady`、`_initialCourse`、`_initialPlatforms`）中，并依赖 `build()` 内 `Future.microtask` 与 2 个空 `.notifier` 保活；
- **真实竞态**：`_initFormOnce` 在 `await coursePlatformsFormProvider.notifier.init(...)` 完成前即设置 `_formReady = true`，导致加载窗口期内误判未脏或把早期平台改动录成初始基线；
- `课程名` 变更与 `课程平台` 草稿无局部性，`_CourseFormBodyState` 须同时更新两个 notifier，`_save()` 须跨 notifier 取草稿并手动算 `didCourseSlotChange`，`_delete()` 绕开表单 notifier 重复分发 `课程`/`整周课` 仓库；
- 测试受泄漏所迫：`test/course_form_provider_test.dart` 必须自建 3 个拼装辅助函数（`openForm`、`rename`、`save`）模拟页面。

### 深模块设计（Seam & Interface）
- **新增**：`lib/features/course/application/course_edit_session.dart`
- **删除**：`lib/features/course/application/course_form_provider.dart`，并从 `lib/features/course/application/course_platforms_provider.dart` 移除 `coursePlatformsFormProvider` / `CoursePlatformsFormNotifier`（保留详情面板只读流 `coursePlatformsProvider`）。
- **强类型编辑目标与唯一编解码器 `CourseEditTarget`**：
  - 构造：`CourseEditTarget.create()` / `.edit(id)` / `.copy(id)` / `.editFullWeek(id)`（含值相等 `==`/`hashCode`）；
  - `toRouteExtra()` → `String?`（保持 `/course/edit` 路由 `state.extra` 既定 `String?` 协议：`null` / `id` / `'copy:$id'` / `'fullweek:$id'`，不破坏 `perf_regression_test.dart:294` 与 `AGENTS.md`）；
  - `CourseEditTarget.fromRouteExtra(Object? extra)` 作为全仓唯一解码入口。
- **不可变状态 `CourseEditState`**：
  - 字段：`target`、`initialCourse`、`draft`、`initialPlatforms`、`platforms`、`peers`（已排除自身普通课）、`totalWeeks`；
  - 派生属性：`isEdit`、`isFullWeek`、`isCopy`、`hasUnsavedChanges`（复用 `hasUnsavedCourseChanges`）、`conflicts`（复用 `findConflictingCourses`）。
- **单一异步会话 `courseEditSessionProvider`**：
  - `AsyncNotifierProvider.autoDispose.family<CourseEditSessionNotifier, CourseEditState, CourseEditTarget>`；
  - `build(target)` 原子加载目标 `课程`/`整周课`、当前学期 `totalWeeks`、初始 `课程平台` 与同学期 `peers` 后才发射 `AsyncData(CourseEditState)`——彻底消除 `_formReady` 与平台基线竞态、`Future.microtask`、`courseEditPeersProvider` 与 4 个页面影子字段；
  - `setName(String v)` 同步更新草稿名并内部驱动 `课程平台` 草稿解析与防过期丢弃（返回 `Future<void>` 供测试可等待，UI 监听可即发即用）；
  - 其余字段变更方法（`setTeacher`/`setLocation`/`setNotes`/`setDayOfWeek`/`setSlot`/`setStartSection`/`setEndSection`/`toggleWeek`/`setAllWeeks`/`clearWeeks`/`setOddWeeks`/`setEvenWeeks`/`invertWeeks`/`setColor`/`addPlatform`/`replacePlatformAt`/`removePlatformAt`）统一收口；
  - `save()` 返回 `sealed class CourseSaveResult`（`CourseSaved(slotChanged: bool)` | `CourseSaveInvalid(CourseSaveValidationError)`），在单一模块内完成校验、事务保存（含改名迁移与同名变色同步）及 `didCourseSlotChange` 计算；
  - `delete()` 返回 `Future<bool>`，统一封装 `课程` / `整周课` 删除分发。
- **UI 精确重建隔离（守住 `perf_regression_test.dart`）**：
  - `CourseEditScreen` 仅按 `(isLoading, hasError, initialCourse)` 订阅会话生命周期，输入任意字段零触发整页重建，同时自然保活 `autoDispose` 会话；
  - 各子区块（`CourseMiniTimetableCard`、`CourseColorSelector`、`CourseSectionStepper`、`CourseWeeksSelector`、`CoursePlatformSection`、`_SaveCircleButton`、`_CourseEditPopScope`）各自经 `courseEditSessionProvider(target).select(...)` 仅订阅自身切片，确保输入教师/备注时周次/颜色/节次/平台/迷你课表零重建，保存钮仅在脏态翻转时重建 1 次。
- **测试策略（Replace, don't layer）**：
  - 重写 `test/course_form_provider_test.dart` 直接面向 `courseEditSessionProvider(CourseEditTarget)` 接口（删除 `openForm`/`rename`/`save` 拼装胶水），覆盖新建/编辑/复制/整周课、原子初始化、改名与平台草稿迁移、校验/保存/`slotChanged`、删除、事务回滚与时钟字段保留；
  - 更新直接引用旧 `courseInitialProvider`/`courseFormProvider` 的少量测试断言（`course_clock_flow_test.dart`、`course_palette_selection_test.dart`、`course_edit_mini_timetable_test.dart`、`full_week_course_edit_test.dart`）。
