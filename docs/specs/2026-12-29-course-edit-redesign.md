# Spec：课程编辑页重构（方案 D1 · 实时迷你课表 + 顶栏对称圆钮）

> 日期：2026-12-29
> 状态：设计定稿，待实施
> 参考原型：`design/prototype-course-edit-d-save.html`（方案 D1）
> 分支与工作树：`feature/course-edit-redesign`（`.claude/worktrees/course-edit-redesign`，基点 `develop` `5509b7a`）

## 1. 背景与目标

现版 `CourseEditScreen`（见 `docs/screenshots/edit.jpg`）存在五个核心体验与视觉短板：

1. 课程名称、教师、教室以完全相同的灰底描边大框堆叠，缺乏主次层级；
2. 星期 7 天使用 `Wrap` + `ChoiceChip` 硬折成 4+3 两行，选中加对勾导致按钮宽度跳动；
3. 节次双下拉框在窄半宽内被迫折成两行，且需要两次弹窗操作；
4. 上课周次的 5 个文本快捷按钮折成 4+1（`反选` 孤立一行），下方 18 颗椭圆 `FilterChip` 视觉噪杂；
5. 卡片颜色沉在页面底部，选色时无法实时预览课表卡片效果，也不易察觉调课是否与同学期已有课程冲突。

本次重构按用户确认的 **方案 D1** 与补充意见落地：上半区呈现**实时微缩课表画布**（可直点落位、实时撞课提醒），下半区承接**圆角上浮表单面**（大字无框课名 + 紧邻 8 色点 + 节次双端步进器 + 连续融合周次色带 + 教师/教室双栏），顶栏采用与 Recess 主页同源的 **对称圆钮 `×` / `✓`**。

## 2. 界面结构与交互规格

### 2.1 顶栏（D1 对称双圆钮）

- 保持 `AppBar(automaticallyImplyLeading: false, centerTitle: true)`，背景与页面底色（浅 `#F3F6FB` / 深 `#0B101A`）融合，`elevation: 0`，`scrolledUnderElevation: 0`。
- **左侧关闭钮**：36×36 dp 圆形按钮，使用 `Material(shape: const CircleBorder())` + `surface` 底 + 细描边 + `Icons.close`（配 `TactilePress`），点击触发 `Navigator.maybePop(context)`，走既有未保存退出守卫。
- **居中标题**：`编辑整周课`（整周课）/ `编辑课程`（编辑已有课）/ `添加课程`（新建与复制）。
- **右侧保存钮**：36×36 dp 圆形按钮，由独立 `ConsumerWidget` 订阅草稿与初始快照的差异（`hasUnsavedCourseChanges`），避免输入文字重建整个 `Scaffold`：
  - 必须保留 `Tooltip(message: '保存')` 与 `Icons.check`；
  - 使用 `Material(shape: const CircleBorder())`（**不使用** `Container(decoration: BoxDecoration(shape: BoxShape.circle))`，确保页面内仅 8 颗色板圆点使用圆形 `Container`）；
  - **无未保存修改时**：柔和的 `colorScheme.primaryContainer` 底 + `onPrimaryContainer` 勾号；
  - **有未保存修改时**：点亮为 `colorScheme.primary`（浅 `#3568D4` / 深 `#8AAEFF`）实心圆 + `onPrimary` 勾号。保存主色始终使用 App 主题蓝，不随课程色变化。

### 2.2 整体滚动结构

- `CourseFormBody` 使用单一纵向可滚动视图（`ListView` / `SingleChildScrollView`）包裹上半区迷你课表与下半区圆角表单面，确保软键盘弹起时整页可平滑滚动不挤压输入框，并维持 `find.descendant(of: find.byType(CourseFormBody), matching: find.byType(Scrollable))` 的单一主滚动容器契约。

### 2.3 上半区：实时迷你课表卡片

