import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/backup_repository.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/backup_service.dart';

import 'support/provider_wait.dart';

class _CountingCourseRepository extends CourseRepository {
  _CountingCourseRepository(super.database);

  final watchedSemesterIds = <String>[];

  @override
  Stream<List<Course>> watchCourses(String semesterId) {
    watchedSemesterIds.add(semesterId);
    return super.watchCourses(semesterId);
  }
}

class _CountingFullWeekCourseRepository extends FullWeekCourseRepository {
  _CountingFullWeekCourseRepository(super.database);

  final watchedSemesterIds = <String>[];

  @override
  Stream<List<FullWeekCourse>> watch(String semesterId) {
    watchedSemesterIds.add(semesterId);
    return super.watch(semesterId);
  }
}

class _CountingSemesterRepository extends SemesterRepository {
  _CountingSemesterRepository(super.database);

  int watchSemestersCalls = 0;

  @override
  Stream<List<Semester>> watchSemesters() {
    watchSemestersCalls++;
    return super.watchSemesters();
  }
}

class _FailOnceOnNextReadSemesterRepository extends SemesterRepository {
  _FailOnceOnNextReadSemesterRepository(super.database);

  bool failNext = false;

  @override
  Future<Semester?> getActiveSemester() async {
    if (failNext) {
      failNext = false;
      throw StateError('transient active read failure');
    }
    return super.getActiveSemester();
  }
}

