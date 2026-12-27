import 'package:recess/core/models/course.dart';
import 'package:recess/features/course/domain/course_clock.dart';
import 'package:recess/features/settings/domain/section_time.dart';

/// 今日某一门课的状态（相对当前时刻）。
enum CourseStatus {
  /// 尚未开始
  upcoming,

  /// 正在上课
  ongoing,

  /// 已结束
  done,
}

/// 计算单门课程在当前时刻 [now] 下的上课状态（未开始 / 进行中 / 已结束）。
///
/// 钟点优先取课程显式 `startTime`/`endTime`（`useExplicitTimes`），缺省回退节次时间表；
/// 无法解析完整起止时刻时保持 [CourseStatus.upcoming]。
CourseStatus courseStatusAt({
  required Course course,
  required DateTime now,
  required Map<int, SectionTime> sectionTimes,
}) {
  final clock = CourseClock(course, sectionTimes);
  final startClock = clock.start;
  final endClock = clock.end;
  if (startClock == null || endClock == null) {
    return CourseStatus.upcoming;
  }
  final nowMin = now.hour * 60 + now.minute;
  final startMin = startClock.$1 * 60 + startClock.$2;
  final endMin = endClock.$1 * 60 + endClock.$2;
  if (nowMin >= endMin) return CourseStatus.done;
  if (nowMin >= startMin) return CourseStatus.ongoing;
  return CourseStatus.upcoming;
}

/// 在当前学期课程中按名称/教师/教室模糊过滤（小写不区分大小写）。
List<Course> filterCourses(List<Course> courses, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return List.of(courses);
  return courses
      .where((c) =>
          c.name.toLowerCase().contains(q) ||
          (c.teacher ?? '').toLowerCase().contains(q) ||
          (c.location ?? '').toLowerCase().contains(q))
      .toList(growable: false);
}

/// 作息时间表中最后一个设了开始时间的节次号（至少为 1）。
int lastTimedSection(Map<int, SectionTime> sectionTimes) {
  var count = 1;
  for (final entry in sectionTimes.entries) {
    if (entry.value.startTime.isNotEmpty && entry.key > count) {
      count = entry.key;
    }
  }
  return count;
}

/// 计算当前时刻 [now] 在周视图纵向时间轴上的像素偏移。
///
/// 仅当 [now] 处于已配置作息的第一节开始到最后一节结束之间时返回有效偏移；
/// 课中在节内线性插值，课间/午休停在相邻节次边界（若有未配置节次间隔则线性过渡）。
double? currentTimeOffsetY({
  required DateTime now,
  required Map<int, SectionTime> sectionTimes,
  required int sectionCount,
  required double sectionHeight,
}) {
  if (sectionCount <= 0 || sectionHeight <= 0) return null;

  final timed = <({int section, int startMin, int endMin})>[];
  for (var s = 1; s <= sectionCount; s++) {
    final st = sectionTimes[s];
    if (st == null || st.startTime.isEmpty) continue;
    final start = _parseMinutes(st.startTime);
    final end = _parseMinutes(st.endTime);
    if (start == null || end == null || end <= start) continue;
    timed.add((section: s, startMin: start, endMin: end));
  }
  if (timed.isEmpty) return null;

  final nowMin = now.hour * 60 + now.minute + now.second / 60.0;
  if (nowMin < timed.first.startMin || nowMin > timed.last.endMin) {
    return null;
  }

  for (var i = 0; i < timed.length; i++) {
    final cur = timed[i];
    if (nowMin >= cur.startMin && nowMin <= cur.endMin) {
      final ratio = (nowMin - cur.startMin) / (cur.endMin - cur.startMin);
      return ((cur.section - 1) + ratio) * sectionHeight;
    }
    if (i + 1 < timed.length) {
      final next = timed[i + 1];
      if (nowMin > cur.endMin && nowMin < next.startMin) {
        final fromY = cur.section * sectionHeight;
        final toY = (next.section - 1) * sectionHeight;
        if (toY <= fromY) return fromY;
        final ratio = (nowMin - cur.endMin) / (next.startMin - cur.endMin);
        return fromY + (toY - fromY) * ratio;
      }
    }
  }
  return null;
}

int? _parseMinutes(String hhmm) {
  final parts = hhmm.split(':');
  if (parts.length != 2) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
    return null;
  }
  return h * 60 + m;
}

/// 顶栏「第 N 周」标题随 `PageController.page` 连续滚动的插值状态。
class WeekTitleRollState {
  /// 当前页码对应的连续周数（1-based，如 page=2.5 对应 3.5）。
  final double continuousWeek;

  /// 下界周数（向上滚出的一侧）。
  final int lowerWeek;

  /// 上界周数（向上滚入的一侧）。
  final int upperWeek;

  /// 滚入比例 `[0, 1]`（0 = 完全显示 [lowerWeek]，1 = 完全显示 [upperWeek]）。
  final double fraction;

  /// 是否已停稳在整数周。
  final bool isSettled;

