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

    Future<void> waitForCount(int count) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (emissions.length < count) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Timed out waiting for $count emissions, got ${emissions.length}');
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    // 1. 首次订阅空库自动播种当前学期
    await waitForCount(1);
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
    await waitForCount(2);
    expect(emissions.last?.id, 's2');
    expect(emissions.last?.name, '非当前改名');

    // 4. 编辑当前学期字段推送更新后的对象
    await repo.upsert(second.copyWith(name: '已激活改名', currentWeekOverride: 6));
    await waitForCount(3);
    expect(emissions.last?.name, '已激活改名');
    expect(emissions.last?.currentWeekOverride, 6);

    // 5. 删除当前学期后自动回退并推送剩余学期
    await repo.delete('s2');
    await waitForCount(4);
    expect(emissions.last?.id, seeded.id);
  });

  test('watchSemesters 实时推送并保持当前学期置顶与开学日期倒序', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repo = SemesterRepository(database);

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

    final latest = <List<Semester>>[];
    final sub = repo.watchSemesters().listen(latest.add);
    addTearDown(sub.cancel);

    Future<void> waitForIds(List<String> expected) async {
      final deadline = DateTime.now().add(const Duration(seconds: 5));
      while (latest.isEmpty ||
          latest.last.map((s) => s.id).toList().join(',') !=
              expected.join(',')) {
        if (DateTime.now().isAfter(deadline)) {
          fail(
            'Expected order $expected, got ${latest.isEmpty ? 'none' : latest.last.map((s) => s.id).toList()}',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    }

    // 当前学期 old 置顶，其余按开学日期倒序 [new, mid]
    await waitForIds(['old', 'new', 'mid']);

    // 切换当前学期为 mid，列表原子重排为 [mid, new, old]
    await repo.setActive('mid');
    await waitForIds(['mid', 'new', 'old']);

    // 删除 new 后立即推送 [mid, old]
    await repo.delete('new');
    await waitForIds(['mid', 'old']);
  });

  test('semestersProvider 在当前学期上游失败时进入错误态，恢复后产出排序列表', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final repo = SemesterRepository(database);
    await repo.upsert(
      Semester(
        id: 'old',
        name: '旧学期',
        startDate: DateTime(2026, 2, 23),
        totalWeeks: 18,
      ),
    );
    await repo.upsert(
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
      (v) => v.length == 2,
    );
    expect(list.map((s) => s.id), ['cur', 'old']);
  });

  test('同一当前学期更新字段时不重建课程流，切换当前学期时切换课程流', () async {
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    final semesters = SemesterRepository(database);
    final countingCourses = _CountingCourseRepository(database);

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

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        courseRepositoryProvider.overrideWithValue(countingCourses),
      ],
    );
    addTearDown(container.dispose);
    container.listen(activeSemesterProvider, (_, __) {});
    container.listen(scheduleCoursesProvider, (_, __) {});

    final firstCourses = await waitForAsyncData(
      container,
      scheduleCoursesProvider,
      (v) => v.length == 1 && v.single.id == 'c1',
    );
    expect(firstCourses.single.name, '高数');
    expect(countingCourses.watchedSemesterIds, ['s1']);

    // 编辑同一当前学期的名称和当前周：activeSemesterProvider 更新，但课程流不重建
    await semesters.upsert(s1.copyWith(name: '改名学期一', currentWeekOverride: 4));
    await waitForAsyncData(
      container,
      activeSemesterProvider,
      (s) => s?.name == '改名学期一' && s?.currentWeekOverride == 4,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(countingCourses.watchedSemesterIds, ['s1']);

    // 切换到 s2：课程流自动切换到 s2
    await semesters.setActive('s2');
    final nextCourses = await waitForAsyncData(
      container,
      scheduleCoursesProvider,
      (v) => v.length == 1 && v.single.id == 'c2',
    );
    expect(nextCourses.single.name, '大物');
    expect(countingCourses.watchedSemesterIds, ['s1', 's2']);
  });

  test('SelectedWeekNotifier 支持首屏定位、加载前手动选周保留与同周期缩短钳制', () async {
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

    // 首次加载前手动选到第 12 周，首条学期到达后保留该查看周
    container.read(selectedWeekProvider.notifier).goTo(12, totalWeeks: 18);
    expect(container.read(selectedWeekProvider), 12);

    final s1 = Semester(
      id: 's1',
      name: '学期一',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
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
