# Spec：完整响应式深化（`当前学期` 流与 `查看周` 归属收敛）

> 基线：`develop @ bab8c24`（946/946 Dart 测试通过，`flutter analyze --fatal-infos --fatal-warnings` 零问题）。
> 架构评审来源：`%TEMP%\architecture-review-20270102.html` Candidate 3。

## 目标与范围

将 `学期` 读取统一为与 `课程` / `整周课` / `课程平台` 一致的 Drift 响应式数据库流，并将 `查看周` 的生命周期归属收敛到 `SelectedWeekNotifier` 自身，彻底移除手动失效协调器 `SemesterMutations` 与 `BackupService.restore` 的跨层缓存失效清单，消除 `features/semester -> features/schedule` 反向依赖。

不触碰 `WeekView` / `ScheduleZoomController` / `WeekRulerOverlay` / `LiquidGlassSurface` / `PageMorphRoute` 渲染热路径，完整守住 `docs/adr/0004` 与 `perf_regression_test.dart`。

---

## 现有问题（Shallowness & Leakage）

1. **半响应式分裂**：`课程`（`scheduleCoursesProvider`）、`整周课`（`scheduleFullWeekCoursesProvider`）和 `课程平台`（`coursePlatformsProvider`）均由 Drift `watch*` 驱动，而 `当前学期`（`activeSemesterProvider`）与学期列表（`semestersProvider`）仍是 `FutureProvider`，每次写入必须手工失效多个下游 Provider。
2. **手动失效协调器与反向依赖**：`SemesterMutations`（`lib/features/semester/application/semester_mutations.dart`）为了同步刷新 `activeSemesterProvider`、`semestersProvider`、`scheduleCoursesProvider` 并在切换 `当前学期` 时重置 `selectedWeekProvider`，被迫引入 `features/semester -> features/schedule` 反向依赖；`BackupService.restore()` 又复制了几乎相同的失效清单。
3. **真实一致性缺口**：
   - `BackupService.restore()` 恢复备份切换为不同 `当前学期` 时，没有重置 `查看周`，课表页仍停留在旧学期的查看周上；
   - 同一 `当前学期` 总周数缩短时，`SelectedWeekNotifier` 不会主动把 `查看周` 钳制到 `1..totalWeeks` 内；
   - `Semester` 缺少值相等性（`==` / `hashCode`），导致流去重与 `WidgetService._lastSync` 快照去重无法按值比较。

---

## 深模块设计（Seam & Interface）

### 1. `Semester` 值相等性（`lib/core/models/semester.dart`）
- 补齐 `operator ==` 与 `hashCode`（覆盖 `id`、`name`、`startDate`、`totalWeeks`、`currentWeekOverride`，语义与 `Course` 一致）。

### 2. `SemesterRepository` 响应式流 Seam（`lib/data/repositories/semester_repository.dart`）
- 通过内部统一的 `_watchSemestersTable` 订阅 Drift 官方表变更总线 `_db.tableUpdates(TableUpdateQuery.onTable(_db.semesters))`，在表提交变更后串行重读并去重推送（避免 `QueryStream.markAsClosed` 取消订阅时留下 `Timer.run` 导致 `FakeAsync` 测试残留计时器或 `database.close()` 挂起）；
- 新增 `Stream<Semester?> watchActiveSemester()`：
  - 基于 `getActiveSemester()` 驱动首读与后续表变更重读，保留「空库自动播种首个学期、全未启用时回退启用首个学期」的幂等语义；
  - 基于 `Semester ==` 去重（仅当字段实际变化时推送），编辑非 `当前学期` 时不向 `activeSemesterProvider` 发出冗余事件。
- 新增 `Stream<List<Semester>> watchSemesters()`：
  - 在同一读取快照内按 `当前学期` 置顶、其余按 `startDate` 倒序排列后映射为领域模型 `List<Semester>`，并以 `listsEqual` 去重；
  - 不在 `watchSemesters()` 内部主动播种（与 `getSemesters()` 保持只读契约一致）。

### 3. `semester_providers.dart` 纯响应式化（`lib/features/semester/application/semester_providers.dart`）
- `activeSemesterProvider`：`StreamProvider<Semester?>`（非 `autoDispose`），直接委托 `semesterRepositoryProvider.watchActiveSemester()`。
- `semestersProvider`：`StreamProvider.autoDispose<List<Semester>>`，先等待 `ref.watch(activeSemesterProvider.selectAsync((_) => true))`（确保空库首次直接读取列表时先完成播种，且当 `当前学期` 上游失败时列表页同样进入失败重试态），随后 `yield* repo.watchSemesters()`；切换 `当前学期` 时不重建流，由同一数据库快照原子重排。
- `scheduleCoursesProvider` 与 `scheduleFullWeekCoursesProvider`：经 `activeSemesterProvider.select((s) => s.whenData((v) => v?.id))` 仅在 `当前学期` 的 `id`（或加载/错误态）变化时切换下游流——保留上游错误传播，同时编辑同一学期的名称 / `当前周` / `总周数` 时不重建课程流。