  /// 停稳后的整数周次。
  final int settledWeek;

  const WeekTitleRollState({
    required this.continuousWeek,
    required this.lowerWeek,
    required this.upperWeek,
    required this.fraction,
    required this.isSettled,
    required this.settledWeek,
  });
}

/// 根据 0-based 连续页码 [page] 与总周数 [totalWeeks] 计算顶栏数字滚动插值（纯函数）。
WeekTitleRollState computeWeekTitleRoll({
  required double page,
  required int totalWeeks,
}) {
  final safeTotal = totalWeeks < 1 ? 1 : totalWeeks;
  final clampedPage = page.clamp(0.0, (safeTotal - 1).toDouble());
  final nearest = clampedPage.round();
  if ((clampedPage - nearest).abs() < 0.001) {
    final week = nearest + 1;
    return WeekTitleRollState(
      continuousWeek: week.toDouble(),
      lowerWeek: week,
      upperWeek: week,
      fraction: 0.0,
      isSettled: true,
      settledWeek: week,
    );
  }
  final lowerPage = clampedPage.floor();
  final lowerWeek = lowerPage + 1;
  final upperWeek = lowerWeek < safeTotal ? lowerWeek + 1 : safeTotal;
  final fraction = (clampedPage - lowerPage).clamp(0.0, 1.0);
  return WeekTitleRollState(
    continuousWeek: clampedPage + 1.0,
    lowerWeek: lowerWeek,
    upperWeek: upperWeek,
    fraction: fraction,
    isSettled: false,
    settledWeek: nearest + 1,
  );
}

/// 底栏「课表」段回本周箭头方向。
enum BackToCurrentDirection {
  /// 查看周就是当前周，或学期尚未开学 / 已结束（无当前周），显示「课表」。
  none,

  /// 查看周晚于当前周（当前周在左边），显示「回本周」+ 朝左箭头。
  left,

  /// 查看周早于当前周（当前周在右边），显示「回本周」+ 朝右箭头。
  right,
}

/// 计算底栏「课表」段是否切为「回本周」及箭头方向（纯函数）。
BackToCurrentDirection backToCurrentDirection({
  required int? currentWeek,
  required int selectedWeek,
}) {
  if (currentWeek == null || currentWeek == selectedWeek) {
    return BackToCurrentDirection.none;
  }
  return selectedWeek > currentWeek
      ? BackToCurrentDirection.left
      : BackToCurrentDirection.right;
}

/// 远距离程序跳周：当 `|currentPage - targetPage| > maxSlideDistance` 时，
/// 返回应先 `jumpToPage` 到的过渡页索引（距目标 [maxSlideDistance] 页），跳过中间页构建；
/// 距离不超过 [maxSlideDistance] 时返回 null，直接弹簧滑到目标页。
int? computeFarWeekJumpStartPage({
  required double currentPage,
  required int targetPage,
  int maxSlideDistance = 2,
}) {
  final delta = targetPage - currentPage;
  if (delta.abs() <= maxSlideDistance) return null;
  return delta > 0
      ? targetPage - maxSlideDistance
      : targetPage + maxSlideDistance;
}

/// 底栏选中指示器的水平位置与宽度（支持甩动过冲弹性压缩，外侧边贴内边距不动）。
class DockIndicatorGeometry {
  final double left;
  final double width;

  const DockIndicatorGeometry({
    required this.left,
    required this.width,
  });

  double get right => left + width;
}

/// 计算底栏指示器在连续进度 [progress] 下的水平位置与宽度（纯函数）。
///
/// - `progress ∈ [0, 1]`：保持完整段宽 [segmentWidth] 线性滑动；
/// - `progress < 0`（向左甩动过冲）：左侧外缘贴住 [inset] 不动，右侧内缘按过冲量向内收缩，
///   最多收缩 [maxSquish]（6 dp），再随弹簧弹回；
/// - `progress > 1`（向右甩动过冲）：右侧外缘贴住 `inset + 2 * segmentWidth` 不动，
///   左侧内缘按过冲量向内收缩，最多收缩 [maxSquish]（6 dp），圆角不被外框切平。
DockIndicatorGeometry computeDockIndicatorGeometry({
  required double progress,
  double inset = 4.0,
  double segmentWidth = 92.0,
  double maxSquish = 6.0,
}) {
  final safeMaxSquish = maxSquish.clamp(0.0, segmentWidth * 0.5);
  if (progress < 0.0) {
    final squish = (-progress * segmentWidth).clamp(0.0, safeMaxSquish);
    return DockIndicatorGeometry(
      left: inset,
      width: segmentWidth - squish,
    );
  }
  if (progress > 1.0) {
    final squish = ((progress - 1.0) * segmentWidth).clamp(0.0, safeMaxSquish);
    return DockIndicatorGeometry(
      left: inset + segmentWidth + squish,
      width: segmentWidth - squish,
    );
  }
  return DockIndicatorGeometry(
    left: inset + progress * segmentWidth,
    width: segmentWidth,
  );
}
