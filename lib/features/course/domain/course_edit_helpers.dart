import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/settings/domain/section_time.dart';

/// 冷暖平衡八色板的中文色名，顺序与 [AppConstants.coursePalette] 一一对应。
const List<String> coursePaletteNames = [
  '晴海蓝',
  '青瓷绿',
  '琥珀橙',
  '鸢尾紫',
  '珊瑚莓',
  '浅湾青',
  '暖陶棕',
  '翡翠绿',
];

/// 蓝染和色八色板的中文色名，顺序与蓝染八色一一对应。
const List<String> courseNipponPaletteNames = [
  '群青蓝',
  '赤陶棕',
  '松青绿',
  '藤蔓紫',
  '秋栗黄',
  '梅紫红',
  '苔藓绿',
  '暖褐棕',
];

/// 返回指定配色方案对应的 8 个中文色名。
List<String> coursePaletteNamesFor(CoursePaletteStyle style) => switch (style) {
      CoursePaletteStyle.classic => coursePaletteNames,
      CoursePaletteStyle.nippon => courseNipponPaletteNames,
    };

const List<int> _courseInkLight = [
  0xFF1D67B8,
  0xFF1E7366,
  0xFFB04D1A,
  0xFF4950B8,
  0xFFB5384D,
  0xFF1B6F8A,
  0xFF7D5B3E,
  0xFF217359,
];

const List<int> _courseInkDark = [
  0xFF8CC4FF,
  0xFF7AD8CA,
  0xFFFFA87A,
  0xFFB3B8FF,
  0xFFFF9BA9,
  0xFF7CD4EE,
  0xFFDFBFA4,
  0xFF82D9BC,
];

/// 解析颜色对应的展示名称；当前配色方案下的新旧色自动映射，自定义 ARGB 返回「自定义」。
String courseColorName(
  int colorValue, {
  CoursePaletteStyle style = CoursePaletteStyle.classic,
}) {
  final index = AppConstants.coursePaletteIndex(colorValue, style: style);
  if (index == null) return '自定义';
  return coursePaletteNamesFor(style)[index];
}

/// 解析当前课程色在浅/深底面上的高对比柔底文字色（用于选中星期与周次色带数字）。
///
/// 经典八色（含旧十色映射）采用调校好的高对比色值；蓝染和色与自定义 ARGB 保证相对
/// 浅色白底或深色暗底至少 4.5:1 的可读对比度。
Color courseTintedInkColor(
  int colorValue, {
  required bool dark,
  CoursePaletteStyle style = CoursePaletteStyle.classic,
}) {
  if (style == CoursePaletteStyle.classic) {
    final index = AppConstants.coursePaletteIndex(colorValue, style: style);
    if (index != null) {
      return Color((dark ? _courseInkDark : _courseInkLight)[index]);
    }
  }
  final resolved =
      AppConstants.courseDisplayColor(colorValue, dark: dark, style: style);
  final opaque = Color(resolved).withAlpha(0xFF);
  final background = dark ? AppColors.surfaceDark : AppColors.surfaceLight;
  var hsl = HSLColor.fromColor(opaque);
  if (dark && hsl.lightness < 0.68) {
    hsl = hsl.withLightness(0.68);
  } else if (!dark && hsl.lightness > 0.42) {
    hsl = hsl.withLightness(0.42);
  }
  var candidate = hsl.toColor();
  while (_contrastRatio(candidate, background) < 4.5) {
    final nextLightness = dark
        ? math.min(1.0, hsl.lightness + 0.02)
        : math.max(0.0, hsl.lightness - 0.02);
    if (nextLightness == hsl.lightness) break;
    hsl = hsl.withLightness(nextLightness);
    candidate = hsl.toColor();
  }
  return candidate;
}

/// 解析当前课程色的柔和底色（用于连续周次色带填充）。
Color courseSoftTintColor(
  int colorValue, {
  required bool dark,
  CoursePaletteStyle style = CoursePaletteStyle.classic,
}) {
  final display = Color(
    AppConstants.courseDisplayColor(colorValue, dark: dark, style: style),
  );
  return display.withAlpha(dark ? 66 : 36);
}

