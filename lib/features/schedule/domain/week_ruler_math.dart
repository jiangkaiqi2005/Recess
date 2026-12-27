import 'dart:math' as math;

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/motion/page_morph.dart';

/// 周标尺几何与交互常量（对应规格 §4.2）。
const double kRulerHeight = 96.0;
const double kRulerHorizontalMargin = 16.0;
const double kRulerHorizontalInset = 22.0;
const double kRulerBarWidth = 5.0;
const double kRulerBarMaxExtraWidth = 2.5;
const double kRulerBaseMinHeight = 5.0;
const double kRulerBaseExtraHeight = 22.0;
const double kRulerBaseHeightExponent = 1.6;
const double kRulerFisheyeExtraHeight = 24.0;
const double kRulerFisheyeSigma = 1.6;
const double kRulerTrackActivationDistance = 8.0;
const double kRulerCancelLiftThreshold = 140.0;
const double kRulerBubbleGap = 16.0;

/// 统计全学期每周（1..[totalWeeks]）的课程数（包含普通课与整周课，单门课重复周次去重）。
List<int> computeWeekCourseCounts({
  required List<Course> courses,
  required List<FullWeekCourse> fullWeekCourses,
  required int totalWeeks,
}) {
  final safeTotal = totalWeeks < 1 ? 1 : totalWeeks;
  final counts = List<int>.filled(safeTotal, 0);
  for (final course in courses) {
    final seen = <int>{};
    for (final week in course.weeks) {
      if (week >= 1 && week <= safeTotal && seen.add(week)) {
        counts[week - 1]++;
      }
    }
  }
  for (final course in fullWeekCourses) {
    final seen = <int>{};
    for (final week in course.weeks) {
      if (week >= 1 && week <= safeTotal && seen.add(week)) {
        counts[week - 1]++;
      }
    }
  }
  return counts;
}

/// 计算单根标尺竖条的基础高度：`5 + 22 * (count / maxCount)^1.6`。
///
/// 全学期 0 门课或该周 0 门课时安全兜底为 `5.0`。
double computeRulerBarBaseHeight({
  required int courseCount,
  required int maxCourseCount,
}) {
  if (maxCourseCount <= 0 || courseCount <= 0) {
    return kRulerBaseMinHeight;
  }
  final ratio = (courseCount / maxCourseCount).clamp(0.0, 1.0);
  return kRulerBaseMinHeight +
      kRulerBaseExtraHeight *
          math.pow(ratio, kRulerBaseHeightExponent).toDouble();
}

/// 将 1-based 连续周次 [week] 映射为标尺容器内的水平横坐标 `x`（安全兼容 `totalWeeks == 1`）。
double rulerWeekToX({
  required double week,
  required int totalWeeks,
  required double width,
  double inset = kRulerHorizontalInset,
}) {
  if (totalWeeks <= 1) {
    return width * 0.5;
  }
  final usableWidth = math.max(0.0, width - inset * 2.0);
  final clamped = week.clamp(1.0, totalWeeks.toDouble());
  return inset + (clamped - 1.0) * usableWidth / (totalWeeks - 1);
}

/// 将标尺容器内的局部横坐标 [dx] 映射为 1-based 连续周次（钳制在 `[1, totalWeeks]`，兼容单周不除零）。
double rulerXToWeek({
  required double dx,
  required int totalWeeks,
  required double width,
  double inset = kRulerHorizontalInset,
}) {
  if (totalWeeks <= 1) {
    return 1.0;
  }
  final usableWidth = width - inset * 2.0;
  if (usableWidth <= 0.0) {
    return 1.0;
  }
  final normalized = ((dx - inset) / usableWidth).clamp(0.0, 1.0);
  return 1.0 + normalized * (totalWeeks - 1);
}

/// 单根标尺竖条的完整绘制几何（纯数据）。
class RulerBarGeometry {
  final double x;
  final double width;
  final double height;
  final double bump;
  final double grow;

  const RulerBarGeometry({
    required this.x,
    required this.width,
    required this.height,
    required this.bump,
    required this.grow,
  });
}

