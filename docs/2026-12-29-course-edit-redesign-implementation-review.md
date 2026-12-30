# 课程编辑页重构（方案 D1）实施与双轴评审报告

- **日期**：2026-12-29
- **Spec 真源**：`docs/specs/2026-12-29-course-edit-redesign.md`
- **参考原型**：`design/prototype-course-edit-d-save.html`（方案 D1，含选中星期去底色框与去列背景定稿）
- **分支与工作树**：`feature/course-edit-redesign`（`.claude/worktrees/course-edit-redesign`）
- **评审基点（`unitBase`）**：`5509b7a`（工作区改动模式，未执行提交或推送；主目录 `develop` 零改动）

## 总览

- **完成单元**：1 / 1（单单元纯 Spec）
- **需人工关注**：0
- **待处理**：0
- **修复轮数**：1 轮（Round 1 发现 8 项，Round 2 双轴全部 `approve`，零新发现）

---

## 单元 1：课程编辑页重构（方案 D1）

### 1. 实施摘要

- **纯逻辑与共享主题抽离**：
  - 新增 `lib/features/course/domain/course_edit_helpers.dart`：冲突检测（排除自身与整周课）、周次摘要格式化、迷你网格可见节数/刻度与点击落位跨度钳制、6 列连续融合周次色带四角圆角判定、8 色板名称与高对比柔底文字色。
  - 新增 `lib/core/theme/course_card_color.dart`：将 `courseCardColor`（内置/旧十色冻结直出 + 自定义 ARGB 白字对比度压暗）上提至 `core/theme/`，由 `lib/features/schedule/presentation/week_view.dart` 导入并 `export` 保持公开符号兼容，供迷你课表实时色块与整周课条共用。
  - 更新 `lib/core/theme/app_theme.dart`：在 `AppColors` 收口 `surfaceSubtleLight/Dark` 与 `surfaceSubtle/surfaceMuted(Brightness)`。
- **状态与重建隔离**：
  - 更新 `lib/features/course/application/course_form_provider.dart`：新增单次查询快照 `courseEditPeersProvider(semesterId)`、`CourseFormNotifier.setSlot` 原子落位方法，以及布尔脏态派生 `courseHasUnsavedChangesProvider` / `watchCourseUnsavedChanges`。
- **方案 D1 界面落地与模块化拆分**：
  - 重构 `lib/features/course/presentation/course_edit_screen.dart`（671 行）：顶栏对称圆钮 `×` / `✓`（`Material(shape: const CircleBorder())`，不增加圆形 `Container`；保存钮独立订阅布尔脏态，干净态 `primaryContainer`，脏态点亮为 App 主题蓝 `primary`）；`_formReady` 初始化门控彻底消除首帧默认占位闪动与入页伪下落弹簧；单一 `CustomScrollView` 承载迷你课表与圆角上浮表单面。
  - 拆出 5 个同级子组件：
    - `lib/features/course/presentation/course_mini_timetable.dart`：实时迷你课表画布（严格满足用户要求：选中星期表头无底色框/描边、7 列无列背景高亮，仅选中星期文字变色加粗；淡显同学期其他普通课、实时色块 `SpringValueBuilder(AppMotion.settle)`、直点网格落位、实时单/多门撞课提示、整周课全天预览条）。
    - `lib/features/course/presentation/course_color_selector.dart`：8 色圆点（精确 8 颗圆形 `Container`）+ 右侧色名 + 无障碍语义。
    - `lib/features/course/presentation/course_section_stepper.dart`：双端节次步进器（边界禁用、`start <= end` 联动、4 组独立 `Tooltip`/`Semantics`）。
    - `lib/features/course/presentation/course_weeks_selector.dart`：默认展开可折叠周次卡片、单行 5 等分快捷条、6 列连续融合周次色带、横向/长按滑动涂抹勾选与 `AppHaptics.tick()`。
    - `lib/features/course/presentation/course_platform_section.dart`：同名共享课程平台紧凑展示与 `_CoursePlatformDialog`。
- **测试补全与回归同步**：
  - 新增 `test/course_edit_helpers_test.dart` 与 `test/course_edit_mini_timetable_test.dart`；
  - 同步更新 `test/course_edit_exit_guard_test.dart`、`test/course_edit_load_retry_test.dart`、`test/course_edit_week_drag_test.dart`、`test/full_week_course_edit_test.dart`、`test/page_morph_test.dart`、`test/perf_regression_test.dart`；
  - 既有未改动测试 `test/course_card_test.dart`、`test/course_edit_colors_test.dart`、`test/course_edit_platforms_test.dart` 原样全绿。

### 2. 评审范围（工作区模式，相对 `unitBase = 5509b7a`）

