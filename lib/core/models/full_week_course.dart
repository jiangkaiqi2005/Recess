import 'package:recess/core/models/course.dart';

/// 整周课：在某些周整周都要上、但没有固定星期和节次的课，如课程设计、实习。
///
/// 与 [Course] 分开建模，见 docs/adr/0003-full-week-courses-separate-table.md。
class FullWeekCourse extends SemesterCourse {
  const FullWeekCourse({
    required super.id,
    required super.semesterId,
    required super.name,
    super.teacher,
    super.location,
    super.weeks,
    super.colorValue,
    super.notes,
  });
}
