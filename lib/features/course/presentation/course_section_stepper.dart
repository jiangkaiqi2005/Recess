import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/features/course/application/course_edit_session.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';

/// 节次双端步进器：起始节次与结束节次并排步进，并实时展示对应起止时刻。
class CourseSectionStepper extends ConsumerWidget {
  final CourseEditTarget target;
  const CourseSectionStepper({super.key, required this.target});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (startSection, endSection) = ref.watch(
      courseEditSessionProvider(target).select((async) {
        final draft = async.valueOrNull?.draft;
        return (draft?.startSection ?? 1, draft?.endSection ?? 2);
      }),
    );
    final sectionTimes = ref.watch(sectionTimesProvider);
    final maxSection = stepperMaxSection(
      sectionTimes: sectionTimes,
      draftEndSection: endSection,
    );

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final surfaceMuted = AppColors.surfaceMuted(theme.brightness);

    final startClock = sectionTimes[startSection]?.startTime ?? '';
    final endClock = sectionTimes[endSection]?.endTime ?? '';
    final session = ref.read(courseEditSessionProvider(target).notifier);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: surfaceMuted,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SectionStepperGroup(
              decKey: const Key('course-edit-start-dec'),
              incKey: const Key('course-edit-start-inc'),
              decTooltip: '起始节次减一',
              incTooltip: '起始节次加一',
              sectionLabel: '第 $startSection 节',
              timeLabel: startClock.isNotEmpty ? startClock : '起始',
              canDecrement: startSection > 1,
              canIncrement: startSection < maxSection,
              onDecrement: () {
                AppHaptics.tick();
                session.setStartSection(startSection - 1);
              },
              onIncrement: () {
                AppHaptics.tick();
                session.setStartSection(startSection + 1);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              '–',
              style: TextStyle(
                color: colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Expanded(
            child: _SectionStepperGroup(
              decKey: const Key('course-edit-end-dec'),
              incKey: const Key('course-edit-end-inc'),
              decTooltip: '结束节次减一',
              incTooltip: '结束节次加一',
              sectionLabel: '第 $endSection 节',
              timeLabel: endClock.isNotEmpty ? endClock : '结束',
              canDecrement: endSection > 1,
              canIncrement: endSection < maxSection,
              onDecrement: () {
                AppHaptics.tick();
                session.setEndSection(endSection - 1);
              },
              onIncrement: () {
                AppHaptics.tick();
                session.setEndSection(endSection + 1);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionStepperGroup extends StatelessWidget {
  final Key decKey;
  final Key incKey;
  final String decTooltip;
  final String incTooltip;
  final String sectionLabel;
  final String timeLabel;
  final bool canDecrement;
  final bool canIncrement;
  final VoidCallback onDecrement;
  final VoidCallback onIncrement;

  const _SectionStepperGroup({
    required this.decKey,
    required this.incKey,
    required this.decTooltip,
    required this.incTooltip,
    required this.sectionLabel,
    required this.timeLabel,
    required this.canDecrement,
    required this.canIncrement,
    required this.onDecrement,
    required this.onIncrement,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 5),
        child: Row(
          children: [
            _StepSquareButton(
              key: decKey,
              icon: Icons.remove,
              tooltip: decTooltip,
              enabled: canDecrement,
              onTap: onDecrement,
            ),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    sectionLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurface,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    timeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 10.5,
                      color: colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            _StepSquareButton(
              key: incKey,
              icon: Icons.add,
              tooltip: incTooltip,
              enabled: canIncrement,
              onTap: onIncrement,
            ),
          ],
        ),
      ),
    );
  }
}

class _StepSquareButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  const _StepSquareButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bg = AppColors.surfaceMuted(theme.brightness);

    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: tooltip,
        child: TactilePress(
          enabled: enabled,
          pressedScale: 0.90,
          child: Material(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? onTap : null,
              child: SizedBox.square(
                dimension: 28,
                child: Icon(
                  icon,
                  size: 16,
                  color: enabled
                      ? colorScheme.onSurface
                      : colorScheme.onSurfaceVariant.withAlpha(80),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