/// 计算单根标尺竖条结合错峰生长与鱼眼放大后的绘制几何（纯函数）。
///
/// - 展开错峰：从 [originWeek] 向两边依次长出，相邻两根错开约 `2%`（极长学期自动压缩步进确保末根在 `t=1` 长满）；
/// - 鱼眼放大：`bump = exp(-((w - focusWeek) / 1.6)^2) * lens`，高度加 `24 * bump`，宽度 `5 + 2.5 * bump`。
RulerBarGeometry computeRulerBarGeometry({
  required int week,
  required int totalWeeks,
  required int originWeek,
  required int courseCount,
  required int maxCourseCount,
  required double expandProgress,
  required double focusWeek,
  required double lensStrength,
  required double rulerWidth,
  bool useStagger = true,
  double inset = kRulerHorizontalInset,
}) {
  final x = rulerWeekToX(
    week: week.toDouble(),
    totalWeeks: totalWeeks,
    width: rulerWidth,
    inset: inset,
  );
  final clampedT = expandProgress.clamp(0.0, 1.0);
  final double grow;
  if (!useStagger) {
    grow = clampedT;
  } else {
    final maxDist = math.max(originWeek - 1, totalWeeks - originWeek);
    final step = maxDist > 0 ? math.min(0.022, 0.44 / maxDist) : 0.0;
    final delay = 0.14 + (week - originWeek).abs() * step;
    final raw = morphSegment(clampedT, delay, delay + 0.42);
    grow = raw <= 0.0
        ? 0.0
        : (raw >= 1.0 ? 1.0 : _easeOutBack(raw));
  }

  final d = (week - focusWeek) / kRulerFisheyeSigma;
  final clampedLens = lensStrength.clamp(0.0, 1.0);
  final bump = math.exp(-d * d) * clampedLens;
  final baseHeight = computeRulerBarBaseHeight(
    courseCount: courseCount,
    maxCourseCount: maxCourseCount,
  );
  final width = kRulerBarWidth + kRulerBarMaxExtraWidth * bump;
  final height = math.max(
    0.0,
    (baseHeight + kRulerFisheyeExtraHeight * bump) * grow,
  );
  return RulerBarGeometry(
    x: x,
    width: width,
    height: height,
    bump: bump,
    grow: grow,
  );
}

/// 标准 `Curves.easeOutBack` 公式（纯数学实现，避免依赖 UI 曲线包）。
double _easeOutBack(double t) {
  const s = 1.70158;
  final inv = t - 1.0;
  return inv * inv * ((s + 1.0) * inv + s) + 1.0;
}

/// 判断周标尺下方是否绘制第 [week] 周的刻度标签（纯函数）。
///
/// 规则（规格 §4.2）：只标 `1`、`5`、`10`、`15`、`20`（及 `>20` 时每 5 周）和 `currentWeek`，
/// 紧挨 `currentWeek`（`|week - currentWeek| == 1`）的刻度让位不画。
bool shouldShowRulerTickLabel({
  required int week,
  required int totalWeeks,
  required int? currentWeek,
}) {
  if (week < 1 || week > totalWeeks) return false;
  if (currentWeek != null && week == currentWeek) return true;
  final isStandardTick = week == 1 || week % 5 == 0;
  if (!isStandardTick) return false;
  if (currentWeek != null && (week - currentWeek).abs() == 1) {
    return false;
  }
  return true;
}

/// 判断手指是否上移超过标尺顶部 [threshold]（默认 140 dp）进入取消区（纯函数）。
bool shouldCancelRulerDrag({
  required double fingerGlobalY,
  required double rulerTopGlobalY,
  double threshold = kRulerCancelLiftThreshold,
}) {
  return (rulerTopGlobalY - fingerGlobalY) > threshold;
}

/// 格式化周标尺气泡里的周起止日期范围：`12/7–12/13`；无开学日期时返回 null。
///
/// 按日历日推算（与 `lastSemesterDay` 一致），避免跨夏令时偏移 1 小时导致日期前移一天。
String? formatWeekDateRange(DateTime? semesterStart, int week) {
  if (semesterStart == null || week < 1) return null;
  final firstMonday = DateTime(
    semesterStart.year,
    semesterStart.month,
    semesterStart.day - (semesterStart.weekday - 1),
  );
  final start = DateTime(
    firstMonday.year,
    firstMonday.month,
    firstMonday.day + (week - 1) * 7,
  );
  final end = DateTime(start.year, start.month, start.day + 6);
  return '${start.month}/${start.day}–${end.month}/${end.day}';
}
