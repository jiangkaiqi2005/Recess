import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_platform_repository.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/application/course_edit_session.dart';

class _NoActiveSemesterRepository extends SemesterRepository {
  _NoActiveSemesterRepository(super.database);

  @override
  Future<Semester?> getActiveSemester() async => null;
}

class _DelayedPlatformRepository extends CoursePlatformRepository {
  final Map<String, Completer<void>> gates;

  _DelayedPlatformRepository(super.database, this.gates);

  @override
  Future<List<CoursePlatform>> getPlatforms(
    String semesterId,
    String courseName,
  ) async {
    final gate = gates[courseName];
    if (gate != null) await gate.future;
    return super.getPlatforms(semesterId, courseName);
  }
}

void main() {
  late db.AppDatabase database;
  late CourseRepository courses;
  late FullWeekCourseRepository fullWeekCourses;
  late CoursePlatformRepository platforms;
  late SemesterRepository semesters;
  late ProviderContainer container;

  const online = CoursePlatform(
    purpose: CoursePlatformPurpose.onlineCourse,
    name: '学习通',
  );
  const homework = CoursePlatform(
    purpose: CoursePlatformPurpose.homework,
    name: '雨课堂',
  );
  const lab = CoursePlatform(
    purpose: CoursePlatformPurpose.lab,
    name: '头歌',
  );
  const existing = Course(
    id: 'c1',
    semesterId: 's1',
    name: '操作系统',
    dayOfWeek: 1,
    startSection: 1,
    endSection: 2,
    weeks: [1],
  );

  setUp(() async {
    database = db.AppDatabase(NativeDatabase.memory());
    courses = CourseRepository(database);
    fullWeekCourses = FullWeekCourseRepository(database);
    platforms = CoursePlatformRepository(database);
    semesters = SemesterRepository(database);
    await semesters.upsert(
      Semester(
        id: 's1',
        name: '2026秋',
        startDate: DateTime(2026, 9, 7),
        totalWeeks: 18,
      ),
      activate: true,
    );
    await courses.upsert(existing);
    await platforms.replacePlatforms('s1', '操作系统', [online]);
    container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await database.close();
  });

  Future<CourseEditSessionNotifier> openSession(CourseEditTarget target) async {
    final sub = container.listen(courseEditSessionProvider(target), (_, __) {});
    addTearDown(sub.close);
    await container.read(courseEditSessionProvider(target).future);
    return container.read(courseEditSessionProvider(target).notifier);
  }

  CourseEditState readState(CourseEditTarget target) =>
      container.read(courseEditSessionProvider(target)).requireValue;

  group('CourseEditTarget 路由编解码与值相等', () {
    test('往返编解码 create / edit / copy / editFullWeek 保持既有协议', () {
      const create = CourseEditTarget.create();
      const edit = CourseEditTarget.edit('c1');
      const copy = CourseEditTarget.copy('c1');
      const fullWeek = CourseEditTarget.editFullWeek('f1');

      expect(create.toRouteExtra(), isNull);
      expect(edit.toRouteExtra(), 'c1');
      expect(copy.toRouteExtra(), 'copy:c1');
      expect(fullWeek.toRouteExtra(), 'fullweek:f1');

      expect(CourseEditTarget.fromRouteExtra(null), create);
      expect(CourseEditTarget.fromRouteExtra(''), create);
      expect(CourseEditTarget.fromRouteExtra('c1'), edit);
      expect(CourseEditTarget.fromRouteExtra('copy:c1'), copy);
      expect(CourseEditTarget.fromRouteExtra('fullweek:f1'), fullWeek);
      expect(CourseEditTarget.fromRouteExtra(fullWeek), fullWeek);
    });
  });

  group('原子水合与平台局部性', () {
    test('编辑已有课程时原子加载课程、初始平台与同学期其他课，未改前为干净态', () async {
      await courses.upsert(existing.copyWith(id: 'c2', name: '数据结构'));
      const target = CourseEditTarget.edit('c1');
      await openSession(target);

      final state = readState(target);
      expect(state.draft, existing);
      expect(state.initialPlatforms, [online]);
      expect(state.platforms, [online]);
      expect(state.peers.map((c) => c.id), ['c2']);
      expect(state.totalWeeks, 18);
      expect(state.hasUnsavedChanges, isFalse);
    });

    test('整周课与普通课 ID 相同时，peers 仍保留全部普通课不误过滤', () async {
      await fullWeekCourses.addAll('s1', const [
        FullWeekCourse(
          id: 'c1',
          semesterId: 's1',
          name: '课程设计',
          weeks: [17],
        ),
      ]);
      const target = CourseEditTarget.editFullWeek('c1');
      await openSession(target);

      final state = readState(target);
      expect(state.isFullWeek, isTrue);
      expect(state.peers.map((c) => c.id), ['c1']);
    });

    test('保存时课程名变了，平台跟着迁移到新名下且仅改名时 slotChanged 为 false', () async {
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      await session.setName('操作系统原理');
      expect(readState(target).platforms, [online]);
      expect(readState(target).hasUnsavedChanges, isTrue);

      final result = await session.save();
      expect(result, isA<CourseSaved>());
      expect((result as CourseSaved).slotChanged, isFalse);

      expect(await platforms.getPlatforms('s1', '操作系统原理'), [online]);
      expect(await platforms.getPlatforms('s1', '操作系统'), isEmpty);
    });

    test('改名后再改平台：写到新名下的正是看到的列表', () async {
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      session.addPlatform(homework);
      await session.setName('操作系统原理');
      expect(readState(target).platforms, [online, homework]);

      expect(await session.save(), isA<CourseSaved>());
      expect(await platforms.getPlatforms('s1', '操作系统原理'), [online, homework]);
    });

    test('新建课程填已有课程名并添加平台，保留该名下原有平台', () async {
      const target = CourseEditTarget.create();
      final session = await openSession(target);
      await session.setName('操作系统');
      expect(readState(target).platforms, [online]);

      session.addPlatform(homework);
      expect(await session.save(), isA<CourseSaved>());
      expect(await platforms.getPlatforms('s1', '操作系统'), [online, homework]);
    });

    test('复制课程改回原名并添加平台，保留原名下的平台', () async {
      const target = CourseEditTarget.copy('c1');
      final session = await openSession(target);
      expect(readState(target).draft.name, '操作系统（副本）');
      expect(readState(target).platforms, isEmpty);

      await session.setName('操作系统');
      expect(readState(target).platforms, [online]);

      session.addPlatform(homework);
      expect(await session.save(), isA<CourseSaved>());
      expect(await platforms.getPlatforms('s1', '操作系统'), [online, homework]);
      expect(await platforms.getPlatforms('s1', '操作系统（副本）'), isEmpty);
    });

    test('把有平台的课改名成另一门有平台的课：显示并编辑目标名下的平台，不被原列表覆盖', () async {
      await courses.upsert(existing.copyWith(id: 'c2', name: '编译原理'));
      await platforms.replacePlatforms('s1', '编译原理', [lab]);
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      session.addPlatform(homework);

      await session.setName('编译原理');
      expect(readState(target).platforms, [lab]);
      session.addPlatform(online);
      expect(await session.save(), isA<CourseSaved>());

      expect(await platforms.getPlatforms('s1', '编译原理'), [lab, online]);
      expect(await platforms.getPlatforms('s1', '操作系统'), isEmpty);
    });

    test('来回改名不丢失某个名字下已做的改动，改回原状态后脏态归零', () async {
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      session.addPlatform(homework);
      await session.setName('操作');
      await session.setName('操作系统');
      expect(readState(target).platforms, [online, homework]);
      expect(readState(target).hasUnsavedChanges, isTrue);

      session.removePlatformAt(1);
      expect(readState(target).hasUnsavedChanges, isFalse);
    });

    test('新建课程时平台同样随保存写入，且不触发改名迁移', () async {
      const target = CourseEditTarget.create();
      final session = await openSession(target);
      await session.setName('编译原理');
      session.addPlatform(homework);

      expect(await session.save(), isA<CourseSaved>());
      expect(await platforms.getPlatforms('s1', '编译原理'), [homework]);
      expect(await platforms.getPlatforms('s1', '操作系统'), [online]);
    });

    test('没有改动平台时保存不覆盖已有平台', () async {
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      session.setLocation('D1210');

      expect(await session.save(), isA<CourseSaved>());
      expect(await platforms.getPlatforms('s1', '操作系统'), [online]);
    });

    test('写平台失败时整次保存回滚，课程不会只改名一半', () async {
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      await session.setName('操作系统原理');
      session.addPlatform(homework);
      await database.customStatement('DROP TABLE course_platforms');

      await expectLater(session.save(), throwsA(anything));
      expect((await courses.getCourse('c1'))?.name, '操作系统');
    });

    test('改名后未等平台查询完成就立刻保存，会等待在途解析而不丢失平台草稿', () async {
      final gate = Completer<void>();
      final delayedContainer = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          coursePlatformRepositoryProvider.overrideWithValue(
            _DelayedPlatformRepository(database, {'操作系统原理': gate}),
          ),
        ],
      );
      addTearDown(delayedContainer.dispose);

      const target = CourseEditTarget.edit('c1');
      final sub = delayedContainer.listen(
        courseEditSessionProvider(target),
        (_, __) {},
      );
      addTearDown(sub.close);
      await delayedContainer.read(courseEditSessionProvider(target).future);
      final session = delayedContainer.read(
        courseEditSessionProvider(target).notifier,
      );

      session.addPlatform(homework);
      // 模拟 TextField 监听器即发即用，未 await setName 即立刻点击保存。
      unawaited(session.setName('操作系统原理'));
      final saveFuture = session.save();
      gate.complete();

      expect(await saveFuture, isA<CourseSaved>());
      expect(await platforms.getPlatforms('s1', '操作系统原理'), [online, homework]);
    });

    test('慢速旧课名解析晚于新课名返回时被丢弃，不覆盖新课名平台也不污染旧课名草稿', () async {
      await courses.upsert(existing.copyWith(id: 'c2', name: '编译原理'));
      await platforms.replacePlatforms('s1', '编译原理', [lab]);
      final slowGate = Completer<void>();
      final delayedContainer = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          coursePlatformRepositoryProvider.overrideWithValue(
            _DelayedPlatformRepository(database, {'中间过渡名': slowGate}),
          ),
        ],
      );
      addTearDown(delayedContainer.dispose);

      const target = CourseEditTarget.edit('c1');
      final sub = delayedContainer.listen(
        courseEditSessionProvider(target),
        (_, __) {},
      );
      addTearDown(sub.close);
      await delayedContainer.read(courseEditSessionProvider(target).future);
      final session = delayedContainer.read(
        courseEditSessionProvider(target).notifier,
      );

      session.addPlatform(homework);
      final staleFuture = session.setName('中间过渡名');
      await session.setName('编译原理');
      expect(
        delayedContainer
            .read(courseEditSessionProvider(target))
            .requireValue
            .platforms,
        [lab],
      );

      slowGate.complete();
      await staleFuture;

      expect(
        delayedContainer
            .read(courseEditSessionProvider(target))
            .requireValue
            .platforms,
        [lab],
      );
    });
  });

  group('校验、颜色同步、钟点保留与删除', () {
    test('缺少课名、缺少周次或无当前学期时返回结构化校验错误', () async {
      const createTarget = CourseEditTarget.create();
      final createSession = await openSession(createTarget);
      expect(
        await createSession.save(),
        const CourseSaveInvalid(CourseSaveValidationError.missingName),
      );

      await createSession.setName('离散数学');
      createSession.clearWeeks();
      expect(
        await createSession.save(),
        const CourseSaveInvalid(CourseSaveValidationError.missingWeeks),
      );

      // 无当前学期场景（例如仓库返回 null）
      final noSemContainer = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          semesterRepositoryProvider.overrideWithValue(
            _NoActiveSemesterRepository(database),
          ),
        ],
      );
      addTearDown(noSemContainer.dispose);
      final sub = noSemContainer.listen(
        courseEditSessionProvider(createTarget),
        (_, __) {},
      );
      addTearDown(sub.close);
      await noSemContainer.read(courseEditSessionProvider(createTarget).future);
      final noSemSession = noSemContainer.read(
        courseEditSessionProvider(createTarget).notifier,
      );
      await noSemSession.setName('离散数学');
      expect(
        await noSemSession.save(),
        const CourseSaveInvalid(CourseSaveValidationError.noActiveSemester),
      );
    });

    test('改颜色后本学期同名课程和整周课一起变色；未改颜色不覆盖同名课颜色', () async {
      const red = 0xFFE36679;
      const teal = 0xFF4BA89A;
      final sibling = existing.copyWith(id: 'c2', dayOfWeek: 3, colorValue: teal);
      final other = existing.copyWith(id: 'c3', name: '计算机网络');
      final otherSemester = existing.copyWith(id: 'c4', semesterId: 's2');
      await courses.upsert(sibling);
      await courses.upsert(other);
      await courses.upsert(otherSemester);
      await fullWeekCourses.addAll('s1', const [
        FullWeekCourse(id: 'f1', semesterId: 's1', name: '操作系统', weeks: [18]),
      ]);

      // 未改颜色：不覆盖 sibling
      const target = CourseEditTarget.edit('c1');
      final session1 = await openSession(target);
      session1.setLocation('D1210');
      expect(await session1.save(), isA<CourseSaved>());
      expect((await courses.getCourse('c2'))?.colorValue, teal);

      // 改颜色：同步同名普通课与整周课
      container.invalidate(courseEditSessionProvider(target));
      final session2 = await openSession(target);
      session2.setColor(red);
      expect(await session2.save(), isA<CourseSaved>());

      expect((await courses.getCourse('c1'))?.colorValue, red);
      expect((await courses.getCourse('c2'))?.colorValue, red);
      expect((await fullWeekCourses.getAll('s1')).single.colorValue, red);
      expect((await courses.getCourse('c3'))?.colorValue, existing.colorValue);
      expect((await courses.getCourse('c4'))?.colorValue, existing.colorValue);
    });

    test('修改时段或周次时 slotChanged 为 true；清空选填项保留独立钟点', () async {
      final timed = existing.copyWith(
        teacher: '教师甲',
        location: '教三-201',
        notes: '带电脑',
        startTime: '08:10',
        endTime: '09:40',
        useExplicitTimes: true,
      );
      await courses.upsert(timed);
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);
      session
        ..setTeacher('')
        ..setLocation('')
        ..setNotes('')
        ..setSlot(dayOfWeek: 2, startSection: 3, endSection: 4);

      final result = await session.save();
      expect(result, isA<CourseSaved>());
      expect((result as CourseSaved).slotChanged, isTrue);

      final saved = (await courses.getCourse('c1'))!;
      expect(saved.teacher, isNull);
      expect(saved.location, isNull);
      expect(saved.notes, isNull);
      expect(saved.useExplicitTimes, isTrue);
      expect((saved.startTime, saved.endTime), ('08:10', '09:40'));
      expect((saved.dayOfWeek, saved.startSection, saved.endSection), (2, 3, 4));
    });

    test('整周课清空选填项并保存及删除走整周课仓库', () async {
      await fullWeekCourses.addAll('s1', const [
        FullWeekCourse(
          id: 'f1',
          semesterId: 's1',
          name: '课程设计',
          teacher: '王老师',
          location: '实验楼',
          notes: '带电脑',
          weeks: [17],
        ),
      ]);
      const target = CourseEditTarget.editFullWeek('f1');
      final session = await openSession(target);
      session
        ..setTeacher('')
        ..setLocation('')
        ..setNotes('')
        ..toggleWeek(18);

      final result = await session.save();
      expect(result, isA<CourseSaved>());
      expect((result as CourseSaved).slotChanged, isTrue);

      final saved = (await fullWeekCourses.get('f1'))!;
      expect(saved.teacher, isNull);
      expect(saved.location, isNull);
      expect(saved.notes, isNull);
      expect(saved.weeks, [17, 18]);

      expect(await session.delete(), isTrue);
      expect(await fullWeekCourses.get('f1'), isNull);
    });

    test('delete() 仅删除编辑中的课程，新建与复制态返回 false', () async {
      const createTarget = CourseEditTarget.create();
      final createSession = await openSession(createTarget);
      expect(await createSession.delete(), isFalse);

      const editTarget = CourseEditTarget.edit('c1');
      final editSession = await openSession(editTarget);
      expect(await editSession.delete(), isTrue);
      expect(await courses.getCourse('c1'), isNull);
    });

    test('不存在的课程或整周课 ID 加载失败抛出 StateError', () async {
      const missingCourse = CourseEditTarget.edit('missing-c');
      await expectLater(
        container.read(courseEditSessionProvider(missingCourse).future),
        throwsA(isA<StateError>()),
      );

      const missingFullWeek = CourseEditTarget.editFullWeek('missing-f');
      await expectLater(
        container.read(courseEditSessionProvider(missingFullWeek).future),
        throwsA(isA<StateError>()),
      );
    });

    test('miniTimetableData 忽略教师与备注变化，且准确计算同周同节撞课', () async {
      await courses.upsert(existing.copyWith(id: 'c2', name: '编译原理'));
      const target = CourseEditTarget.edit('c1');
      final session = await openSession(target);

      final before = readState(target).miniTimetableData;
      expect(before.conflicts.map((c) => c.id), ['c2']);

      session
        ..setTeacher('王教授')
        ..setNotes('带实验手册');
      expect(readState(target).miniTimetableData, before);

      session.setDayOfWeek(3);
      expect(readState(target).miniTimetableData, isNot(before));
      expect(readState(target).miniTimetableData.conflicts, isEmpty);
    });
  });
}
