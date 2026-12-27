import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/features/course/domain/course_clock.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/settings/domain/section_time.dart';

/// 单日视图中一列的水平位置与宽度（纯数据）。
class DayColumnGeometry {
  final double left;
  final double width;

  const DayColumnGeometry({
    required this.left,
    required this.width,
  });

  double get right => left + width;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DayColumnGeometry &&
          left == other.left &&
          width == other.width;

  @override
  int get hashCode => Object.hash(left, width);
}

/// 计算周视图 7 列中第 [index] 列（0=周一 .. 6=周日）在缩放进度 [zoom] 与焦点 [focus] 下的几何位置。
///
/// 对应规格 §4.3：
/// ```dart
/// left  = lerp(index * W / 7, (index - focus) * W, zoom)
/// width = lerp(W / 7, W, zoom)
/// ```
DayColumnGeometry computeDayColumnGeometry({
  required int index,
  required double focus,
  required double zoom,
  required double totalWidth,
}) {
  final safeWidth = math.max(0.0, totalWidth);
  final colWidth = safeWidth / 7.0;
  final left = ui.lerpDouble(
    index * colWidth,
    (index - focus) * safeWidth,
    zoom,
  )!;
  final width = ui.lerpDouble(colWidth, safeWidth, zoom)!;
  return DayColumnGeometry(
    left: left,
    width: math.max(0.0, width),
  );
}

/// 学期内最大合法连续天索引（0 = 第 1 周周一，maxDay = totalWeeks * 7 - 1）。
int maxContinuousDayIndex(int totalWeeks) {
  final safeWeeks = totalWeeks < 1 ? 1 : totalWeeks;
  return safeWeeks * 7 - 1;
}

/// 将连续天数 [rawDay] 在首周周一（0）和最后一周周日（maxDay）之外施加橡皮筋阻尼（纯函数）。
///
/// 落在 `[0, maxDay]` 内时恒等返回；超出边界时按指数饱和映射到 `<= maxOvershoot` 的弹性偏移。
double applyDayRubberBand({
  required double rawDay,
  required int totalWeeks,
  double maxOvershoot = 0.45,
}) {
  final maxDay = maxContinuousDayIndex(totalWeeks).toDouble();
  if (rawDay < 0.0) {
    final excess = -rawDay;
    return -maxOvershoot * (1.0 - math.exp(-excess / 0.55));
  }
  if (rawDay > maxDay) {
    final excess = rawDay - maxDay;
    return maxDay + maxOvershoot * (1.0 - math.exp(-excess / 0.55));
  }
  return rawDay;
}

/// 根据连续天数 [day]（从学期第 1 天起算，0-based）推导外层 `PageView` 的连续页码（0-based）。
///
/// 对应规格 §4.3：
/// `w = (day.floor() ~/ 7).clamp(0, totalWeeks - 1)`
/// `page = w + (day - (7 * w + 6)).clamp(0.0, 1.0)`
double computeContinuousDayPage({
  required double day,
  required int totalWeeks,
}) {
  final safeWeeks = totalWeeks < 1 ? 1 : totalWeeks;
  final maxDay = (safeWeeks * 7 - 1).toDouble();
  final clampedDay = day.clamp(0.0, maxDay);
  final w = (clampedDay.floor() ~/ 7).clamp(0, safeWeeks - 1);
  final transition = (clampedDay - (7 * w + 6)).clamp(0.0, 1.0);
  return (w + transition).clamp(0.0, (safeWeeks - 1).toDouble());
}

