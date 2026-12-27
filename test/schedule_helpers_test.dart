import 'package:flutter_test/flutter_test.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';

void main() {
  final sectionTimes = {
    1: const SectionTime('08:00', 45),
    2: const SectionTime('08:55', 45),
    3: const SectionTime('10:00', 45),
  };

  Course _c(String id, int day, int start, int end,
          {List<int> weeks = const [1]}) =>
      Course(
        id: id,
        semesterId: 's',
        name: '课$id',
        dayOfWeek: day,
        startSection: start,
        endSection: end,
        weeks: weeks,
      );

  test('CourseWeekIndex 只保留命中指定周与星期的课程', () {
    final courses = [
      _c('a', DateTime.monday, 3, 3),
      _c('b', DateTime.monday, 1, 2),
      _c('c', DateTime.tuesday, 1, 1),
      _c('d', DateTime.monday, 5, 5, weeks: const [2]), // 第 1 周无课
    ];
    final week1 = CourseWeekIndex.fromCourses(courses).daysForWeek(1)!;
    expect(week1[DateTime.monday - 1].map((c) => c.id), unorderedEquals(['a', 'b']));
    expect(week1[DateTime.tuesday - 1].map((c) => c.id), ['c']);
  });

  test('courseStatusAt 按当前钟点标注 未开始 / 进行中 / 已结束', () {
    final now = DateTime(2026, 8, 31, 9, 0); // 正在上第 2 节
    expect(
      courseStatusAt(
        course: _c('early', DateTime.monday, 1, 1), // 08:00-08:45
        now: now,
        sectionTimes: sectionTimes,
      ),
      CourseStatus.done,
    );
    expect(
      courseStatusAt(
        course: _c('now', DateTime.monday, 2, 2), // 08:55-09:40
        now: now,
        sectionTimes: sectionTimes,
      ),
      CourseStatus.ongoing,
    );
    expect(
      courseStatusAt(
        course: _c('later', DateTime.monday, 3, 3), // 10:00
        now: now,
        sectionTimes: sectionTimes,
      ),
      CourseStatus.upcoming,
    );
  });

  test('课程自带 startTime/endTime 优先于节次时间表', () {
    const course = Course(
      id: 'x',
      semesterId: 's',
      name: '自定时间',
      dayOfWeek: DateTime.monday,
      startSection: 1,
      endSection: 1,
      startTime: '08:30',
      endTime: '09:00',
      useExplicitTimes: true,
      weeks: [1],
    );
    expect(
      courseStatusAt(
        course: course,
        now: DateTime(2026, 8, 31, 8, 45), // 08:30-09:00 进行中
        sectionTimes: sectionTimes,
      ),
      CourseStatus.ongoing,
    );
  });

  test('无钟点信息的课程状态为未开始（不崩溃）', () {
    const course = Course(
      id: 'y',
      semesterId: 's',
      name: '无钟点',
      dayOfWeek: DateTime.monday,
      startSection: 10,
      endSection: 10,
      weeks: [1],
    );
    expect(
      courseStatusAt(
        course: course,
        now: DateTime(2026, 8, 31, 9, 0),
        sectionTimes: sectionTimes,
      ),
      CourseStatus.upcoming,
    );
  });

  test('今日状态逐端回退，空串或不可解析显式端保持未开始降级', () {
    final base = _c('x', DateTime.monday, 1, 2).copyWith(useExplicitTimes: true);
    final cases = [
      base.copyWith(id: 'start', startTime: '08:30'),
      base.copyWith(id: 'end', endTime: '09:00'),
      base.copyWith(id: 'empty', startTime: ''),
      base.copyWith(id: 'bad', endTime: '不是钟点'),
      base.copyWith(id: 'missing', endSection: 16),
    ];
    final now = DateTime(2026, 8, 31, 9, 5);
    expect(
      {
        for (final c in cases)
          c.id: courseStatusAt(course: c, now: now, sectionTimes: sectionTimes),
      },
      {
        'start': CourseStatus.ongoing,
        'end': CourseStatus.done,
        'empty': CourseStatus.upcoming,
        'bad': CourseStatus.upcoming,
        'missing': CourseStatus.upcoming,
      },
    );
  });

  test('filterCourses 按名称/教师/教室模糊匹配（不区分大小写）', () {
    final a = const Course(
      id: 'a', semesterId: 's', name: '高等数学', teacher: '张三',
      location: '教三 201', dayOfWeek: 1, startSection: 1, endSection: 1,
    );
    final b = const Course(
      id: 'b', semesterId: 's', name: '线性代数', teacher: '李四',
      location: '教二 105', dayOfWeek: 1, startSection: 1, endSection: 1,
    );
    final filtered = filterCourses([a, b], '代数');
    expect(filtered.map((c) => c.id), ['b']);

    expect(filterCourses([a, b], '教三'), [a]);
    expect(filterCourses([a, b], '三'), [a]); // 教师名匹配
    expect(filterCourses([a, b], ''), hasLength(2));
  });

  group('visibleSectionCount', () {
    final timed = {
      for (var i = 1; i <= 12; i++) i: const SectionTime('08:00', 45),
      for (var i = 13; i <= 16; i++) i: const SectionTime('', 45),
    };

    test('课程都在已设时间的节次内时，显示到最后一个设了时间的节次', () {
      expect(
        CourseWeekIndex.fromCourses([_c('a', 1, 1, 2), _c('b', 3, 9, 11)])
            .visibleSectionCount(lastTimedSection(timed)),
        12,
      );
    });

    test('有课程晚于最后一个设了时间的节次时，显示到该课程结束', () {
      expect(
        CourseWeekIndex.fromCourses([_c('a', 1, 1, 2), _c('b', 3, 13, 14)])
            .visibleSectionCount(lastTimedSection(timed)),
        14,
      );
    });

    test('没有节次设了时间时显示到最大结束节次', () {
      final untimed = {
        for (var i = 1; i <= 16; i++) i: const SectionTime('', 45),
      };
      expect(
        CourseWeekIndex.fromCourses([_c('a', 1, 3, 5)])
            .visibleSectionCount(lastTimedSection(untimed)),
        5,
      );
    });

    test('既没有设时间也没有课程时至少显示 1 节', () {
      expect(
        CourseWeekIndex.fromCourses(const [])
            .visibleSectionCount(lastTimedSection({1: const SectionTime('', 45)})),
        1,
      );
    });
  });
}
