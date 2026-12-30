import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/features/course/application/course_form_provider.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';

/// 上课周次卡片（默认展开、可折叠）：单行 5 等分快捷条 + 6 列连续融合色带，
/// 保留点击切换与横向滑动 / 长按拖动连续涂抹勾选及刻度触感。
class CourseWeeksSelector extends ConsumerStatefulWidget {
  const CourseWeeksSelector({super.key});

  @override
  ConsumerState<CourseWeeksSelector> createState() =>
      _CourseWeeksSelectorState();
}

class _CourseWeeksSelectorState extends ConsumerState<CourseWeeksSelector> {
  final Map<int, GlobalKey> _cellKeys = <int, GlobalKey>{};
  bool _expanded = true;
  int _lastTotalWeeks = 18;
  Offset? _pointerDownPos;
  bool? _paintSelected;
  int? _lastPaintedWeek;

  GlobalKey _keyFor(int week) => _cellKeys.putIfAbsent(week, () => GlobalKey());

  int? _hitWeek(Offset globalPosition) {
    for (var w = 1; w <= _lastTotalWeeks; w++) {
      final box =
          _cellKeys[w]?.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final rect = (box.localToGlobal(Offset.zero) & box.size).inflate(2);
      if (rect.contains(globalPosition)) return w;
    }
    return null;
  }

  void _startPaint(Offset globalPosition, {Offset? initialDownPos}) {
    final anchor = initialDownPos ?? globalPosition;
    final week = _hitWeek(anchor) ?? _hitWeek(globalPosition);
    if (week == null) return;
    final current = ref.read(courseFormProvider).weeks;
    _paintSelected = !current.contains(week);
    _lastPaintedWeek = null;
    _applyPaint(week);
    if (initialDownPos != null) {
      _updatePaint(globalPosition);
    }
  }

  void _updatePaint(Offset globalPosition) {
    final week = _hitWeek(globalPosition);
    if (week == null) return;
    if (_paintSelected == null) {
      _startPaint(globalPosition);
      return;
    }
    _applyPaint(week);
  }

  void _applyPaint(int week) {
    if (week == _lastPaintedWeek) return;
    _lastPaintedWeek = week;
    final target = _paintSelected;
    if (target == null) return;
    final hasWeek = ref.read(courseFormProvider).weeks.contains(week);
    if (hasWeek != target) {
      AppHaptics.tick();
      ref
          .read(courseFormProvider.notifier)
          .toggleWeek(week, maxWeek: math.max(40, _lastTotalWeeks));
    }
  }

  void _endPaint() {
    _paintSelected = null;
    _lastPaintedWeek = null;
  }

  @override
  Widget build(BuildContext context) {
    final weeks = ref.watch(courseFormProvider.select((c) => c.weeks));
    final colorValue =
        ref.watch(courseFormProvider.select((c) => c.colorValue));
    final totalWeeks = ref.watch(
      activeSemesterProvider.select(
        (s) => s.whenOrNull(data: (sem) => sem?.totalWeeks) ?? 18,
      ),
    );
    _lastTotalWeeks = totalWeeks;

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;
    final surfaceSubtle = AppColors.surfaceSubtle(theme.brightness);
    final surfaceMuted = AppColors.surfaceMuted(theme.brightness);
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final softTint = courseSoftTintColor(
      colorValue,
      dark: isDark,
      style: paletteStyle,
    );
    final inkColor = courseTintedInkColor(
      colorValue,
      dark: isDark,
      style: paletteStyle,
    );
    final weekSet = weeks.toSet();
    final summary = formatWeeksSummary(weeks, totalWeeks: totalWeeks);
    final form = ref.read(courseFormProvider.notifier);
    final rowCount = (totalWeeks + 5) ~/ 6;

    Widget quickAction(String label, VoidCallback onPressed) => Expanded(
          child: TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(7),
              ),
              foregroundColor: colorScheme.onSurfaceVariant,
              textStyle: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            onPressed: () {
              AppHaptics.tick();
              onPressed();
            },
            child: Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        );