独立 `ConsumerWidget` 仅订阅 `courseFormProvider` 的 `(id, semesterId, name, location, dayOfWeek, startSection, endSection, weeks, colorValue)`、`courseEditPeersProvider(semesterId)` 与 `sectionTimesProvider`（修改教师、备注时不重建）。其中 `courseEditPeersProvider(semesterId)` 按草稿所属学期做单次快照查询（编辑页期间不会并发改动同学期其他课程，同时避免退出或测试 teardown 释放持久 Drift 流时残留 `StreamQueryStore.markAsClosed` 零延迟计时器）。

- **容器**：距左右边缘 12 dp，18 dp 圆角，`surface` 底色，柔和细描边与轻量阴影。
- **星期表头行**：左侧 22 dp 「节」字，右侧 7 列等宽 `周一`..`周日`（`Key('course-edit-day-1')` .. `Key('course-edit-day-7')`）。
  - **强约束（用户明示）**：当前选中星期**不得有圆角底色块、描边或边框**；**仅改变文字颜色**为当前课程色的高对比柔底文字色（`courseTintedInkColor`）并加粗（`FontWeight.w800`），其余星期保持 `onSurfaceVariant` 常规字重。
  - 普通课模式点击任意星期表头立即触发 `AppHaptics.tick()` 并切换 `dayOfWeek`；整周课模式仅作视觉示意不响应点击。
- **整周课全天预览条**：仅在 `fullWeek == true` 时显示于星期表头正下方，横跨 7 列，高度 24 dp、圆角 7 dp，使用共享 `courseCardColor`（内置色使用冻结显示色，自定义 ARGB 保留白字可读性处理）填充 + 白色文字，左为「课名（空则“未命名整周课”）· 整周」，右为格式化周次摘要。
- **微缩 7 列课表网格（高 152 dp）**：
  - 左侧 22 dp 节次刻度轴，按可见总节数 `miniTimetableSectionCount`（`max(lastTimedSection, peersMaxEnd, draft.endSection)`，下限 8、上限 `AppConstants.maxSections`）绘制代表节次号（如 `1, 3, 5, 7, 9, 11`）。
  - 7 列等宽列容器（`Key('course-edit-mini-col-1')` .. `Key('course-edit-mini-col-7')`）。**强约束（用户明示）**：7 列统一使用极淡中性底色，**不得给当前选中星期对应的整列添加高亮背景色**。
  - **同学期已有课程轮廓**：在各列中以低对比度中性色块淡显本学期其他普通课（普通课模式排除 `draft.id`，整周课模式不按整周课 `id` 过滤普通课以避免跨表 ID 碰撞），显示截断课名。
  - **当前编辑课程实时色块**（仅 `!fullWeek`）：以共享 `courseCardColor`（内置色走冻结配色，自定义 ARGB 保留白字可读性处理）、圆角 5 dp 悬浮于 `dayOfWeek` 列 `[startSection, endSection]` 区间，显示白字课名（空则「新课程」）与 `@教室`（非空时）。纵向位置与高度变化由真实物理弹簧 `SpringValueBuilder(spring: AppMotion.settle)` 驱动，静止零活动 `Ticker`。
  - **网格直点落位**（仅 `!fullWeek`）：点击第 `day` 列纵向位置 `dy`，通过纯函数 `computeMiniGridTapRange` 保持当前节次跨度并钳制在 `[1, visibleSections]`，同时更新 `dayOfWeek`、`startSection`、`endSection`，触发 `AppHaptics.tick()`。
- **实时状态 / 冲突提示条**（卡片底端）：
  - 由纯函数 `findConflictingCourses` 计算当前草稿与同学期其他普通课的重叠（同星期 + 节次重叠 + 周次有交集；排除自身 `draft.id`；整周课或空周次不冲突）。
  - **有冲突**：柔和暖橙底提示条 + 警告图标 + `与「${first.name}」第 ${first.startSection}–${first.endSection} 节时间重叠`（多门时追加 `等 ${count} 门课`）。
  - **无冲突**：淡底辅助条，左为 `点上方网格可直接改星期与节次 · 无冲突`（整周课为 `预览：全天行横跨 7 列显示`），右为等宽数字时间段（如 `10:00–11:40`）或 `${weeks.length} 周`。