Future<void> _waitUntil(
  bool Function() condition, {
  required String description,
  Duration timeout = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for $description');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  test('Semester 值相等与 hashCode 覆盖全部字段', () {
    final base = Semester(
      id: 's1',
      name: '2026 秋',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
      currentWeekOverride: 3,
    );
    final identicalCopy = Semester(
      id: 's1',
      name: '2026 秋',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
      currentWeekOverride: 3,
    );

    expect(base, equals(identicalCopy));
    expect(base.hashCode, equals(identicalCopy.hashCode));
    expect(base, isNot(equals(base.copyWith(id: 's2'))));
    expect(base, isNot(equals(base.copyWith(name: '改名'))));
    expect(
      base,
      isNot(equals(base.copyWith(startDate: DateTime(2026, 9, 14)))),
    );
    expect(base, isNot(equals(base.copyWith(totalWeeks: 16))));
    expect(base, isNot(equals(base.copyWith(currentWeekOverride: 4))));
    expect(base, isNot(equals(base.copyWith(currentWeekOverride: null))));
  });

  test('watchActiveSemester 空库自动播种，切换/编辑/删除回退持续推送且忽略非当前学期改动', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repo = SemesterRepository(database);

    final emissions = <Semester?>[];
    final sub = repo.watchActiveSemester().listen(emissions.add);
    addTearDown(sub.cancel);

    // 1. 首次订阅空库自动播种当前学期
    await _waitUntil(() => emissions.length >= 1, description: 'initial seed');
    final seeded = emissions.single!;
    expect(seeded.name, '我的学期');

    // 2. 插入非当前学期不应向当前学期流发出冗余事件
    final second = Semester(
      id: 's2',
      name: '非当前学期',
      startDate: DateTime(2027, 2, 22),
      totalWeeks: 18,
    );
    await repo.upsert(second);
    await repo.upsert(second.copyWith(name: '非当前改名'));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(emissions, hasLength(1));

    // 3. 切换当前学期推送新当前学期
    await repo.setActive('s2');
    await _waitUntil(() => emissions.length >= 2, description: 'switch to s2');
    expect(emissions.last?.id, 's2');
    expect(emissions.last?.name, '非当前改名');

    // 4. 编辑当前学期字段推送更新后的对象
    await repo.upsert(second.copyWith(name: '当前学期改名', currentWeekOverride: 6));
    await _waitUntil(() => emissions.length >= 3, description: 'edit active');
    expect(emissions.last?.name, '当前学期改名');
    expect(emissions.last?.currentWeekOverride, 6);

    // 5. 删除当前学期后自动回退并推送剩余学期
    await repo.delete('s2');
    await _waitUntil(() => emissions.length >= 4, description: 'delete fallback');
    expect(emissions.last?.id, seeded.id);
  });

  test('watchActiveSemester 初始全部未启用时回退启用首个学期，错误后恢复同值不被去重吞掉', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repo = _FailOnceOnNextReadSemesterRepository(database);

    // 插入两行均未启用的学期
    final s1 = Semester(
      id: 's1',
      name: '首个学期',
      startDate: DateTime(2026, 2, 23),
      totalWeeks: 18,
    );
    final s2 = Semester(
      id: 's2',
      name: '次学期',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
    );
    await repo.upsert(s1);
    await repo.upsert(s2);

    final values = <Semester?>[];
    final errors = <Object>[];
    final sub = repo.watchActiveSemester().listen(
      values.add,
      onError: errors.add,
    );
    addTearDown(sub.cancel);

    // 1. 全未启用时回退启用首个学期 s1
    await _waitUntil(() => values.length == 1, description: 'all-inactive fallback');
    expect(values.single?.id, 's1');

    // 2. 下一次表变更触发瞬时读取失败 -> 流向下游报错
    repo.failNext = true;
    await repo.upsert(s2.copyWith(name: '触发一次报错'));
    await _waitUntil(() => errors.length == 1, description: 'transient error');
    expect(errors.single, isA<StateError>());

    // 3. 随后恢复并再次读出与报错前完全相同的 s1 -> 必须重新推送而非被去重吞掉
    await repo.upsert(s2.copyWith(name: '触发恢复同值'));
    await _waitUntil(() => values.length == 2, description: 'same-value recovery');
    expect(values.last, equals(s1));
  });

  test('watchSemesters 空库只读不播种，实时反映新增/修改/切换/删除并按列表去重', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repo = SemesterRepository(database);

    final latest = <List<Semester>>[];
    final sub = repo.watchSemesters().listen(latest.add);
    addTearDown(sub.cancel);

    // 1. 空库首次订阅仅发出空列表且不主动播种
    await _waitUntil(() => latest.isNotEmpty, description: 'initial empty list');
    expect(latest.single, isEmpty);
    expect(await repo.getSemesters(), isEmpty);

    // 2. 订阅期间实时新增（含当前学期与非当前学期）
    final sOld = Semester(
      id: 'old',
      name: '2025 秋',
      startDate: DateTime(2025, 9, 1),
      totalWeeks: 18,
    );
    final sMid = Semester(
      id: 'mid',
      name: '2026 春',
      startDate: DateTime(2026, 2, 23),
      totalWeeks: 18,
    );
    final sNew = Semester(
      id: 'new',
      name: '2026 秋',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
    );
    await repo.upsert(sOld, activate: true);
    await repo.upsert(sMid);
    await repo.upsert(sNew);

    // 当前学期 old 置顶，其余按开学日期倒序 [new, mid]
    await _waitUntil(
      () => latest.last.map((s) => s.id).join(',') == 'old,new,mid',
      description: 'live insert order [old, new, mid]',
    );

    // 3. 订阅期间实时修改名称与开学日期（mid 改成晚于 new，应触发重排 [old, mid, new]）
    final midMoved = sMid.copyWith(
      name: '2027 春',
      startDate: DateTime(2027, 2, 22),
    );
    await repo.upsert(midMoved);
    await _waitUntil(
      () =>
          latest.last.map((s) => s.id).join(',') == 'old,mid,new' &&
          latest.last[1].name == '2027 春',
      description: 'live edit & re-sort [old, mid, new]',
    );

    // 4. 相同内容重复写入应由 listsEqual 去重，不再多推事件
    final countBeforeNoop = latest.length;
    await repo.upsert(midMoved);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(latest.length, countBeforeNoop);

    // 5. 切换当前学期为 new，列表原子重排为 [new, mid, old]
    await repo.setActive('new');
    await _waitUntil(
      () => latest.last.map((s) => s.id).join(',') == 'new,mid,old',
      description: 'switch active to new',
    );

    // 6. 删除 mid 后立即推送 [new, old]
    await repo.delete('mid');
    await _waitUntil(
      () => latest.last.map((s) => s.id).join(',') == 'new,old',
      description: 'delete mid',
    );
  });

  test('semestersProvider 切换当前学期时不重建流，当前学期上游失败时进入错误态并可恢复', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final countingRepo = _CountingSemesterRepository(database);
    await countingRepo.upsert(
      Semester(
        id: 'old',
        name: '旧学期',
        startDate: DateTime(2026, 2, 23),
        totalWeeks: 18,
      ),
    );
    await countingRepo.upsert(
      Semester(
        id: 'cur',
        name: '当前学期',
        startDate: DateTime(2026, 9, 7),
        totalWeeks: 18,
      ),
      activate: true,
    );

    var fail = true;
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        semesterRepositoryProvider.overrideWithValue(countingRepo),
        activeSemesterProvider.overrideWith((ref) {
          if (fail) {
            return Stream<Semester?>.error(StateError('active stream failed'));
          }
          return ref.watch(semesterRepositoryProvider).watchActiveSemester();
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(semestersProvider, (_, __) {});

    await expectLater(
      container.read(semestersProvider.future),
      throwsA(isA<StateError>()),
    );

    fail = false;
    container.invalidate(activeSemesterProvider);
    container.invalidate(semestersProvider);

    final list = await waitForAsyncData(
      container,
      semestersProvider,
      (v) => v.length == 2 && v.first.id == 'cur',
    );
    expect(list.map((s) => s.id), ['cur', 'old']);
    expect(countingRepo.watchSemestersCalls, 1);

    // 切换当前学期为 old：列表原子重排，但 watchSemesters 流未被重建
    await countingRepo.setActive('old');
    final reordered = await waitForAsyncData(
      container,
      semestersProvider,
      (v) => v.length == 2 && v.first.id == 'old',
    );
    expect(reordered.map((s) => s.id), ['old', 'cur']);
    expect(countingRepo.watchSemestersCalls, 1);
  });

  test('同一当前学期更新字段时不重建普通课与整周课流，切换学期切换流，上游错误向下传播', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final semesters = SemesterRepository(database);
    final countingCourses = _CountingCourseRepository(database);
    final countingFullWeeks = _CountingFullWeekCourseRepository(database);

    final s1 = Semester(
      id: 's1',
      name: '学期一',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
    );
    final s2 = Semester(
      id: 's2',
      name: '学期二',
      startDate: DateTime(2027, 2, 22),
      totalWeeks: 18,
    );
    await semesters.upsert(s1, activate: true);
    await semesters.upsert(s2);
    await countingCourses.upsert(
      const Course(
        id: 'c1',
        semesterId: 's1',
        name: '高数',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
      ),
    );
    await countingCourses.upsert(
      const Course(
        id: 'c2',
        semesterId: 's2',
        name: '大物',
        dayOfWeek: 2,
        startSection: 3,
        endSection: 4,
      ),
    );
    await countingFullWeeks.save(
      const FullWeekCourse(
        id: 'fw1',
        semesterId: 's1',
        name: '实习一',
        weeks: [1],
      ),
    );
    await countingFullWeeks.save(
      const FullWeekCourse(
        id: 'fw2',
        semesterId: 's2',
        name: '实习二',
        weeks: [2],
      ),
    );

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        courseRepositoryProvider.overrideWithValue(countingCourses),
        fullWeekCourseRepositoryProvider.overrideWithValue(countingFullWeeks),
      ],
    );
    addTearDown(container.dispose);
    container.listen(activeSemesterProvider, (_, __) {});
    container.listen(scheduleCoursesProvider, (_, __) {});
    container.listen(scheduleFullWeekCoursesProvider, (_, __) {});

    final firstCourses = await waitForAsyncData(
      container,
      scheduleCoursesProvider,
      (v) => v.length == 1 && v.single.id == 'c1',
    );
    final firstFullWeeks = await waitForAsyncData(
      container,
      scheduleFullWeekCoursesProvider,
      (v) => v.length == 1 && v.single.id == 'fw1',
    );
    expect(firstCourses.single.name, '高数');
    expect(firstFullWeeks.single.name, '实习一');
    expect(countingCourses.watchedSemesterIds, ['s1']);
    expect(countingFullWeeks.watchedSemesterIds, ['s1']);

    // 编辑同一当前学期的名称、当前周和总周数：普通课与整周课流均不重建
    await semesters.upsert(
      s1.copyWith(name: '改名学期一', currentWeekOverride: 4, totalWeeks: 16),
    );
    await waitForAsyncData(
      container,
      activeSemesterProvider,
      (s) =>
          s?.name == '改名学期一' &&
          s?.currentWeekOverride == 4 &&
          s?.totalWeeks == 16,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countingCourses.watchedSemesterIds, ['s1']);
    expect(countingFullWeeks.watchedSemesterIds, ['s1']);

    // 切换到 s2：普通课与整周课流均自动切换到 s2
    await semesters.setActive('s2');
    final nextCourses = await waitForAsyncData(
      container,
      scheduleCoursesProvider,
      (v) => v.length == 1 && v.single.id == 'c2',
    );
    final nextFullWeeks = await waitForAsyncData(
      container,
      scheduleFullWeekCoursesProvider,
      (v) => v.length == 1 && v.single.id == 'fw2',
    );
    expect(nextCourses.single.name, '大物');
    expect(nextFullWeeks.single.name, '实习二');
    expect(countingCourses.watchedSemesterIds, ['s1', 's2']);
    expect(countingFullWeeks.watchedSemesterIds, ['s1', 's2']);

    // 上游 activeSemesterProvider 失败时，两路课程流均直接传播 AsyncError
    final errorContainer = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        activeSemesterProvider.overrideWith(
          (ref) => Stream<Semester?>.error(StateError('upstream failed')),
        ),
      ],
    );
    addTearDown(errorContainer.dispose);
    errorContainer.listen(scheduleCoursesProvider, (_, __) {});
    errorContainer.listen(scheduleFullWeekCoursesProvider, (_, __) {});
    await expectLater(
      errorContainer.read(scheduleCoursesProvider.future),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      errorContainer.read(scheduleFullWeekCoursesProvider.future),
      throwsA(isA<StateError>()),
    );
  });

  test('SelectedWeekNotifier 支持加载前手动选周保留与越界钳制，以及同学期总周数缩短钳制', () async {
    final today = DateTime(2026, 9, 23); // 开学第 3 周
    final controller = StreamController<Semester?>();
    addTearDown(controller.close);

    final container = ProviderContainer(
      overrides: [
        activeSemesterProvider.overrideWith((ref) => controller.stream),
        selectedWeekProvider.overrideWith(
          (ref) => SelectedWeekNotifier(ref, now: () => today),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(selectedWeekProvider, (_, __) {});

    // 首次加载前手动选到第 25 周，首条学期（12 周）到达后保留手动语义并钳制到 12 周
    container.read(selectedWeekProvider.notifier).goTo(25);
    expect(container.read(selectedWeekProvider), 25);

    final s1 = Semester(
      id: 's1',
      name: '学期一',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 12,
    );
    controller.add(s1);
    await waitForAsyncData(container, activeSemesterProvider, (s) => s?.id == 's1');
    expect(container.read(selectedWeekProvider), 12);

    // 同一学期改名不重置查看周
    controller.add(s1.copyWith(name: '学期一改名'));
    await waitForAsyncData(
      container,
      activeSemesterProvider,
      (s) => s?.name == '学期一改名',
    );
    expect(container.read(selectedWeekProvider), 12);

    // 同一学期总周数缩短到 8 周时，查看周安全钳制到第 8 周
    controller.add(s1.copyWith(totalWeeks: 8));
    await waitForAsyncData(
      container,
      activeSemesterProvider,
      (s) => s?.totalWeeks == 8,
    );
    expect(container.read(selectedWeekProvider), 8);
  });

  test('SelectedWeekNotifier 在切换学期、删除回退与恢复备份切换学期时自动重置查看周', () async {
    final today = DateTime(2026, 10, 22);
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final semesters = SemesterRepository(database);

    final s1 = Semester(
      id: 's1',
      name: '学期一',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
      currentWeekOverride: 2,
    );
    final s2 = Semester(
      id: 's2',
      name: '学期二',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
      currentWeekOverride: 5,
    );
    await semesters.upsert(s1, activate: true);
    await semesters.upsert(s2);

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        selectedWeekProvider.overrideWith(
          (ref) => SelectedWeekNotifier(ref, now: () => today),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(activeSemesterProvider, (_, __) {});
    container.listen(selectedWeekProvider, (_, __) {});

    // 1. 首屏定位到 s1 的当前周（第 2 周）
    await waitForProviderValue(container, selectedWeekProvider, (w) => w == 2);

    // 手动翻到第 11 周，再 invalidate 重载同一当前学期仍保留第 11 周
    container.read(selectedWeekProvider.notifier).goTo(11, totalWeeks: 18);
    expect(container.read(selectedWeekProvider), 11);
    container.invalidate(activeSemesterProvider);
    expect(container.read(activeSemesterProvider).isLoading, isTrue);
    await waitForAsyncData(container, activeSemesterProvider, (s) => s?.id == 's1');
    expect(container.read(selectedWeekProvider), 11);

    // 2. 切换当前学期到 s2 -> 查看周自动重置为第 5 周
    await semesters.setActive('s2');
    await waitForProviderValue(container, selectedWeekProvider, (w) => w == 5);

    // 3. 手动翻到第 10 周后删除当前学期 s2 -> 回退到 s1 并重置查看周为第 2 周
    container.read(selectedWeekProvider.notifier).goTo(10, totalWeeks: 18);
    await semesters.delete('s2');
    await waitForProviderValue(container, selectedWeekProvider, (w) => w == 2);

    // 4. 手动翻到第 14 周后经 BackupService.restore 恢复到不同学期 -> 自动重置查看周为第 6 周
    container.read(selectedWeekProvider.notifier).goTo(14, totalWeeks: 18);
    final backup = BackupFile.parse(
      jsonEncode({
        'app': 'recess',
        'version': 2,
        'semesters': [
          {
            'id': 'restored-s',
            'name': '恢复学期',
            'startDate': '2026-09-07',
            'totalWeeks': 16,
            'currentWeekOverride': 6,
            'isActive': true,
            'courses': <Object>[],
            'fullWeekCourses': <Object>[],
          },
        ],
      }),
    );
    await container.read(backupServiceProvider).restore(backup);
    await waitForProviderValue(container, selectedWeekProvider, (w) => w == 6);
  });

  test('BackupService.restore 恢复同 id 与不同 id 备份均自动刷新全部数据库流', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final semesters = SemesterRepository(database);
    final courses = CourseRepository(database);
    final fullWeeks = FullWeekCourseRepository(database);

    await semesters.upsert(
      Semester(
        id: 'same-id',
        name: '原学期',
        startDate: DateTime(2026, 9, 7),
        totalWeeks: 18,
      ),
      activate: true,
    );
    await courses.upsert(
      const Course(
        id: 'old-c',
        semesterId: 'same-id',
        name: '旧普通课',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1],
      ),
    );
    await fullWeeks.save(
      const FullWeekCourse(
        id: 'old-fw',
        semesterId: 'same-id',
        name: '旧整周课',
        weeks: [2],
      ),
    );

    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    container.listen(activeSemesterProvider, (_, __) {});
    container.listen(semestersProvider, (_, __) {});
    container.listen(scheduleCoursesProvider, (_, __) {});
    container.listen(scheduleFullWeekCoursesProvider, (_, __) {});

    await waitForAsyncData(
      container,
      scheduleCoursesProvider,
      (v) => v.length == 1 && v.single.name == '旧普通课',
    );
    await waitForAsyncData(
      container,
      scheduleFullWeekCoursesProvider,
      (v) => v.length == 1 && v.single.name == '旧整周课',
    );

    // 1. 恢复相同 id 但内容不同的备份
    await container.read(backupServiceProvider).restore(
      BackupFile.parse(
        jsonEncode({
          'app': 'recess',
          'version': 2,
          'semesters': [
            {
              'id': 'same-id',
              'name': '同ID恢复学期',
              'startDate': '2026-09-07',
              'totalWeeks': 16,
              'isActive': true,
              'courses': [
                {
                  'id': 'same-c2',
                  'name': '同ID新普通课',
                  'dayOfWeek': 2,
                  'startSection': 3,
                  'endSection': 4,
                  'weeks': [1],
                },
              ],
              'fullWeekCourses': [
                {
                  'id': 'same-fw2',
                  'name': '同ID新整周课',
                  'weeks': [3],
                },
              ],
            },
          ],
        }),
      ),
    );

    expect(
      (await waitForAsyncData(
        container,
        activeSemesterProvider,
        (s) => s?.name == '同ID恢复学期',
      ))
          ?.totalWeeks,
      16,
    );
    expect(
      (await waitForAsyncData(
        container,
        semestersProvider,
        (v) => v.length == 1 && v.single.name == '同ID恢复学期',
      ))
          .single
          .id,
      'same-id',
    );
    expect(
      (await waitForAsyncData(
        container,
        scheduleCoursesProvider,
        (v) => v.length == 1 && v.single.name == '同ID新普通课',
      ))
          .single
          .id,
      'same-c2',
    );
    expect(
      (await waitForAsyncData(
        container,
        scheduleFullWeekCoursesProvider,
        (v) => v.length == 1 && v.single.name == '同ID新整周课',
      ))
          .single
          .id,
      'same-fw2',
    );

    // 2. 恢复不同 id 的备份
    await container.read(backupServiceProvider).restore(
      BackupFile.parse(
        jsonEncode({
          'app': 'recess',
          'version': 2,
          'semesters': [
            {
              'id': 'other-id',
              'name': '新ID恢复学期',
              'startDate': '2027-02-22',
              'totalWeeks': 18,
              'isActive': true,
              'courses': [
                {
                  'id': 'other-c',
                  'name': '新ID普通课',
                  'dayOfWeek': 3,
                  'startSection': 1,
                  'endSection': 2,
                  'weeks': [1],
                },
              ],
              'fullWeekCourses': [
                {
                  'id': 'other-fw',
                  'name': '新ID整周课',
                  'weeks': [4],
                },
              ],
            },
          ],
        }),
      ),
    );

    expect(
      (await waitForAsyncData(
        container,
        activeSemesterProvider,
        (s) => s?.id == 'other-id',
      ))
          ?.name,
      '新ID恢复学期',
    );
    expect(
      (await waitForAsyncData(
        container,
        semestersProvider,
        (v) => v.length == 1 && v.single.id == 'other-id',
      ))
          .single
          .name,
      '新ID恢复学期',
    );
    expect(
      (await waitForAsyncData(
        container,
        scheduleCoursesProvider,
        (v) => v.length == 1 && v.single.id == 'other-c',
      ))
          .single
          .name,
      '新ID普通课',
    );
    expect(
      (await waitForAsyncData(
        container,
        scheduleFullWeekCoursesProvider,
        (v) => v.length == 1 && v.single.id == 'other-fw',
      ))
          .single
          .name,
      '新ID整周课',
    );
  });
}
