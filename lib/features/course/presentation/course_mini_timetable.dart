import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/theme/course_card_color.dart';
import 'package:recess/features/course/application/course_form_provider.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';

const double _miniGridHeight = 152.0;

/// 上半区实时迷你课表卡片：展示同学期已有普通课轮廓与当前编辑课实时预览，
/// 支持点星期或直点网格落位、实时撞课提醒与整周课顶部全天色条预览。
class CourseMiniTimetableCard extends ConsumerWidget {
  final bool fullWeek;
  const CourseMiniTimetableCard({super.key, required this.fullWeek});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (
      id,
      semesterId,
      name,
      location,
      dayOfWeek,
      startSection,
      endSection,
      weeks,
      colorValue,
    ) = ref.watch(
      courseFormProvider.select((c) => (
            c.id,
            c.semesterId,
            c.name,
            c.location,
            c.dayOfWeek,
            c.startSection,
            c.endSection,
            c.weeks,
            c.colorValue,
          )),
    );
    final allPeers =
        ref.watch(courseEditPeersProvider(semesterId)).valueOrNull ??
            const <Course>[];
    final sectionTimes = ref.watch(sectionTimesProvider);
    final totalWeeks = fullWeek
        ? ref.watch(
            activeSemesterProvider.select(
              (s) => s.whenOrNull(data: (sem) => sem?.totalWeeks) ?? 18,
            ),
          )
        : 18;

    // 整周课与普通课分表存储，整周课模式不按 id 过滤普通课以避免跨表 ID 碰撞。
    final otherPeers = (fullWeek || id.isEmpty)
        ? allPeers
        : [for (final p in allPeers) if (p.id != id) p];

    final visibleSections = miniTimetableSectionCount(
      lastTimedSection: lastTimedSection(sectionTimes),
      peers: otherPeers,
      draftEndSection: fullWeek ? 1 : endSection,
    );
    final unitH = _miniGridHeight / visibleSections;
    final axisTicks = miniTimetableAxisTicks(visibleSections);

    final draftSnapshot = Course(
      id: id,
      semesterId: semesterId,
      name: name,
      location: location,
      dayOfWeek: dayOfWeek,
      startSection: startSection,
      endSection: endSection,
      weeks: weeks,
      colorValue: colorValue,
    );
    final conflicts = findConflictingCourses(
      draft: draftSnapshot,
      peers: otherPeers,
      fullWeek: fullWeek,
    );

