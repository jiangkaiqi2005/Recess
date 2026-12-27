import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/page_morph.dart';

/// 课程详情目标矩形计算结果（纯数据）。
class CourseDetailTargetLayout {
  final Rect targetRect;
  final double targetWidth;
  final double maxAllowedHeight;

  const CourseDetailTargetLayout({
    required this.targetRect,
    required this.targetWidth,
    required this.maxAllowedHeight,
  });
}

/// 计算课程详情卡的目标宽度、高度上限与最终目标矩形（纯函数）。
///
/// 对应规格 §4.4：
/// - 宽度 `屏宽 - 40`（窄屏下保底不溢出）；
/// - 高度随内容自适应，最高 `70%` 屏高（且不超过安全区可用高度）；
/// - 垂直方向以来源卡片中心为准，夹在安全区内原地长大，无来源时居中显示。
CourseDetailTargetLayout computeCourseDetailTargetRect({
  required Rect? originRect,
  required Size screenSize,
  required EdgeInsets safePadding,
  required double contentHeight,
  double horizontalInset = 20.0,
  double verticalMargin = 16.0,
  double maxHeightFraction = 0.70,
}) {
  final targetWidth = (screenSize.width - horizontalInset * 2)
      .clamp(math.min(240.0, screenSize.width - 16.0), screenSize.width - 16.0)
      .toDouble();
  final minTop = safePadding.top + verticalMargin;
  final maxBottom = math.max(
    minTop + 120.0,
    screenSize.height - safePadding.bottom - verticalMargin,
  );
  final safeAvailableHeight = math.max(120.0, maxBottom - minTop);
  final maxAllowedHeight = math.min(
    screenSize.height * maxHeightFraction,
    safeAvailableHeight,
  );

  final clampedHeight = contentHeight
      .clamp(
        math.min(120.0, maxAllowedHeight),
        maxAllowedHeight,
      )
      .toDouble();
  final minCy = minTop + clampedHeight / 2;
  final maxCy = maxBottom - clampedHeight / 2;
  final anchorCy = originRect?.center.dy ?? (minTop + maxBottom) / 2;
  final cy = minCy <= maxCy
      ? anchorCy.clamp(minCy, maxCy).toDouble()
      : (minTop + maxBottom) / 2;

  return CourseDetailTargetLayout(
    targetRect: Rect.fromCenter(
      center: Offset(screenSize.width / 2, cy),
      width: targetWidth,
      height: clampedHeight,
    ),
    targetWidth: targetWidth,
    maxAllowedHeight: maxAllowedHeight,
  );
}

/// 课程详情变形单帧视觉参数（纯数据，支持值相等判断供 RenderObject 避免冗余重绘）。
class CourseDetailMorphVisuals {
  final double radius;
  final double panelProgress;
  final double blurOpacity;
  final double scrimProgress;
  final double narrowTextOpacity;
  final double detailContentOpacity;
  final double footerButtonsOpacity;
  final double shadowProgress;
  final double overallOpacity;
  final double fallbackScale;

