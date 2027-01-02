import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';
import 'package:recess/features/settings/domain/section_time.dart';

void main() {
  const times = <int, SectionTime>{
    1: SectionTime('08:00', 45), // 08:00 - 08:45
    2: SectionTime('08:55', 45), // 08:55 - 09:40
    3: SectionTime('10:00', 45), // 10:00 - 10:45
    4: SectionTime('10:55', 45), // 10:55 - 11:40
    5: SectionTime('14:00', 45), // 14:00 - 14:45
  };

  group('currentTimeOffsetY', () {
    test('早于第一节开始或晚于最后一节结束时返回 null', () {
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 7, 59),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 56,
        ),
        isNull,
      );
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 14, 46),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 56,
        ),
        isNull,
      );
    });

    test('课中按节内进度线性插值', () {
      // 第一节开始时刻 -> y = 0
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 8, 0),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 60,
        ),
        closeTo(0.0, 0.001),
      );
      // 第一节 45 分钟过半 (08:22:30) -> y = 30
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 8, 22, 30),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 60,
        ),
        closeTo(30.0, 0.001),
      );
      // 第五节结束时刻 -> y = 5 * 60 = 300
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 14, 45),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 60,
        ),
        closeTo(300.0, 0.001),
      );
    });

    test('相邻节次的课间和午休停在两节边界处', () {
      // 1-2 节课间 08:50 -> 第 1 节底边 (60)
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 8, 50),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 60,
        ),
        closeTo(60.0, 0.001),
      );
      // 4-5 节午休 12:30 -> 第 4 节底边 (240)
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 12, 30),
          sectionTimes: times,
          sectionCount: 5,
          sectionHeight: 60,
        ),
        closeTo(240.0, 0.001),
      );
    });

    test('中间存在未设时间的空白节次时平滑跨越空白格', () {
      const sparse = <int, SectionTime>{
        1: SectionTime('08:00', 60), // 08:00-09:00 -> [0, 60]
        3: SectionTime('11:00', 60), // 11:00-12:00 -> [120, 180]
      };
      // 10:00 恰好在 09:00 和 11:00 中点 -> y = 90
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 10, 0),
          sectionTimes: sparse,
          sectionCount: 3,
          sectionHeight: 60,
        ),
        closeTo(90.0, 0.001),
      );
    });

    test('空作息表或非法尺寸返回 null', () {
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 10, 0),
          sectionTimes: const {},
          sectionCount: 12,
          sectionHeight: 56,
        ),
        isNull,
      );
      expect(
        currentTimeOffsetY(
          now: DateTime(2026, 10, 23, 10, 0),
          sectionTimes: times,
          sectionCount: 0,
          sectionHeight: 56,
        ),
        isNull,
      );
    });
  });

  group('courseStatusAt', () {
    const course = Course(
      id: 'c1',
      semesterId: 's1',
      name: '操作系统',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1],
    );

    test('精确区分课前 upcoming、上课时段 ongoing 与下课时刻 done', () {
      expect(
        courseStatusAt(
          course: course,
          now: DateTime(2026, 10, 23, 7, 59),
          sectionTimes: times,
        ),
        CourseStatus.upcoming,
      );
      expect(
        courseStatusAt(
          course: course,
          now: DateTime(2026, 10, 23, 8, 0),
          sectionTimes: times,
        ),
        CourseStatus.ongoing,
      );
      expect(
        courseStatusAt(
          course: course,
          now: DateTime(2026, 10, 23, 9, 10),
          sectionTimes: times,
        ),
        CourseStatus.ongoing,
      );
      expect(
        courseStatusAt(
          course: course,
          now: DateTime(2026, 10, 23, 9, 40),
          sectionTimes: times,
        ),
        CourseStatus.done,
      );
    });
  });

  testWidgets('默认关闭当前时刻细线但保留正在上课标记；仅开启课表页开关时在当前周展示', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final now = DateTime(2026, 9, 7, 8, 25); // 周一 08:25，第1-2节进行中
    final semester = Semester(
      id: 's1',
      name: '测试学期',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
    );
    const course = Course(
      id: 'c1',
      semesterId: 's1',
      name: '操作系统',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1, 2],
    );

    final container = ProviderContainer(
      overrides: [
        activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
        scheduleCoursesProvider.overrideWith(
          (ref) => Stream.value(const [course]),
        ),
        scheduleFullWeekCoursesProvider.overrideWith(
          (ref) => Stream.value(const []),
        ),
      ],
    );
    addTearDown(container.dispose);

    Widget buildWeek(int week) => UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: WeekView(selectedWeek: week, now: () => now),
            ),
          ),
        );

    // 默认关闭：当前周不渲染当前时刻细线，但正在上课标记保持展示。
    await tester.pumpWidget(buildWeek(1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
    expect(find.byKey(const ValueKey('course-ongoing-c1')), findsOneWidget);

    // 仅开启今日页当前时刻线：整周视图仍保持隐藏。
    await container
        .read(appPreferencesProvider.notifier)
        .setShowDayCurrentTimeLine(true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
    expect(find.byKey(const ValueKey('course-ongoing-c1')), findsOneWidget);

    // 开启课表页当前时刻线：当前周展示当前时刻细线，非当前周仍不展示。
    await container
        .read(appPreferencesProvider.notifier)
        .setShowWeekCurrentTimeLine(true);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
    expect(find.byKey(const ValueKey('course-ongoing-c1')), findsOneWidget);

    await tester.pumpWidget(buildWeek(2));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
    expect(find.byKey(const ValueKey('course-ongoing-c1')), findsNothing);
  });
}
