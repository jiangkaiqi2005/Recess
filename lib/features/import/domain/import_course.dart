import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';

/// 导入过程中的单门课程中间表示。
///
/// 与持久化无关，仅承载「从 ICS/JSON 解析出来、尚未写入数据库」的字段。
/// 预览阶段可在 UI 中逐条勾选是否导入（[selected]）。
class ImportCourse {
  final String name;
  final String? teacher;
  final String? location;
  final int dayOfWeek; // 1=周一 .. 7=周日
  final int startSection;
  final int endSection;
  final String? startTime; // "08:00"
  final String? endTime; // "08:45"
  final bool useExplicitTimes;
  final List<int> weeks;
  final int colorValue;
  final String? notes;
  final String source; // 'ics' | 'json'

  /// 整周课没有星期和节次，[dayOfWeek] 与节次为 0，不能用 [toCourse]，
  /// 提交时写成 `FullWeekCourse`。
  final bool fullWeek;
  bool selected;

  /// 整周课：只有周次，没有星期和节次（如课程设计）。
  ImportCourse.fullWeek({
    required this.name,
    this.teacher,
    this.location,
    required this.weeks,
    this.colorValue = AppConstants.defaultCourseColor,
    this.notes,
    required this.source,
    this.selected = true,
  })  : dayOfWeek = 0,
        startSection = 0,
        endSection = 0,
        startTime = null,
        endTime = null,
        useExplicitTimes = false,
        fullWeek = true;

  ImportCourse({
    required this.name,
    this.teacher,
    this.location,
    required this.dayOfWeek,
    required this.startSection,
    required this.endSection,
    this.startTime,
    this.endTime,
    bool? useExplicitTimes,
    this.weeks = const [],
    this.colorValue = AppConstants.defaultCourseColor,
    this.notes,
    required this.source,
    this.selected = true,
  })  : useExplicitTimes = useExplicitTimes ??
            (startTime != null || endTime != null),
        fullWeek = false;

  /// 返回勾选状态改为 [selected] 的副本；`selected` 字段本身保持可变。
  ImportCourse withSelected(bool selected) => fullWeek
      ? ImportCourse.fullWeek(
          name: name,
          teacher: teacher,
          location: location,
          weeks: weeks,
          colorValue: colorValue,
          notes: notes,
          source: source,
          selected: selected,
        )
      : ImportCourse(
        name: name,
        teacher: teacher,
        location: location,
        dayOfWeek: dayOfWeek,
        startSection: startSection,
        endSection: endSection,
        startTime: startTime,
        endTime: endTime,
        useExplicitTimes: useExplicitTimes,
        weeks: weeks,
        colorValue: colorValue,
        notes: notes,
        source: source,
        selected: selected,
      );

  /// 转换为领域模型 [Course]（生成新 id，归属指定学期）。
  Course toCourse(String semesterId) => Course(
        id: '',
        semesterId: semesterId,
        name: name,
        teacher: teacher,
        location: location,
        dayOfWeek: dayOfWeek,
        startSection: startSection,
        endSection: endSection,
        startTime: startTime,
        endTime: endTime,
        useExplicitTimes: useExplicitTimes,
        weeks: weeks,
        colorValue: colorValue,
        notes: notes,
      );

  /// 人类可读的星期+节次摘要，用于预览卡片副标题。
  String get sectionLabel {
    if (fullWeek) return '整周';
    final day = dayOfWeek >= 1 && dayOfWeek <= 7
        ? '周${AppConstants.weekdayLabels[dayOfWeek - 1]}'
        : '?';
    final time = (useExplicitTimes && startTime != null && endTime != null)
        ? ' $startTime-$endTime'
        : '';
    return '$day 第$startSection-${endSection}节$time';
  }

  /// 周次摘要（如「1-18周」或「1,3,5周」）。
  String get weekLabel {
    if (weeks.isEmpty) return '未排周次';
    if (weeks.length == 1) return '第${weeks.first}周';
    var alreadySorted = true;
    for (var i = 1; i < weeks.length; i++) {
      if (weeks[i] < weeks[i - 1]) {
        alreadySorted = false;
        break;
      }
    }
    final sorted = alreadySorted ? weeks : ([...weeks]..sort());
    if (sorted.last - sorted.first == sorted.length - 1) {
      return '${sorted.first}-${sorted.last}周';
    }
    return '${sorted.join(',')}周';
  }
}

/// 只保留实际导入的课程（预览中勾选的）所对应的课程平台，课程名 trim 后匹配。
/// 取消勾选的课程不应把平台写进目标学期。
CoursePlatformGroups platformsForImportedCourses(
  CoursePlatformGroups platforms,
  Iterable<ImportCourse> imported,
) {
  final names = {for (final c in imported) c.name.trim()};
  return {
    for (final entry in platforms.entries)
      if (names.contains(entry.key.trim())) entry.key: entry.value,
  };
}