- **Modified（10）**：`lib/core/theme/app_theme.dart`、`lib/features/course/application/course_form_provider.dart`、`lib/features/course/presentation/course_edit_screen.dart`、`lib/features/schedule/presentation/week_view.dart`、`test/course_edit_exit_guard_test.dart`、`test/course_edit_load_retry_test.dart`、`test/course_edit_week_drag_test.dart`、`test/full_week_course_edit_test.dart`、`test/page_morph_test.dart`、`test/perf_regression_test.dart`
- **New（9 代码/测试 + 1 规格）**：`lib/core/theme/course_card_color.dart`、`lib/features/course/domain/course_edit_helpers.dart`、`lib/features/course/presentation/course_color_selector.dart`、`lib/features/course/presentation/course_mini_timetable.dart`、`lib/features/course/presentation/course_platform_section.dart`、`lib/features/course/presentation/course_section_stepper.dart`、`lib/features/course/presentation/course_weeks_selector.dart`、`test/course_edit_helpers_test.dart`、`test/course_edit_mini_timetable_test.dart`、`docs/specs/2026-12-29-course-edit-redesign.md`
- **未提交状态**：全部改动留在工作树工作区，未写入 git 索引（原型 `design/prototype-course-edit*.html` 为临时选型产物，提交时可按需排除或保留于探索分支）。

### 3. 验证命令与实际结果（依据独立实施代理 Round 1 修复后实测证据；协调者 Round 2 核对工作区零新改动未重复跑全量）

1. `flutter --suppress-analytics analyze --fatal-infos --fatal-warnings` → 退出码 `0`，`No issues found! (ran in 1.4s)`
2. 11 份相关单测与组件测（`course_card_test`、`course_edit_*`、`full_week_course_edit_test`、`page_morph_test`、`perf_regression_test`）→ 退出码 `0`，`+111: All tests passed!`
3. 全量测试 `flutter --suppress-analytics test --no-pub` → 退出码 `0`，`+871: All tests passed!`
4. 红线扫描（`package:flutter/material.dart`、`BackdropFilter`、`SpringCurve`、`LayoutBuilder`）→ 0 违规匹配。

### 4. 双轴评审结论与问题处置追踪

| 轮次 | 标准轴结论 | 规格轴结论 |
| --- | --- | --- |
| Round 1 | `changes_requested`（S1–S5） | `approve`（附低严重度建议 P1–P3） |
| Round 2 | `approve`（S1–S5 全部关闭，0 新问题） | `approve`（P1–P3 全部关闭，0 新问题） |

| 编号 | 轴 / 严重度 | 问题摘要 | 处置状态 | 复审确认 |
| --- | --- | --- | --- | --- |
| `S1` | 标准轴 · 硬违规（中） | 迷你色块与整周课条未对自定义 ARGB 复用 `courseCardColor` 白字可读性处理 | `fixed`（抽至 `lib/core/theme/course_card_color.dart` 复用并补亮黄 `0xFFFFFF00` 测试） | 已关闭 |
| `S2` | 标准轴 · 判断题（中） | `course_edit_screen.dart` 2,142 行 Divergent Change | `fixed`（拆为 6 个单向无环高内聚文件，主文件降至 671 行） | 已关闭 |
| `S3` | 标准轴 · 判断题（中） | `Future.microtask` 初始化导致周一非 1–2 节入页伪下落弹簧动画 | `fixed`（`_formReady` 门控 + notifier 持有 + 周一 5–6 节首帧零位移测试） | 已关闭 |
| `S4` | 标准轴 · 判断题（低） | 脏态订阅重复且无布尔隔离；表面色硬编码散落 | `fixed`（共享 `courseHasUnsavedChangesProvider` + `saveButtonRebuilds == 1` 断言；收口 `AppColors`） | 已关闭 |
| `S5` | 标准轴 · 判断题（低） | 自绘交互控件缺无障碍语义；局部 `Builder`/IIFE 噪音；色名测试断言不实 | `fixed`（补齐 4 步进器 Tooltip/Semantics 与色点/星期/周次头语义；清理噪音；补全 8 色名断言） | 已关闭 |
| `P1` | 规格轴 · 实现不符（低） | Spec §2.3 写 `scheduleCoursesProvider`，实现为 `courseEditPeersProvider(semesterId)` | `fixed`（已同步更新 Spec §2.3） | 已关闭 |
| `P2` | 规格轴 · 实现不符（低） | `course_edit_load_retry_test.dart:104` 旧文案断言 `'课程名称'` 恒真 | `fixed`（改为 `expect(find.byType(CourseFormBody), findsNothing)`） | 已关闭 |
| `P3` | 规格轴 · 实现不符（低） | 整周课模式 `otherPeers` 仍按整周课 `id` 过滤普通课 | `fixed`（改为 `(fullWeek || id.isEmpty)` 并补跨表同 ID 测试与步进器边界联动测试） | 已关闭 |

---

## 遗留问题与未覆盖项

- **遗留问题**：无。
- **未覆盖项与原因**：尚未在真机（如小米 14 / 一加 8）上实机安装预览包验证软键盘弹起滚动手感、线性马达触感节奏与 120Hz 渲染帧耗时（本次任务范围限定于隔离工作树的代码实施与自动化验证）。
- **建议下一步**：
  1. 若需要真机体验，可在 `.claude/worktrees/course-edit-redesign` 构建预览包或在确认后将本工作树代码提交到 `feature/course-edit-redesign`（注意提交时按惯例排除一次性原型 `design/prototype-course-edit*.html`）。
  2. 注意主目录 `develop` 当前存在并行进行的 `course-palette-selection` 改动（涉及 `app_constants.dart`、`course_edit_screen.dart`、`week_view.dart` 等），待 `develop` 落地后再合并本分支并处理两处在 `course_edit_screen.dart` / `course_card_color.dart` 的配色接口汇合。
