import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';

/// 底部弹层封装：保留原生 [BottomSheet] 拖拽关闭、高度自适应与语义能力，
/// 打开与关闭保持静默且不使用逐帧 `BackdropFilter`。
Future<T?> showFluidModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool useSafeArea = true,
  bool? showDragHandle,
}) {
  final navigator = Navigator.of(context, rootNavigator: false);
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final reduceMotion = AppMotion.reduceMotion(context);

  final effectiveShape = RoundedRectangleBorder(
    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
    side: isDark
        ? BorderSide(
            color: Colors.white.withValues(alpha: 0.08),
            width: 0.8,
          )
        : BorderSide.none,
  );

  return navigator.push<T>(
    ModalBottomSheetRoute<T>(
      builder: builder,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      isDismissible: true,
      enableDrag: true,
      showDragHandle: showDragHandle ?? theme.bottomSheetTheme.showDragHandle,
      shape: effectiveShape,
      barrierLabel: MaterialLocalizations.of(context).scrimLabel,
      modalBarrierColor: backdropScrimColor(theme.brightness),
      sheetAnimationStyle: reduceMotion
          ? AnimationStyle.noAnimation
          : const AnimationStyle(
              duration: AppMotion.sheetEnterDuration,
              reverseDuration: AppMotion.sheetExitDuration,
            ),
    ),
  );
}