    final peersByDay = List<List<Course>>.generate(7, (_) => <Course>[]);
    for (final peer in otherPeers) {
      final idx = peer.dayOfWeek - 1;
      if (idx >= 0 && idx < 7) peersByDay[idx].add(peer);
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;
    final surfaceSubtle = AppColors.surfaceSubtle(theme.brightness);
    final peerFill =
        isDark ? const Color(0x14EDF2FC) : const Color(0x13182033);
    final peerTextColor =
        isDark ? const Color(0x70EDF2FC) : const Color(0x6B182033);
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final selectedInk = courseTintedInkColor(
      colorValue,
      dark: isDark,
      style: paletteStyle,
    );
    final liveDisplayColor = courseCardColor(
      Color(colorValue),
      theme.brightness,
      paletteStyle: paletteStyle,
    );

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 2, 12, 12),
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 9),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: colorScheme.outlineVariant.withAlpha(isDark ? 160 : 185),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 90 : 18),
            blurRadius: isDark ? 20 : 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 星期表头行：选中星期禁止底色框、圆角背景或边框，仅改变文字色与加粗。
          Row(
            children: [
              SizedBox(
                width: 22,
                child: Center(
                  child: Text(
                    '节',
                    style: TextStyle(
                      fontSize: 9.5,
                      color: colorScheme.onSurfaceVariant.withAlpha(170),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Row(
                  children: [
                    for (var i = 0; i < 7; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        child: _WeekdayHeaderCell(
                          day: i + 1,
                          label: '周${AppConstants.weekdayLabels[i]}',
                          selected: !fullWeek && dayOfWeek == i + 1,
                          interactive: !fullWeek,
                          selectedColor: selectedInk,
                          unselectedColor: colorScheme.onSurfaceVariant,
                          onTap: () {
                            AppHaptics.tick();
                            ref
                                .read(courseFormProvider.notifier)
                                .setDayOfWeek(i + 1);
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (fullWeek)
            Container(
              key: const Key('course-edit-fullweek-preview'),
              height: 24,
              margin: const EdgeInsets.only(top: 2, bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: liveDisplayColor,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${name.trim().isEmpty ? '未命名整周课' : name.trim()} · 整周',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    formatWeeksSummary(weeks, totalWeeks: totalWeeks),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            )
          else
            const SizedBox(height: 4),
          // 152 dp 微缩 7 列课表网格（7 列统一中性底色，严禁列高亮）
          SizedBox(
            height: _miniGridHeight,
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: _miniGridHeight,
                  child: Stack(
                    children: [
                      for (final tick in axisTicks)
                        Positioned(
                          left: 0,
                          right: 0,
                          top: (tick - 1) * unitH,
                          height: unitH,
                          child: Center(
                            child: Text(
                              '$tick',
                              style: TextStyle(
                                fontSize: 9,
                                color: colorScheme.onSurfaceVariant
                                    .withAlpha(165),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Row(
                    children: [
                      for (var i = 0; i < 7; i++) ...[
                        if (i > 0) const SizedBox(width: 2),
                        Expanded(
                          child: Container(
                            key: Key('course-edit-mini-col-${i + 1}'),
                            height: _miniGridHeight,
                            decoration: BoxDecoration(
                              color: surfaceSubtle,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTapUp: fullWeek
                                  ? null
                                  : (details) {
                                      final next = computeMiniGridTapRange(
                                        dy: details.localPosition.dy,
                                        gridHeight: _miniGridHeight,
                                        visibleSections: visibleSections,
                                        currentStart: startSection,
                                        currentEnd: endSection,
                                      );
                                      AppHaptics.tick();
                                      ref
                                          .read(courseFormProvider.notifier)
                                          .setSlot(
                                            dayOfWeek: i + 1,
                                            startSection: next.startSection,
                                            endSection: next.endSection,
                                          );
                                    },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  for (final peer in peersByDay[i])
                                    Positioned(
                                      left: 1.5,
                                      right: 1.5,
                                      top: ((peer.startSection - 1) * unitH + 1)
                                          .clamp(0.0, _miniGridHeight - 4.0),
                                      height: math.max(
                                        4.0,
                                        math.min(
                                          _miniGridHeight -
                                              ((peer.startSection - 1) * unitH +
                                                  1),
                                          (peer.endSection -
                                                      peer.startSection +
                                                      1) *
                                                  unitH -
                                              2,
                                        ),
                                      ),
                                      child: IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: peerFill,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            child: Padding(
                                              padding: const EdgeInsets.all(2),
                                              child: Text(
                                                peer.name,
                                                style: TextStyle(
                                                  fontSize: 8,
                                                  fontWeight: FontWeight.w600,
                                                  height: 1.1,
                                                  color: peerTextColor,
                                                ),
                                                overflow: TextOverflow.clip,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (!fullWeek && dayOfWeek == i + 1)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: _MiniLiveCourseBlock(
                                          key: const Key(
                                            'course-edit-live-block',
                                          ),
                                          name: name,
                                          location: location,
                                          fillColor: liveDisplayColor,
                                          isDark: isDark,
                                          topFraction:
                                              (startSection - 1) /
                                                  visibleSections,
                                          heightFraction:
                                              (endSection - startSection + 1) /
                                                  visibleSections,
                                          gridHeight: _miniGridHeight,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 实时状态 / 冲突提示条
          if (conflicts.isNotEmpty)
            _ConflictBanner(
              key: const Key('course-edit-conflict-banner'),
              conflicts: conflicts,
              isDark: isDark,
            )
          else
            Container(
              key: const Key('course-edit-status-banner'),
              margin: const EdgeInsets.only(top: 7),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: surfaceSubtle,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      fullWeek
                          ? '预览：全天行横跨 7 列显示'
                          : '点上方网格可直接改星期与节次 · 无冲突',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    fullWeek
                        ? '${weeks.length} 周'
                        : formatSectionTimeRange(
                            startSection: startSection,
                            endSection: endSection,
                            sectionTimes: sectionTimes,
                          ),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _WeekdayHeaderCell extends StatelessWidget {
  final int day;
  final String label;
  final bool selected;
  final bool interactive;
  final Color selectedColor;
  final Color unselectedColor;
  final VoidCallback onTap;

  const _WeekdayHeaderCell({
    required this.day,
    required this.label,
    required this.selected,
    required this.interactive,
    required this.selectedColor,
    required this.unselectedColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: interactive,
      selected: selected,
      label: label,
      child: GestureDetector(
        key: Key('course-edit-day-$day'),
        behavior: HitTestBehavior.opaque,
        onTap: interactive ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? selectedColor : unselectedColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 迷你课表中的当前编辑课程实时色块：纵向位移与高度由真实物理弹簧驱动，静止零活动 Ticker。
class _MiniLiveCourseBlock extends StatelessWidget {
  final String name;
  final String? location;
  final Color fillColor;
  final bool isDark;
  final double topFraction;
  final double heightFraction;
  final double gridHeight;

  const _MiniLiveCourseBlock({
    super.key,
    required this.name,
    required this.location,
    required this.fillColor,
    required this.isDark,
    required this.topFraction,
    required this.heightFraction,
    required this.gridHeight,
  });

  @override
  Widget build(BuildContext context) {
    final displayTitle = name.trim().isEmpty ? '新课程' : name.trim();
    final displayLocation = location?.trim() ?? '';

    final blockContent = DecoratedBox(
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 95 : 50),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2.5, vertical: 2),
          child: Text.rich(
            TextSpan(
              text: displayTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 8.5,
                fontWeight: FontWeight.w700,
                height: 1.15,
              ),
              children: [
                if (displayLocation.isNotEmpty)
                  TextSpan(
                    text: '\n@$displayLocation',
                    style: TextStyle(
                      color: Colors.white.withAlpha(230),
                      fontSize: 7.5,
                      fontWeight: FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
              ],
            ),
            overflow: TextOverflow.clip,
          ),
        ),
      ),
    );

    return SpringValueBuilder(
      target: topFraction,
      spring: AppMotion.settle,
      child: blockContent,
      builder: (context, topVal, builtChild) => SpringValueBuilder(
        target: heightFraction,
        spring: AppMotion.settle,
        child: builtChild,
        builder: (context, heightVal, innerChild) {
          final topPx =
              (topVal * gridHeight + 1.0).clamp(0.0, gridHeight - 6.0);
          final maxHeight = math.max(6.0, gridHeight - topPx - 1.0);
          final heightPx =
              (heightVal * gridHeight - 2.0).clamp(6.0, maxHeight);
          return Align(
            alignment: Alignment.topCenter,
            child: Padding(
              padding: EdgeInsets.only(left: 1, right: 1, top: topPx),
              child: SizedBox(
                width: double.infinity,
                height: heightPx,
                child: innerChild,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ConflictBanner extends StatelessWidget {
  final List<Course> conflicts;
  final bool isDark;

  const _ConflictBanner({
    super.key,
    required this.conflicts,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final first = conflicts.first;
    final base =
        '与「${first.name}」第 ${first.startSection}–${first.endSection} 节时间重叠';
    final message =
        conflicts.length > 1 ? '$base等 ${conflicts.length} 门课' : base;
    final warnBg =
        isDark ? const Color(0x24F7A557) : const Color(0xFFFFF3E5);
    final warnFg = isDark ? const Color(0xFFF7A557) : const Color(0xFFB5540B);

    return Container(
      margin: const EdgeInsets.only(top: 7),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: warnBg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 15, color: warnFg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              message,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: warnFg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