  const CourseDetailMorphVisuals({
    required this.radius,
    required this.panelProgress,
    required this.blurOpacity,
    required this.scrimProgress,
    required this.narrowTextOpacity,
    required this.detailContentOpacity,
    required this.footerButtonsOpacity,
    required this.shadowProgress,
    required this.overallOpacity,
    required this.fallbackScale,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CourseDetailMorphVisuals &&
          radius == other.radius &&
          panelProgress == other.panelProgress &&
          blurOpacity == other.blurOpacity &&
          scrimProgress == other.scrimProgress &&
          narrowTextOpacity == other.narrowTextOpacity &&
          detailContentOpacity == other.detailContentOpacity &&
          footerButtonsOpacity == other.footerButtonsOpacity &&
          shadowProgress == other.shadowProgress &&
          overallOpacity == other.overallOpacity &&
          fallbackScale == other.fallbackScale;

  @override
  int get hashCode => Object.hash(
        radius,
        panelProgress,
        blurOpacity,
        scrimProgress,
        narrowTextOpacity,
        detailContentOpacity,
        footerButtonsOpacity,
        shadowProgress,
        overallOpacity,
        fallbackScale,
      );
}

/// 计算课程详情在归一化进度 [t]（0 = 原卡片/关闭，1 = 完整详情）下的各层视觉参数（纯函数）。
///
/// - [reduceMotion] 为 true（系统开启移除动画）：仅保留必要淡变，零缩放、零变形；
/// - [targetGone] 为 true（收起时来源卡片已不可见）：按 [closeFraction] 等比缩小到 0.92 并淡出；
/// - [hasOrigin] 为 false（搜索等无来源卡片）：0.96 -> 1 等比缩放加淡入；
/// - [hasOrigin] 为 true：按规格 §4.4 变形（圆角 6->24，白面 0.12–0.72 easeOut，
///   窄字 0–0.30 淡出，详情 0.25–0.70 淡入，底部按钮 0.76–1.0 淡入）。
CourseDetailMorphVisuals computeCourseDetailMorphVisuals({
  required double t,
  required bool hasOrigin,
  bool targetGone = false,
  double closeFraction = 1.0,
  bool reduceMotion = false,
  double originRadius = 6.0,
}) {
  final c = t.clamp(0.0, 1.0);
  if (reduceMotion) {
    return CourseDetailMorphVisuals(
      radius: 24.0,
      panelProgress: 1.0,
      blurOpacity: c,
      scrimProgress: c,
      narrowTextOpacity: 0.0,
      detailContentOpacity: 1.0,
      footerButtonsOpacity: 1.0,
      shadowProgress: c,
      overallOpacity: c,
      fallbackScale: 1.0,
    );
  }

  final blurOpacity = morphSegment(c, 0.0, 0.45);
  final scrimProgress = morphSegment(c, 0.0, 0.60);

  if (targetGone) {
    final f = closeFraction.clamp(0.0, 1.0);
    return CourseDetailMorphVisuals(
      radius: 24.0,
      panelProgress: 1.0,
      blurOpacity: blurOpacity,
      scrimProgress: scrimProgress,
      narrowTextOpacity: 0.0,
      detailContentOpacity: 1.0,
      footerButtonsOpacity: 1.0,
      shadowProgress: f,
      overallOpacity: f,
      fallbackScale: ui.lerpDouble(0.92, 1.0, f)!,
    );
  }

  if (!hasOrigin) {
    final eased = Curves.easeOutCubic.transform(c);
    return CourseDetailMorphVisuals(
      radius: 24.0,
      panelProgress: 1.0,
      blurOpacity: blurOpacity,
      scrimProgress: scrimProgress,
      narrowTextOpacity: 0.0,
      detailContentOpacity: 1.0,
      footerButtonsOpacity: 1.0,
      shadowProgress: c,
      overallOpacity: eased,
      fallbackScale: ui.lerpDouble(0.96, 1.0, eased)!,
    );
  }

  return CourseDetailMorphVisuals(
    radius: ui.lerpDouble(originRadius, 24.0, c)!,
    panelProgress: Curves.easeOut.transform(morphSegment(c, 0.12, 0.72)),
    blurOpacity: blurOpacity,
    scrimProgress: scrimProgress,
    narrowTextOpacity: 1.0 - morphSegment(c, 0.0, 0.30),
    detailContentOpacity: morphSegment(c, 0.25, 0.70),
    footerButtonsOpacity: morphSegment(c, 0.76, 1.0),
    shadowProgress: c,
    overallOpacity: 1.0,
    fallbackScale: 1.0,
  );
}

/// 详情卡片垂直拖动的位移与微缩结果（纯数据）。
class DetailDragTransform {
  final double offsetY;
  final double scale;

  const DetailDragTransform({
    required this.offsetY,
    required this.scale,
  });
}

/// 计算详情卡片纵向拖动时的 1:1 向下跟手微缩 / 向上橡皮筋阻力（纯函数）。
DetailDragTransform computeDetailDragTransform({
  required double rawDragY,
  required double screenHeight,
  double maxUpwardRubberBand = 44.0,
}) {
  if (rawDragY >= 0.0) {
    final safeHeight = math.max(1.0, screenHeight);
    final shrink = ((rawDragY / safeHeight) * 0.14).clamp(0.0, 0.10);
    return DetailDragTransform(
      offsetY: rawDragY,
      scale: 1.0 - shrink,
    );
  }
  final resisted = -maxUpwardRubberBand * (1.0 - math.exp(rawDragY / 110.0));
  return DetailDragTransform(
    offsetY: resisted,
    scale: 1.0,
  );
}

/// 根据松手时的下拉位移与垂直速度投影，判断是否收回卡片（纯函数）。
bool shouldDismissDetailDrag({
  required double offsetY,
  required double velocityY,
}) {
  if (offsetY <= 0.0) return false;
  final projected = offsetY + math.max(0.0, velocityY) * 0.14;
  return projected >= 110.0 || velocityY >= 720.0;
}