double _contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final lighter = math.max(la, lb);
  final darker = math.min(la, lb);
  return (lighter + 0.05) / (darker + 0.05);
}

/// 查找与当前草稿时间重叠的同学期其他普通课（同星期 + 节次重叠 + 周次有交集）。
///
/// - 整周课（`fullWeek == true`）或草稿周次为空时返回空列表；
/// - 若 `draft.id` 非空，自动排除自身；
/// - 结果按开始节次、结束节次、课程名、id 稳定排序。
List<Course> findConflictingCourses({
  required Course draft,
  required List<Course> peers,
  bool fullWeek = false,
}) {
  if (fullWeek || draft.weeks.isEmpty) return const [];
  final draftWeeks = draft.weeks.toSet();
  final conflicts = <Course>[];
  for (final peer in peers) {
    if (draft.id.isNotEmpty && peer.id == draft.id) continue;
    if (draft.semesterId.isNotEmpty &&
        peer.semesterId.isNotEmpty &&
        peer.semesterId != draft.semesterId) {
      continue;
    }
    if (peer.dayOfWeek != draft.dayOfWeek) continue;
    if (peer.startSection > draft.endSection ||
        draft.startSection > peer.endSection) {
      continue;
    }
    if (!peer.weeks.any(draftWeeks.contains)) continue;
    conflicts.add(peer);
  }
  conflicts.sort((a, b) {
    final startCmp = a.startSection.compareTo(b.startSection);
    if (startCmp != 0) return startCmp;
    final endCmp = a.endSection.compareTo(b.endSection);
    if (endCmp != 0) return endCmp;
    final nameCmp = a.name.compareTo(b.name);
    if (nameCmp != 0) return nameCmp;
    return a.id.compareTo(b.id);
  });
  return conflicts;
}

/// 将已选周次格式化为简洁中文摘要（空 / 全周 / 单周 / 双周 / 混合区段）。
String formatWeeksSummary(List<int> weeks, {required int totalWeeks}) {
  final unique = <int>{for (final w in weeks) if (w >= 1) w};
  if (unique.isEmpty) return '未选周次';
  final sorted = unique.toList()..sort();

  if (totalWeeks >= 1 &&
      sorted.length == totalWeeks &&
      sorted.first == 1 &&
      sorted.last == totalWeeks) {
    return totalWeeks == 1 ? '1 周（全周）' : '1–$totalWeeks 周（全周）';
  }

  if (sorted.length >= 2) {
    var stepTwo = true;
    for (var i = 1; i < sorted.length; i++) {
      if (sorted[i] - sorted[i - 1] != 2) {
        stepTwo = false;
        break;
      }
    }
    if (stepTwo) {
      final isOdd = sorted.first.isOdd;
      final coversSemesterParity =
          (isOdd && sorted.first == 1 && sorted.last + 2 > totalWeeks) ||
          (!isOdd && sorted.first == 2 && sorted.last + 2 > totalWeeks);
      if (sorted.length >= 3 || coversSemesterParity) {
        return '${sorted.first}–${sorted.last} 周（${isOdd ? '单周' : '双周'}）';
      }
    }
  }

  final runs = <String>[];
  var start = sorted.first;
  var prev = sorted.first;
  for (var i = 1; i < sorted.length; i++) {
    final current = sorted[i];
    if (current == prev + 1) {
      prev = current;
    } else {
      runs.add(start == prev ? '$start' : '$start–$prev');
      start = prev = current;
    }
  }
  runs.add(start == prev ? '$start' : '$start–$prev');
  return '${runs.join('、')} 周';
}