    return Container(
      decoration: BoxDecoration(
        color: surfaceSubtle,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.outlineVariant.withAlpha(isDark ? 140 : 165),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            expanded: _expanded,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                key: const Key('course-edit-weeks-header'),
                onTap: () {
                  AppHaptics.tick();
                  setState(() => _expanded = !_expanded);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_today_outlined,
                        size: 16,
                        color: colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '上课周次',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.onSurface,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (!_expanded) ...[
                        const SizedBox(width: 6),
                        Text(
                          '已选 ${weeks.length} 周',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                      const SizedBox(width: 4),
                      Icon(
                        _expanded
                            ? Icons.keyboard_arrow_up_rounded
                            : Icons.keyboard_arrow_down_rounded,
                        size: 18,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 单行 5 等分快捷条，绝不折行
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: surfaceMuted,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Row(
                        children: [
                          quickAction(
                            '全选',
                            () => form.setAllWeeks(
                              List.generate(totalWeeks, (i) => i + 1),
                            ),
                          ),
                          quickAction('单周', () => form.setOddWeeks(totalWeeks)),
                          quickAction('双周', () => form.setEvenWeeks(totalWeeks)),
                          quickAction('反选', () => form.invertWeeks(totalWeeks)),
                          quickAction('清空', form.clearWeeks),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // 6 列连续融合色带（支持点选与横向/长按滑动连续涂抹）
                  Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (e) {
                      if (!mounted) return;
                      _pointerDownPos = e.position;
                    },
                    onPointerUp: (_) {
                      if (!mounted) return;
                      _pointerDownPos = null;
                    },
                    onPointerCancel: (_) {
                      if (!mounted) return;
                      _pointerDownPos = null;
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: (d) => _startPaint(
                        d.globalPosition,
                        initialDownPos: _pointerDownPos,
                      ),
                      onHorizontalDragUpdate: (d) =>
                          _updatePaint(d.globalPosition),
                      onHorizontalDragEnd: (_) => _endPaint(),
                      onHorizontalDragCancel: _endPaint,
                      onLongPressStart: (d) => _startPaint(
                        d.globalPosition,
                        initialDownPos: _pointerDownPos,
                      ),
                      onLongPressMoveUpdate: (d) =>
                          _updatePaint(d.globalPosition),
                      onLongPressEnd: (_) => _endPaint(),
                      onLongPressCancel: _endPaint,
                      child: Column(
                        key: const Key('course-edit-weeks-wrap'),
                        children: [
                          for (var row = 0; row < rowCount; row++) ...[
                            if (row > 0) const SizedBox(height: 6),
                            Row(
                              children: [
                                for (var col = 0; col < 6; col++)
                                  Expanded(
                                    child: _buildGridSlot(
                                      week: row * 6 + col + 1,
                                      totalWeeks: totalWeeks,
                                      weekSet: weekSet,
                                      softTint: softTint,
                                      inkColor: inkColor,
                                      unselectedColor:
                                          colorScheme.onSurfaceVariant,
                                      onToggle: (w) {
                                        AppHaptics.tick();
                                        form.toggleWeek(
                                          w,
                                          maxWeek: math.max(40, totalWeeks),
                                        );
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        '滑动可连续勾选',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '已选 ${weeks.length} 周',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGridSlot({
    required int week,
    required int totalWeeks,
    required Set<int> weekSet,
    required Color softTint,
    required Color inkColor,
    required Color unselectedColor,
    required ValueChanged<int> onToggle,
  }) {
    if (week > totalWeeks) {
      return const SizedBox(height: 31);
    }
    final selected = weekSet.contains(week);
    return KeyedSubtree(
      key: _keyFor(week),
      child: _WeekRibbonCell(
        week: week,
        selected: selected,
        borderRadius: weekRibbonCorners(week: week, selectedWeeks: weekSet),
        selectedFill: softTint,
        selectedTextColor: inkColor,
        unselectedTextColor: unselectedColor,
        onTap: () => onToggle(week),
      ),
    );
  }
}

class _WeekRibbonCell extends StatelessWidget {
  final int week;
  final bool selected;
  final BorderRadius borderRadius;
  final Color selectedFill;
  final Color selectedTextColor;
  final Color unselectedTextColor;
  final VoidCallback onTap;

  const _WeekRibbonCell({
    required this.week,
    required this.selected,
    required this.borderRadius,
    required this.selectedFill,
    required this.selectedTextColor,
    required this.unselectedTextColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      label: '第 $week 周',
      child: GestureDetector(
        key: Key('course-edit-week-$week'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: selected ? selectedFill : Colors.transparent,
            borderRadius: borderRadius,
          ),
          child: SizedBox(
            height: 31,
            child: Center(
              child: Text(
                '$week',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: selected ? selectedTextColor : unselectedTextColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
