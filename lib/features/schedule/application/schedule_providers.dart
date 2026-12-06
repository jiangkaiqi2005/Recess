import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';

/// 预索引的学期普通课视图：课程流更新时按「周 → 星期」一次性分组，
/// 翻周构建各页时 O(1) 读取，避免每页重复遍历全学期课程。
class CourseWeekIndex {
  final bool hasAnyCourses;
  final int maxCourseEndSection;
  final Map<int, List<List<Course>>> _byWeekAndDay;

  const CourseWeekIndex._({
    required this.hasAnyCourses,
    required this.maxCourseEndSection,
    required Map<int, List<List<Course>>> byWeekAndDay,
  }) : _byWeekAndDay = byWeekAndDay;

  static const empty = CourseWeekIndex._(
    hasAnyCourses: false,
    maxCourseEndSection: 0,
    byWeekAndDay: {},
  );

  factory CourseWeekIndex.fromCourses(List<Course> courses) {
    if (courses.isEmpty) return empty;
    final byWeek = <int, List<List<Course>>>{};
    var maxEnd = 0;
    for (final c in courses) {
      if (c.endSection > maxEnd) maxEnd = c.endSection;
      final dayIdx = c.dayOfWeek - 1;
      if (dayIdx < 0 || dayIdx >= 7) continue;
      for (final week in c.weeks) {
        final days = byWeek.putIfAbsent(
          week,
          () => List<List<Course>>.generate(
            7,
            (_) => <Course>[],
            growable: false,
          ),
        );
        final dayList = days[dayIdx];
        if (dayList.isEmpty || !identical(dayList.last, c)) {
          dayList.add(c);
        }
      }
    }
    return CourseWeekIndex._(
      hasAnyCourses: true,
      maxCourseEndSection: maxEnd,
      byWeekAndDay: byWeek,
    );
  }

  /// 返回第 [week] 周 7 天（0=周一 .. 6=周日）的课程列表；该周无课时返回 null。
  List<List<Course>>? daysForWeek(int week) => _byWeekAndDay[week];
}

/// 预索引的学期整周课视图：按周一次性分组。
class FullWeekCourseIndex {
  final bool hasAnyCourses;
  final Map<int, List<FullWeekCourse>> _byWeek;

  const FullWeekCourseIndex._({
    required this.hasAnyCourses,
    required Map<int, List<FullWeekCourse>> byWeek,
  }) : _byWeek = byWeek;

  static const empty = FullWeekCourseIndex._(
    hasAnyCourses: false,
    byWeek: {},
  );

  factory FullWeekCourseIndex.fromCourses(List<FullWeekCourse> courses) {
    if (courses.isEmpty) return empty;
    final byWeek = <int, List<FullWeekCourse>>{};
    for (final c in courses) {
      for (final week in c.weeks) {
        final list = byWeek.putIfAbsent(week, () => <FullWeekCourse>[]);
        if (list.isEmpty || !identical(list.last, c)) {
          list.add(c);
        }
      }
    }
    return FullWeekCourseIndex._(hasAnyCourses: true, byWeek: byWeek);
  }

  List<FullWeekCourse> forWeek(int week) => _byWeek[week] ?? const [];
}

/// 激活学期普通课的周索引。
final courseWeekIndexProvider = Provider<AsyncValue<CourseWeekIndex>>((ref) {
  return ref
      .watch(scheduleCoursesProvider)
      .whenData(CourseWeekIndex.fromCourses);
});

/// 激活学期整周课的周索引。
final fullWeekCourseIndexProvider = Provider<FullWeekCourseIndex>((ref) {
  final courses = ref.watch(scheduleFullWeekCoursesProvider).valueOrNull;
  if (courses == null || courses.isEmpty) return FullWeekCourseIndex.empty;
  return FullWeekCourseIndex.fromCourses(courses);
});

/// 作息时间表中最后一个设了开始时间的节次号（至少为 1）。
final maxTimedSectionProvider = Provider<int>((ref) {
  final sectionTimes = ref.watch(sectionTimesProvider);
  var count = 1;
  for (final entry in sectionTimes.entries) {
    if (entry.value.startTime.isNotEmpty && entry.key > count) {
      count = entry.key;
    }
  }
  return count;
});

/// 查看周（1-based）。首屏及切换当前学期后定位到当前周，
/// 同一学期内保留用户手动选择的周。
final selectedWeekProvider =
    StateNotifierProvider<SelectedWeekNotifier, int>((ref) {
  final repo = ref.watch(semesterRepositoryProvider);
  return SelectedWeekNotifier(repo);
});

class SelectedWeekNotifier extends StateNotifier<int> {
  final SemesterRepository _repo;
  final DateTime Function() _now;
  bool _userChanged = false;

  SelectedWeekNotifier(this._repo, {DateTime Function()? now})
      : _now = now ?? DateTime.now,
        super(1) {
    _init();
  }

  Future<void> _init() async {
    try {
      final semester = await _repo.getActiveSemester();
      if (!mounted || semester == null) return;
      // 优先使用手动覆盖的当前周（调课/假期），否则按开学日期推算。
      final computed = currentWeekOf(semester, _now());
      final capped = clampWeek(computed, semester.totalWeeks);
      if (!_userChanged) state = capped;
    } catch (_) {
      // 数据库异常时保持默认第 1 周，避免首屏崩溃。
    }
  }

  /// 手动跳转到指定周（用户操作或小组件深链）。
  /// 周次会被钳制到 [1, totalWeeks] 范围内。
  void goTo(int week, {int totalWeeks = 999}) {
    _userChanged = true;
    state = clampWeek(week, totalWeeks);
  }
}