/// 计算迷你课表纵向展示的总节数：覆盖作息表、同学期其他课程与当前草稿，
/// 钳制在 `[minSections, maxSections]`（默认 `[8, AppConstants.maxSections]`）。
int miniTimetableSectionCount({
  required int lastTimedSection,
  required List<Course> peers,
  required int draftEndSection,
  int minSections = 8,
  int maxSections = AppConstants.maxSections,
}) {
  var count = math.max(lastTimedSection, draftEndSection);
  for (final peer in peers) {
    if (peer.endSection > count) count = peer.endSection;
  }
  return count.clamp(minSections, maxSections);
}

/// 迷你课表左侧节次刻度轴的代表节次号（如 `1, 3, 5, 7, 9, 11`）。
List<int> miniTimetableAxisTicks(int visibleSections) {
  if (visibleSections <= 0) return const [];
  return [for (var s = 1; s <= visibleSections; s += 2) s];
}

/// 节次步进器的上限节次：取 `max(lastTimedSection, draftEndSection)`，
/// 至少 12、至多 [AppConstants.maxSections]。
int stepperMaxSection({
  required Map<int, SectionTime> sectionTimes,
  required int draftEndSection,
}) =>
    math.max(lastTimedSection(sectionTimes), draftEndSection).clamp(
          12,
          AppConstants.maxSections,
        );

/// 根据点击迷你课表某列的纵向偏移 [dy]，保持当前节次跨度并钳制在 `[1, visibleSections]` 内，
/// 返回新的起止节次。
({int startSection, int endSection}) computeMiniGridTapRange({
  required double dy,
  required double gridHeight,
  required int visibleSections,
  required int currentStart,
  required int currentEnd,
}) {
  final safeVisible = visibleSections < 1 ? 1 : visibleSections;
  final span = math.max(1, currentEnd - currentStart + 1);
  if (span >= safeVisible) {
    return (startSection: 1, endSection: safeVisible);
  }
  if (gridHeight <= 0) {
    final start = currentStart.clamp(1, safeVisible - span + 1);
    return (startSection: start, endSection: start + span - 1);
  }
  final clampedDy = dy.clamp(0.0, math.max(0.0, gridHeight - 0.0001));
  final tappedSection =
      ((clampedDy / gridHeight) * safeVisible).floor().clamp(0, safeVisible - 1) +
          1;
  final maxStart = safeVisible - span + 1;
  final start = tappedSection.clamp(1, maxStart);
  final end = (start + span - 1).clamp(start, safeVisible);
  return (startSection: start, endSection: end);
}

/// 计算 6 列周次连续融合色带中第 [week] 周（1-based）的四角圆角：
/// 同一行中相邻已选周次内侧圆角为 0，起止端圆角为 [radius]（默认 9 dp），
/// 跨行不连接；未选周次返回 [BorderRadius.zero]。
BorderRadius weekRibbonCorners({
  required int week,
  required Set<int> selectedWeeks,
  int columns = 6,
  double radius = 9.0,
}) {
  if (week < 1 || columns < 1 || !selectedWeeks.contains(week)) {
    return BorderRadius.zero;
  }
  final col = (week - 1) % columns;
  final hasPrev = col > 0 && selectedWeeks.contains(week - 1);
  final hasNext = col < columns - 1 && selectedWeeks.contains(week + 1);
  if (!hasPrev && !hasNext) {
    return BorderRadius.circular(radius);
  }
  if (!hasPrev) {
    return BorderRadius.horizontal(left: Radius.circular(radius));
  }
  if (!hasNext) {
    return BorderRadius.horizontal(right: Radius.circular(radius));
  }
  return BorderRadius.zero;
}

/// 格式化起止节次对应的时间段（如 `10:00–11:40`）；缺失作息时间时回退节次描述。
String formatSectionTimeRange({
  required int startSection,
  required int endSection,
  required Map<int, SectionTime> sectionTimes,
}) {
  final start = sectionTimes[startSection]?.startTime ?? '';
  final end = sectionTimes[endSection]?.endTime ?? '';
  if (start.isNotEmpty && end.isNotEmpty) {
    return '$start–$end';
  }
  if (startSection == endSection) return '第 $startSection 节';
  return '第 $startSection–$endSection 节';
}
