import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/providers/database_providers.dart';

/// 当前学期流（首次启动会自动播种首个学期）。
final activeSemesterProvider = StreamProvider<Semester?>((ref) {
  final repo = ref.watch(semesterRepositoryProvider);
  return repo.watchActiveSemester();
});

/// 全部学期列表流（学期管理页使用）。
/// 当前学期置顶，其余按开学日期倒序排列。
final semestersProvider =
    StreamProvider.autoDispose<List<Semester>>((ref) async* {
  final repo = ref.watch(semesterRepositoryProvider);
  // 等待当前学期就绪：空库先完成播种；当前学期上游失败时列表页同样进入失败重试态。
  await ref.watch(activeSemesterProvider.selectAsync((_) => true));
  yield* repo.watchSemesters();
});

/// 仅订阅当前学期的 id 切片：编辑同一学期的名称/当前周/总周数时不重建课程流，
/// 同时通过 `whenData(...).value` 保留上游错误传播。
String? _watchActiveSemesterId(Ref ref) => ref
    .watch(activeSemesterProvider.select((s) => s.whenData((v) => v?.id)))
    .value;

/// 当前学期的整周课，周视图全天行与今日课程使用。
final scheduleFullWeekCoursesProvider =
    StreamProvider<List<FullWeekCourse>>((ref) {
  final repo = ref.watch(fullWeekCourseRepositoryProvider);
  final activeId = _watchActiveSemesterId(ref);
  if (activeId == null) return const Stream.empty();
  return repo.watch(activeId);
});

/// 当前学期下的全部课程流（课程表主视图使用）。
final scheduleCoursesProvider = StreamProvider<List<Course>>((ref) {
  final repo = ref.watch(courseRepositoryProvider);
  final activeId = _watchActiveSemesterId(ref);
  if (activeId == null) return const Stream.empty();
  return repo.watchCourses(activeId);
});
