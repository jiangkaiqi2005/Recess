import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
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

  /// 晚于作息表的课程也要完整显示，翻周时直接复用两个已计算好的上限。
  int visibleSectionCount(int lastTimed) => math.max(lastTimed, maxCourseEndSection);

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

final maxTimedSectionProvider = Provider<int>(
  (ref) => lastTimedSection(ref.watch(sectionTimesProvider)),
);

/// 查看周（1-based）。首屏及切换当前学期后定位到当前周，
/// 同一学期内保留用户手动选择的周。
final selectedWeekProvider =
    StateNotifierProvider<SelectedWeekNotifier, int>((ref) {
  return SelectedWeekNotifier(ref);
});

class SelectedWeekNotifier extends StateNotifier<int> {
  final DateTime Function() _now;
  String? _activeSemesterId;
  bool _hasManualSelection = false;

  SelectedWeekNotifier(Ref ref, {DateTime Function()? now})
      : _now = now ?? DateTime.now,
        super(1) {
    // 与课表共用当前学期流：
    // - 首次就绪（且此前未手动选周）或切换到不同当前学期时，定位到该学期的当前周；
    // - 同一当前学期更新或重载时保留查看周，仅在总周数缩短时钳制到有效范围。
    ref.listen(activeSemesterProvider, (_, next) {
      if (next.isLoading) return;
      final semester = next.asData?.value;
      if (semester == null) return;
      _onActiveSemester(semester);
    }, fireImmediately: true);
  }

  void _onActiveSemester(Semester semester) {
    final isFirstSemester = _activeSemesterId == null;
    final switchedSemester =
        !isFirstSemester && _activeSemesterId != semester.id;
    _activeSemesterId = semester.id;

    if (switchedSemester || (isFirstSemester && !_hasManualSelection)) {
      final computed = currentWeekOf(semester, _now());
      state = clampWeek(computed, semester.totalWeeks);
    } else {
      state = clampWeek(state, semester.totalWeeks);
    }
  }

  /// 手动跳转到指定周（用户操作或小组件深链）。
  /// 周次会被钳制到 [1, totalWeeks] 范围内。
  void goTo(int week, {int totalWeeks = 999}) {
    _hasManualSelection = true;
    state = clampWeek(week, totalWeeks);
  }
}
