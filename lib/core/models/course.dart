import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/utils/lists_equal.dart';

/// 普通课和整周课共有的学期、周次与展示信息。只有普通课才有星期和节次。
abstract class SemesterCourse {
  final String id;
  final String semesterId;
  final String name;
  final String? teacher;
  final String? location;
  final List<int> weeks;
  final int colorValue; // 卡片主题色（ARGB）
  final String? notes;

  const SemesterCourse({
    required this.id,
    required this.semesterId,
    required this.name,
    this.teacher,
    this.location,
    this.weeks = const [],
    this.colorValue = AppConstants.defaultCourseColor,
    this.notes,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SemesterCourse &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          semesterId == other.semesterId &&
          name == other.name &&
          teacher == other.teacher &&
          location == other.location &&
          listsEqual(weeks, other.weeks) &&
          colorValue == other.colorValue &&
          notes == other.notes;

  @override
  int get hashCode => Object.hash(
        id, semesterId, name, teacher, location,
        Object.hashAll(weeks), colorValue, notes,
      );
}

/// 有具体星期和节次的课程。
class Course extends SemesterCourse {
  final int dayOfWeek; // 1=周一 .. 7=周日
  final int startSection;
  final int endSection;
  final String? startTime; // "08:00"
  final String? endTime; // "08:45"

  /// 仅明确提供独立钟点的课程使用它们；旧课程默认跟随节次作息。
  final bool useExplicitTimes;

  const Course({
    required super.id,
    required super.semesterId,
    required super.name,
    super.teacher,
    super.location,
    required this.dayOfWeek,
    required this.startSection,
    required this.endSection,
    this.startTime,
    this.endTime,
    this.useExplicitTimes = false,
    super.weeks,
    super.colorValue,
    super.notes,
  })  : assert(dayOfWeek >= 1 && dayOfWeek <= 7, 'dayOfWeek must be 1-7'),
        assert(startSection >= 1, 'startSection must be >= 1'),
        assert(endSection >= startSection, 'endSection must be >= startSection');

  /// 编辑表单提交空字符串时清空对应选填项；省略的字段一律保留。
  Course copyWith({
    String? id,
    String? semesterId,
    String? name,
    String? teacher,
    String? location,
    int? dayOfWeek,
    int? startSection,
    int? endSection,
    String? startTime,
    String? endTime,
    bool? useExplicitTimes,
    List<int>? weeks,
    int? colorValue,
    String? notes,
    bool clearEmptyText = false,
  }) =>
      Course(
        id: id ?? this.id,
        semesterId: semesterId ?? this.semesterId,
        name: name ?? this.name,
        teacher: clearEmptyText && teacher == '' ? null : teacher ?? this.teacher,
        location: clearEmptyText && location == '' ? null : location ?? this.location,
        dayOfWeek: dayOfWeek ?? this.dayOfWeek,
        startSection: startSection ?? this.startSection,
        endSection: endSection ?? this.endSection,
        startTime: startTime ?? this.startTime,
        endTime: endTime ?? this.endTime,
        useExplicitTimes: useExplicitTimes ?? this.useExplicitTimes,
        weeks: weeks ?? this.weeks,
        colorValue: colorValue ?? this.colorValue,
        notes: clearEmptyText && notes == '' ? null : notes ?? this.notes,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Course &&
          super == other &&
          dayOfWeek == other.dayOfWeek &&
          startSection == other.startSection &&
          endSection == other.endSection &&
          startTime == other.startTime &&
          endTime == other.endTime &&
          useExplicitTimes == other.useExplicitTimes;

  @override
  int get hashCode => Object.hash(
        super.hashCode, dayOfWeek, startSection, endSection,
        startTime, endTime, useExplicitTimes,
      );
}
