import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/features/course/application/course_edit_session.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';

/// 8 色点 + 右侧当前色名（紧邻大号无框课程名下方）。
class CourseColorSelector extends ConsumerWidget {
  final CourseEditTarget target;
  const CourseColorSelector({super.key, required this.target});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorValue = ref.watch(
      courseEditSessionProvider(target).select(
        (async) =>
            async.valueOrNull?.draft.colorValue ??
            AppConstants.defaultCourseColor,
      ),
    );
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final palette = AppConstants.courseSwatchPalette(paletteStyle);
    final names = coursePaletteNamesFor(paletteStyle);
    final displayColor =
        AppConstants.courseDisplayColor(colorValue, style: paletteStyle);

    return Row(
      children: [
        for (var i = 0; i < palette.length; i++) ...[
          if (i > 0) const SizedBox(width: 7),
          _ColorSwatch(
            paletteColor: palette[i],
            paletteStyle: paletteStyle,
            label: names[i],
            selected: displayColor == palette[i],
            isDark: isDark,
            borderColor: theme.colorScheme.onSurface,
            onTap: () {
              AppHaptics.tick();
              if (displayColor != palette[i]) {
                ref
                    .read(courseEditSessionProvider(target).notifier)
                    .setColor(palette[i]);
              }
            },
          ),
        ],
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              courseColorName(colorValue, style: paletteStyle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  final int paletteColor;
  final CoursePaletteStyle paletteStyle;
  final String label;
  final bool selected;
  final bool isDark;
  final Color borderColor;
  final VoidCallback onTap;

  const _ColorSwatch({
    required this.paletteColor,
    required this.paletteStyle,
    required this.label,
    required this.selected,
    required this.isDark,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: TactilePress(
        pressedScale: 0.88,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SpringValueBuilder(
            target: selected ? 1.12 : 1.0,
            spring: AppMotion.pop,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: Color(
                  AppConstants.courseDisplayColor(
                    paletteColor,
                    dark: isDark,
                    style: paletteStyle,
                  ),
                ),
                shape: BoxShape.circle,
                border: selected
                    ? Border.all(color: borderColor, width: 2)
                    : null,
              ),
              child: selected
                  ? const Icon(Icons.check, color: Colors.white, size: 15)
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