### 2.4 下半区：圆角上浮表单面

顶部圆角 24 dp 的 `surface` 容器，上缘带 1 px 柔和细描边，内部纵向间距清爽紧凑：

1. **课程名称 + 8 色点**
   - 顶部无描边大号粗体 `TextField`（`20 sp`，`FontWeight.w700`，`hintText: '输入课程名称…'`）。
   - 紧接下方一行 8 颗圆形色板 + 右侧当前色名（`晴海蓝` / `青瓷绿` / `琥珀橙` / `鸢尾紫` / `珊瑚莓` / `浅湾青` / `暖陶棕` / `翡翠绿` / 自定义色显示 `自定义`）。
   - 每颗色板保留 `Container(decoration: BoxDecoration(shape: BoxShape.circle, color: Color(...), border: selected ? ... : null), child: selected ? Icon(Icons.check, ...) : null)` + `TactilePress` + `SpringValueBuilder(spring: AppMotion.pop)`，严格兼容旧十色显示映射与自定义 ARGB 保留规则（见 `docs/specs/2026-10-22-balanced-course-colors.md`）。
2. **节次双端步进器**（仅 `!fullWeek`）
   - 单行软底容器（圆角 14 dp）内含「起始节次」与「结束节次」两个对称步进组，中间以 `–` 连接。
   - 每组包含 `−` 按钮、居中两行（`第 X 节` + `tabularFigures` 对应开始/结束时刻）、`+` 按钮；分别带 `Key('course-edit-start-dec')`、`Key('course-edit-start-inc')`、`Key('course-edit-end-dec')`、`Key('course-edit-end-inc')`。
   - 范围 `[1, maxSection]`（`maxSection` 取 `max(lastTimedSection(sectionTimes), draft.endSection)`，至少 12、至多 `AppConstants.maxSections`），越界禁用；点击触发 `AppHaptics.tick()` 并调用 `setStartSection` / `setEndSection`（自动保持 `start <= end`）。
3. **上课周次卡片（默认展开，可折叠 + 连续融合色带）**
   - 16 dp 圆角软底卡片。顶部标题行（`Key('course-edit-weeks-header')`）含日历图标、`上课周次`、右侧 `formatWeeksSummary` 摘要、`已选 ${weeks.length} 周` 及展开/收起箭头。
   - **默认展开**，点击标题行可收起/展开。
   - 展开体内上方为**单行 5 等分**快捷条（`全选`、`单周`、`双周`、`反选`、`清空`，绝不折行），点击触发 `AppHaptics.tick()`。
   - 下方为 **6 列均匀数字网格**（`Key('course-edit-weeks-wrap')`，每周格带 `Key('course-edit-week-$w')`）：
     - 通过纯函数 `weekRibbonCorners` 计算左右圆角：同一行中相邻的已选周次内侧圆角为 0、起止端圆角 9 dp，连成连续平滑的色带；
     - 选中态使用当前课程色柔底 + `courseTintedInkColor` 高对比粗体等宽数字；
     - 完整保留点击切换 + 横向/长按滑动涂抹连续勾选/取消与 `AppHaptics.tick()`；
     - 底部辅助行显示 `滑动可连续勾选` 与 `已选 ${weeks.length} 周`（收起态下标题行仍可见 `已选 ${weeks.length} 周`）。
4. **教师与教室双栏输入**
   - 同行左右各占 50% 的软底圆角输入框（左 `教师` + `Icons.person_outline` + `hintText: '教师（选填）'`，右 `教室` + `Icons.location_on_outlined` + `hintText: '教室（选填）'`）。
   - 维持页面内 `TextField` 索引顺序固定为：`0 = 课程名称`、`1 = 教师`、`2 = 教室`、`3 = 备注`。
