import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/providers/database_providers.dart';

/// 当前激活学期（首次启动会自动播种默认学期）。
final activeSemesterProvider = FutureProvider<Semester?>((ref) async {
  final repo = ref.watch(semesterRepositoryProvider);
  return repo.getActiveSemester();
});

/// 全部学期列表（学期管理页使用）。
/// 激活学期置顶，其余按开学日期倒序排列。
final semestersProvider = FutureProvider.autoDispose<List<Semester>>((ref) async {
  final repo = ref.watch(semesterRepositoryProvider);
  // 等待激活学期加载完成，确保首次排序正确
  final active = await ref.watch(activeSemesterProvider.future);
  final semesters = await repo.getSemesters();
  semesters.sort((a, b) {
    // 激活学期置顶
    if (a.id == active?.id) return -1;
    if (b.id == active?.id) return 1;
    // 其余按开学日期倒序（最新的在上面）
    return b.startDate.compareTo(a.startDate);
  });
  return semesters;
});

/// 激活学期下的全部课程流（课程表主视图使用）。
/// 当前学期的整周课，周视图全天行与今日课程使用。
final scheduleFullWeekCoursesProvider =
    StreamProvider<List<FullWeekCourse>>((ref) {
  final repo = ref.watch(fullWeekCourseRepositoryProvider);
  final active = ref.watch(activeSemesterProvider).value;
  if (active == null) return const Stream.empty();
  return repo.watch(active.id);
});

final scheduleCoursesProvider =
    StreamProvider<List<Course>>((ref) {
  final repo = ref.watch(courseRepositoryProvider);
  final active = ref.watch(activeSemesterProvider).value;
  if (active == null) return const Stream.empty();
  return repo.watchCourses(active.id);
});