/// 根据连续天数 [day] 推导第 [pageIndex] 页（0-based）内部应显示的连续焦点列 `focus`。
///
/// 正常范围内严格等于 `(day - 7 * pageIndex).clamp(0.0, 6.0)`；
/// 在首周周一之前（`day < 0`）或末周周日之后（`day > maxDay`）透传橡皮筋弹性偏移，
/// 让首尾天列能真实跟随手指产生弹性位移再回弹。
double computeFocusForPage({
  required double day,
  required int pageIndex,
  required int totalWeeks,
}) {
  final safeWeeks = totalWeeks < 1 ? 1 : totalWeeks;
  final maxDay = (safeWeeks * 7 - 1).toDouble();
  if (pageIndex == 0 && day < 0.0) {
    return day;
  }
  if (pageIndex == safeWeeks - 1 && day > maxDay) {
    return 6.0 + (day - maxDay);
  }
  return (day - 7 * pageIndex).clamp(0.0, 6.0);
}

/// 根据单日横向拖动松手时的当前天数 [currentDay] 与归一化速度 [velocityDaysPerSec]，
/// 投影落定的目标整数天（钳制在 `[0, totalWeeks * 7 - 1]`）。
///
/// 规则与 `PageScrollPhysics` 对齐：
/// - 落在边界外且继续往外甩时弹回边界；
/// - 带有明确方向速度（`|v| > 0.8` 天/秒）时向甩动方向进到相邻整数天（`ceil`/`floor`），
///   避免普通力度甩动意外跳过一天；
/// - 低速松手时按过半就近四舍五入。
int computeProjectedTargetDay({
  required double currentDay,
  required double velocityDaysPerSec,
  required int totalWeeks,
}) {
  final maxDay = maxContinuousDayIndex(totalWeeks);
  if (currentDay <= 0.0 && velocityDaysPerSec <= 0.0) return 0;
  if (currentDay >= maxDay && velocityDaysPerSec >= 0.0) return maxDay;
  final int target;
  if (velocityDaysPerSec > 0.8) {
    target = currentDay.ceil();
  } else if (velocityDaysPerSec < -0.8) {
    target = currentDay.floor();
  } else {
    target = currentDay.round();
  }
  return target.clamp(0, maxDay);
}

/// 单日视图缩放时课程卡片的圆角（`6 -> 18 dp`）与双版交叉淡化阈值（单一真相源）。
const double kCardNarrowBorderRadius = 6.0;
const double kCardWideBorderRadius = 18.0;

/// 计算单张卡片在缩放进度 [zoom] 下的圆角半径（`6 -> 18 dp`）。
double computeCardBorderRadius(double zoom) =>
    ui.lerpDouble(kCardNarrowBorderRadius, kCardWideBorderRadius, zoom.clamp(0.0, 1.0))!;

/// 计算窄版卡片文字不透明度：`zoom` `0 -> 0.35` 线性淡出。
double computeNarrowCardOpacity(double zoom) =>
    1.0 - morphSegment(zoom.clamp(0.0, 1.0), 0.0, 0.35);

/// 计算宽版卡片文字不透明度：`zoom` `0.45 -> 0.85` 线性淡入。
double computeWideCardOpacity(double zoom) =>
    morphSegment(zoom.clamp(0.0, 1.0), 0.45, 0.85);

/// 是否应挂载窄版卡片文字子树。
bool shouldMountNarrowCard(double zoom) => zoom.clamp(0.0, 1.0) < 0.36;

/// 是否应挂载宽版卡片文字子树（仅 `|columnIndex - focus| < 1.5` 的列）。
bool shouldMountWideCard({
  required double zoom,
  required int columnIndex,
  required double focus,
}) =>
    zoom.clamp(0.0, 1.0) > 0.40 && (columnIndex - focus).abs() < 1.5;

/// 顶栏标题随 [zoom] 从「第 N 周」过渡到「今天 / 周X」的单帧视觉参数。
class ScheduleTitleZoomVisuals {
  final double weekOpacity;
  final double weekOffsetY;
  final double dayOpacity;
  final double dayOffsetY;
  final bool showDaySubtitle;

  const ScheduleTitleZoomVisuals({
    required this.weekOpacity,
    required this.weekOffsetY,
    required this.dayOpacity,
    required this.dayOffsetY,
    required this.showDaySubtitle,
  });
}