### 4. `SelectedWeekNotifier` 接管 `查看周` 生命周期（`lib/features/schedule/application/schedule_providers.dart`）
- 以 `String? _activeSemesterId` + `bool _hasManualSelection` 替换原一次性 `bool _initialized`：
  - 忽略 `next.isLoading` 与 `semester == null`；
  - **首次加载且此前未调用过 `goTo`**：记录 `_activeSemesterId = semester.id`，定位到 `clampWeek(currentWeekOf(semester, now()), semester.totalWeeks)`；
  - **首次加载前已调用 `goTo`**：记录 `_activeSemesterId = semester.id`，保留手动选择并钳制到 `1..semester.totalWeeks`；
  - **`当前学期` 切换（`_activeSemesterId != null && _activeSemesterId != semester.id`）**：更新 `_activeSemesterId = semester.id`，重置 `查看周` 为 `clampWeek(currentWeekOf(semester, now()), semester.totalWeeks)`——统一覆盖切换学期、新建并设为当前、删除回退、以及 `BackupService.restore()`；
  - **同一 `当前学期` 更新或重试重载（`_activeSemesterId == semester.id`）**：保留当前 `查看周`，仅在超出新 `totalWeeks` 时经 `clampWeek(state, semester.totalWeeks)` 安全钳制。

### 5. 删除 `SemesterMutations` 与清理手动失效清单
- **删除**：`lib/features/semester/application/semester_mutations.dart`。
- `SemesterFormNotifier`（`lib/features/semester/application/semester_form_provider.dart`）：直接注入 `SemesterRepository`，`save()` 调用 `upsert(s, activate: activate)`，`delete()` 调用 `delete(state.id)`。
- `SemesterScreen`（`lib/features/semester/presentation/semester_screen.dart`）：「设为当前学期」按钮直接调用 `ref.read(semesterRepositoryProvider).setActive(widget.initial!.id)`。
- `ScheduleScreen`（`lib/features/schedule/presentation/schedule_screen.dart`）：`_setCurrentWeek` 直接调用 `ref.read(semesterRepositoryProvider).upsert(semester.copyWith(currentWeekOverride: week))`。
- `BackupService`（`lib/features/settings/application/backup_service.dart`）：移除 `restore()` 中的 3 行手工 `_ref.invalidate(...)`，全部交由 Drift 事务提交后的响应式流自动驱动（同时覆盖不同 `id` 与同 `id` 恢复）。
- 同步更新 `AGENTS.md` 中 `activeSemesterProvider` 类型说明（`FutureProvider` → `StreamProvider`）。

---

## 验证策略（TDD）

1. **新增接口级测试**（`test/reactive_semester_and_viewed_week_test.dart`）：
   - `Semester` 值相等与 `hashCode`（含 `currentWeekOverride` 差异）；
   - `SemesterRepository.watchActiveSemester()` 空库自动播种、切换/编辑/删除回退推送、编辑非 `当前学期` 不重复推送；
   - `SemesterRepository.watchSemesters()` 实时反映新增/修改/删除并维持「当前学期置顶 + 开学日期倒序」；
   - `semestersProvider` 上游 `activeSemesterProvider` 失败时进入错误态，恢复后重新产出排序列表；
   - `scheduleCoursesProvider` 在同一学期编辑名称/当前周时不重建流，切换学期时切换流；
   - `SelectedWeekNotifier`：首屏定位、加载前手动 `goTo` 保留、同一学期编辑与 `invalidate` 重试保留、同一学期缩短总周数钳制、切换学期/删除回退/`BackupService.restore()` 恢复不同学期时自动重置 `查看周`；
   - `BackupService.restore()` 在恢复相同 `id` 与不同 `id` 学期时，`activeSemesterProvider`、`semestersProvider`、`scheduleCoursesProvider`、`scheduleFullWeekCoursesProvider` 均自动刷新。
2. **迁移受影响的既有测试**：
   - 将 override `activeSemesterProvider.overrideWith((ref) async => ...)` 迁移为 `StreamProvider` 形式（`(ref) => Stream.value(...)` 或 `async*`）；
   - 将直接调用 `semesterMutationsProvider` 的测试迁移到 `semesterRepositoryProvider`（并在直接读取响应式流时等待流推送完成）；
   - 将 `semester_load_retry_test.dart` 的 `_FlakySemesterRepository` 迁移为覆写 `watchSemesters()`。
3. **验证门禁**：
   - `flutter analyze --fatal-infos --fatal-warnings` 零问题；
   - `flutter test` 全量通过；
   - 提交至 `develop` 后执行双轴 `/code-review`（Standards + Spec）。
