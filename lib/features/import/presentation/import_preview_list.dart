import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/features/import/domain/import_course.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

/// 文件和教务导入共用冲突提示及勾选列表。只有合并时才订阅现有课程。
class ImportPreviewList extends ConsumerWidget {
  final List<ImportCourse> courses;
  final ImportMode mode;
  final ValueChanged<int> onToggle;
  final bool divider;

  const ImportPreviewList({
    super.key,
    required this.courses,
    required this.mode,
    required this.onToggle,
    this.divider = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final merging = mode == ImportMode.merge;
    final existing = merging
        ? ref.watch(scheduleCoursesProvider).valueOrNull ?? const <Course>[]
        : const <Course>[];
    final conflicts = conflictNames(courses, existing);
    return Column(
      children: [
        if (conflicts.isNotEmpty)
          _ImportConflictBanner(
            names: conflicts,
            reason: merging ? '与现有课程或彼此同时段重叠' : '所选课程彼此同时段重叠',
          ),
        if (divider) const Divider(height: 1),
        Expanded(child: _list(context, conflicts)),
      ],
    );
  }

  Widget _list(BuildContext context, Set<String> conflictedNames) {
    final theme = Theme.of(context);
    if (courses.isEmpty) {
      return Center(
        child: Text('没有课程', style: theme.textTheme.bodyMedium),
      );
    }

    // 按星期分组，组内按起始节次排序，方便扫读。
    final grouped = <int, List<int>>{};
    for (var i = 0; i < courses.length; i++) {
      grouped.putIfAbsent(courses[i].dayOfWeek, () => []).add(i);
    }
    for (final indices in grouped.values) {
      indices.sort((a, b) =>
          courses[a].startSection.compareTo(courses[b].startSection));
    }
    final sortedDays = grouped.keys.toList()..sort();

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: sortedDays.length,
      itemBuilder: (context, dayIdx) {
        final day = sortedDays[dayIdx];
        final indices = grouped[day]!;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
                child: Text(
                  _dayLabel(day),
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              ...indices.map((i) {
                final c = courses[i];
                return _ImportCoursePreviewTile(
                  course: c,
                  conflicted: conflictedNames.contains(c.name),
                  onTap: () => onToggle(i),
                );
              }),
            ],
          ),
        );
      },
    );
  }

  static String _dayLabel(int day) {
    return day >= 1 && day <= 7 ? '周${AppConstants.weekdayLabels[day - 1]}' : '未知';
  }
}

/// 导入模式选择与说明（替换/合并），文件导入与 WebView 教务导入共用。
class ImportModeSelector extends StatelessWidget {
  final ImportMode mode;
  final ValueChanged<ImportMode> onChanged;

  const ImportModeSelector({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SegmentedButton<ImportMode>(
            segments: const [
              ButtonSegment(
                value: ImportMode.replace,
                icon: Icon(Icons.restart_alt, size: 18),
                label: Text('替换'),
              ),
              ButtonSegment(
                value: ImportMode.merge,
                icon: Icon(Icons.library_add_outlined, size: 18),
                label: Text('合并'),
              ),
            ],
            selected: {mode},
            showSelectedIcon: false,
            onSelectionChanged: (s) => onChanged(s.first),
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(horizontal: 12),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            mode == ImportMode.merge
                ? '合并模式：保留现有课表，追加所选课程。'
                : '替换模式：所选课程将替换当前学期的原有课表。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSecondaryContainer,
            ),
          ),
        ),
      ],
    );
  }
}

class _ImportConflictBanner extends StatelessWidget {
  final Set<String> names;
  final String reason;

  const _ImportConflictBanner({required this.names, required this.reason});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded,
              size: 18, color: theme.colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '时间冲突：${names.join('、')}（$reason）',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单条导入课程预览项（勾选 + 冲突标红）。
class _ImportCoursePreviewTile extends StatelessWidget {
  final ImportCourse course;
  final bool conflicted;
  final VoidCallback onTap;

  const _ImportCoursePreviewTile({
    required this.course,
    required this.conflicted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = course.selected;
    final borderColor = conflicted
        ? theme.colorScheme.error
        : selected
            ? theme.colorScheme.primary
            : Colors.transparent;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: (selected
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.surfaceContainerHighest)
              .withAlpha((0.3 * 255).round()),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle : Icons.radio_button_unchecked,
              size: 20,
              color: selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.outline,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(course.name,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        fontWeight: FontWeight.w600,
                      )),
                  const SizedBox(height: 2),
                  Text(
                    [
                      course.sectionLabel,
                      course.weekLabel,
                      if (course.location != null) course.location!,
                      if (course.teacher != null) course.teacher!,
                    ].join('  ·  '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
            if (conflicted)
              Icon(Icons.warning_amber_rounded,
                  size: 16, color: theme.colorScheme.error),
          ],
        ),
      ),
    );
  }
}