/// 计算顶栏主副标题随缩放进度 [zoom] 过渡的透明度和位移（纯函数）。
ScheduleTitleZoomVisuals computeScheduleTitleZoomVisuals(double zoom) {
  final z = zoom.clamp(0.0, 1.0);
  final outPhase = morphSegment(z, 0.0, 0.5);
  final inPhase = morphSegment(z, 0.5, 1.0);
  return ScheduleTitleZoomVisuals(
    weekOpacity: 1.0 - outPhase,
    weekOffsetY: -14.0 * outPhase,
    dayOpacity: inPhase,
    dayOffsetY: 14.0 * (1.0 - inPhase),
    showDaySubtitle: z >= 0.5,
  );
}

/// 格式化单日宽版卡片的时刻与节次行：`08:00–09:40 · 第1-2节`，无钟点时仅 `第1-2节`。
String formatWideCardScheduleLine(
  Course course,
  Map<int, SectionTime> sectionTimes,
) {
  final sectionLabel = '第${course.startSection}-${course.endSection}节';
  final clock = CourseClock(course, sectionTimes);
  final start = clock.startTime;
  final end = clock.endTime;
  if (start != null && start.isNotEmpty && end != null && end.isNotEmpty) {
    return '$start–$end · $sectionLabel';
  }
  return sectionLabel;
}

/// 格式化单日宽版卡片的教室与教师行：`D1318 · 教师`，单项存在时不留孤立 `·`。
String formatWideCardMetaLine(Course course) {
  final location = course.location?.trim() ?? '';
  final teacher = course.teacher?.trim() ?? '';
  if (location.isNotEmpty && teacher.isNotEmpty) {
    return '$location · $teacher';
  }
  if (location.isNotEmpty) return location;
  if (teacher.isNotEmpty) return teacher;
  return '';
}

/// 格式化单日当前时间线左侧的时刻文字（`HH:mm`）。
String formatClockHHmm(DateTime time) {
  final hh = time.hour.toString().padLeft(2, '0');
  final mm = time.minute.toString().padLeft(2, '0');
  return '$hh:$mm';
}

/// 计算今天已结束课程卡片的降饱和颜色（保留白字对比度可读性）。
Color desaturateCourseColor(Color base, Brightness brightness) {
  final hsl = HSLColor.fromColor(base);
  final desaturated = hsl
      .withSaturation((hsl.saturation * 0.30).clamp(0.0, 1.0))
      .withLightness(
        brightness == Brightness.dark
            ? (hsl.lightness * 0.85).clamp(0.20, 0.44)
            : (hsl.lightness + 0.06).clamp(0.36, 0.56),
      );
  return desaturated.toColor();
}

/// 计算「进入今天时把当前时刻滚到可视区上三分之一处」的目标纵向滚动偏移（纯函数）。
double computeScrollOffsetForTime({
  required double timeOffsetY,
  required double viewportHeight,
  required double maxScrollExtent,
}) {
  if (maxScrollExtent <= 0.0 || viewportHeight <= 0.0) return 0.0;
  final ideal = timeOffsetY - viewportHeight / 3.0;
  return ideal.clamp(0.0, maxScrollExtent);
}

/// 状态标签中文文案。
String courseStatusLabel(CourseStatus status) => switch (status) {
      CourseStatus.ongoing => '进行中',
      CourseStatus.upcoming => '未开始',
      CourseStatus.done => '已结束',
    };

/// 底栏指示器松手落定的目标段归属（`true` 为「今日」侧，`false` 为「课表」侧）。
///
/// 与 `ScheduleZoomController.endDockDrag` 共用同一速度投影公式，保证底栏在松手时
/// 判断「是否切到新段并触发 press 震动」与实际视图落定完全一致。
bool resolveDockDragWantsToday({
  required double zoom,
  required double velocityPerSegment,
}) {
  final projected = zoom + velocityPerSegment * 0.12;
  return projected >= 0.5 || velocityPerSegment > 2.2;
}