5. **课程平台**（仅 `!fullWeek`）
   - 标题行含 `课程平台` 与 `+ 添加平台` 入口；下方保留准确说明文案：`本学期所有名为“$courseName”的课程共享这些平台`（名称为空时为 `本学期所有同名课程共享这些平台`）。
   - 已有平台以紧凑圆角条目/芯片展示用途图标（`coursePlatformIcon`）、标题（`coursePlatformTitle`）、可选链接摘要，点击可编辑，右侧带 `tooltip: '删除平台'` 的删除图标按钮。
   - 添加/编辑弹窗 `_CoursePlatformDialog` 保持现有字段、校验规则和按钮文案不变。
6. **备注**
   - 软底圆角多行输入框，前导 `Icons.notes_outlined`，`hintText: '备注（选填）'`。
7. **删除课程**（仅 `isEdit == true`）
   - 底部全宽柔和危险底色圆角按钮（`Icons.delete_outline` + `删除课程`），点击后走既有 `confirmAction(..., confirmLabel: '删除')`、删除写库、`AppHaptics.success()`、`PageMorphCoordinator.invalidateCurrentReturnTarget(context)` 与 `context.pop()`。

## 3. 架构红线与不变契约

1. **导入规范**：所有 Material 组件一律从 `package:material_ui/material_ui.dart` 导入，禁止 `package:flutter/material.dart`。
2. **ADR 0004 动效与性能红线**：
   - 全仓零 `BackdropFilter`；
   - 空间动效使用真实 `SpringSimulation`（`SpringValueBuilder` / `AppMotion`），禁用 `SpringCurve`，静止时零活动 `Ticker`；
   - 尊重 `MediaQuery.disableAnimationsOf(context)`。
3. **局部重建隔离**：输入 `教师`、`教室`、`备注` 时，`_WeeksSelector`、`_ColorSelector`、`_SectionStepper` 与 `_PlatformSection` 必须零重建（各区块通过 `Consumer` + `select` 精准订阅自身所需字段）。
4. **既有流程全兼容**：
   - 不改数据库 Schema、不改 `CourseFormNotifier` 持久化与同名同步色/改名迁移平台语义、不改 `go_router` 路由表；
   - 保留 `CourseEditScreen` 加载失败 `LoadFailedView` 与重试单次初始化逻辑；
   - 保留 `_CourseEditPopScope` 路由级未保存退出保护（兼容关闭按钮、系统返回键与 Android 14+ 预测式返回）；
   - 保留 `didCourseSlotChange` 对 `PageMorphCoordinator.invalidateCurrentReturnTarget` 的调用；
   - 保留空课名/空周次保存校验与 `AppHaptics.error()` / `AppHaptics.success()` 语义。
5. **实施边界**：所有代码、测试与本规格仅在工作树 `.claude/worktrees/course-edit-redesign`（分支 `feature/course-edit-redesign`）内修改，不触碰主工作区 `d:\Hormone` 的 `develop`；暂不执行 `git push`、开 PR 或发布。

## 4. 验收与测试

1. **新增纯逻辑单测** `test/course_edit_helpers_test.dart`：覆盖冲突检测（含排除自身、整周课不冲突、跨周无交集不冲突、多门冲突排序）、周次摘要格式化（空/全周/单周/双周/混合区段）、迷你网格点选节次计算与跨度钳制、连续色带四角圆角判定、色名与高对比文字色解析。
2. **更新并新增组件测试**：
   - 既有 `course_edit_colors_test.dart`、`course_edit_load_retry_test.dart`、`course_edit_platforms_test.dart` 全部通过；
   - 更新 `course_edit_exit_guard_test.dart`、`course_edit_week_drag_test.dart`、`full_week_course_edit_test.dart`、`page_morph_test.dart`、`perf_regression_test.dart` 以匹配新控件语义并严格保持原有回归断言（特别是输入教师/教室/备注时周次与颜色区块零重建）；
   - 新增 D1 专属组件测试 `test/course_edit_mini_timetable_test.dart`：验证顶栏对称圆钮及脏态点亮、选中星期无底色框/无列高亮仅文字变色、迷你课表点击换星期与节次、撞课提示显示与解除、整周课全天预览条、周次卡片折叠与展开。
3. **CI 门控**：
   - `flutter analyze --fatal-infos --fatal-warnings` 零告警零提示；
   - `flutter test` 全量通过。