/// 同一星期、节次重叠且周次有交集。
bool _overlaps(
  int dayOfWeek,
  int startSection,
  int endSection,
  List<int> weeks,
  int otherDayOfWeek,
  int otherStartSection,
  int otherEndSection,
  List<int> otherWeeks,
) =>
    dayOfWeek == otherDayOfWeek &&
    startSection <= otherEndSection &&
    otherStartSection <= endSection &&
    weeks.any(otherWeeks.contains);

/// 判断两门导入课程是否时间冲突：同一星期、节次重叠且周次有交集。
/// 整周课没有具体时段，不参与冲突判断。
bool coursesConflict(ImportCourse a, ImportCourse b) =>
    !a.fullWeek &&
    !b.fullWeek &&
    _overlaps(
      a.dayOfWeek, a.startSection, a.endSection, a.weeks,
      b.dayOfWeek, b.startSection, b.endSection, b.weeks,
    );

/// 判断导入课程与已落库课程是否时间冲突（合并导入时提示用户）。
bool conflictsWithCourse(ImportCourse a, Course b) =>
    !a.fullWeek &&
    _overlaps(
      a.dayOfWeek, a.startSection, a.endSection, a.weeks,
      b.dayOfWeek, b.startSection, b.endSection, b.weeks,
    );

/// 返回存在时间冲突的已选课程名称集合（内部冲突 + 与现有课表冲突）。
///
/// 按星期分桶并用 60 位周次位图求交集，避免预览勾选时的 O(N²·W²) 线性扫描。
Set<String> conflictNames(List<ImportCourse> courses, List<Course> existing) {
  final selectedByDay = <int, List<_ConflictSlot>>{};
  for (final c in courses) {
    if (!c.selected || c.fullWeek) continue;
    selectedByDay
        .putIfAbsent(c.dayOfWeek, () => <_ConflictSlot>[])
        .add(_ConflictSlot.fromImport(c));
  }
  if (selectedByDay.isEmpty) return <String>{};

  final existingByDay = <int, List<_ConflictSlot>>{};
  for (final e in existing) {
    if (!selectedByDay.containsKey(e.dayOfWeek)) continue;
    existingByDay
        .putIfAbsent(e.dayOfWeek, () => <_ConflictSlot>[])
        .add(_ConflictSlot.fromCourse(e));
  }

  final names = <String>{};
  for (final entry in selectedByDay.entries) {
    final selected = entry.value;
    final dayExisting = existingByDay[entry.key];
    for (var i = 0; i < selected.length; i++) {
      final a = selected[i];
      for (var j = i + 1; j < selected.length; j++) {
        final b = selected[j];
        if (names.contains(a.name) && names.contains(b.name)) continue;
        if (a.overlaps(b)) {
          names
            ..add(a.name)
            ..add(b.name);
        }
      }
      if (dayExisting != null && !names.contains(a.name)) {
        for (final e in dayExisting) {
          if (a.overlaps(e)) {
            names.add(a.name);
            break;
          }
        }
      }
    }
  }
  return names;
}

class _ConflictSlot {
  final String name;
  final int startSection;
  final int endSection;
  final int weekMask;
  final Set<int>? extraWeeks;

  const _ConflictSlot({
    required this.name,
    required this.startSection,
    required this.endSection,
    required this.weekMask,
    required this.extraWeeks,
  });

  factory _ConflictSlot.fromImport(ImportCourse c) {
    final (mask, extra) = _encodeWeeks(c.weeks);
    return _ConflictSlot(
      name: c.name,
      startSection: c.startSection,
      endSection: c.endSection,
      weekMask: mask,
      extraWeeks: extra,
    );
  }

  factory _ConflictSlot.fromCourse(Course c) {
    final (mask, extra) = _encodeWeeks(c.weeks);
    return _ConflictSlot(
      name: c.name,
      startSection: c.startSection,
      endSection: c.endSection,
      weekMask: mask,
      extraWeeks: extra,
    );
  }

  bool overlaps(_ConflictSlot other) {
    if (startSection > other.endSection || other.startSection > endSection) {
      return false;
    }
    if ((weekMask & other.weekMask) != 0) return true;
    final a = extraWeeks;
    final b = other.extraWeeks;
    if (a == null || b == null) return false;
    return a.any(b.contains);
  }

  static (int, Set<int>?) _encodeWeeks(List<int> weeks) {
    var mask = 0;
    Set<int>? extra;
    for (final w in weeks) {
      if (w >= 1 && w <= 60) {
        mask |= 1 << (w - 1);
      } else {
        (extra ??= <int>{}).add(w);
      }
    }
    return (mask, extra);
  }
}

/// 导入模式：替换当前学期课表，或在现有课表上合并追加。
enum ImportMode {
  /// 整体替换：先清空当前学期课程，再写入所选课程。
  replace,

  /// 合并追加：保留现有课程，把所选课程以新 id 追加进去。
  merge,
}
