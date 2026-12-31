import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/features/course/application/course_form_provider.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/domain/course_clock.dart';
import 'package:recess/features/course/presentation/course_platform_display.dart';
import 'package:recess/features/schedule/domain/course_detail_motion.dart';
import 'package:recess/features/schedule/presentation/schedule_anchor_registry.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';

/// 弹出课程详情（网格卡片原地变形长大；搜索/无来源场景使用 0.96 -> 1 整体等比缩放淡入）。
///
/// [onJumpToWeek] 非空时额外显示「跳到本周」按钮（搜索场景跳转到该课所在周）。
Future<void> showCourseDetailSheet(
  BuildContext context,
  Course course,
  Map<int, SectionTime> sectionTimes, {
  VoidCallback? onJumpToWeek,
  Rect? originRect,
  double originRadius = 6.0,
  Widget? originPreview,
  Rect? Function()? resolveReturnRect,
  PageMorphAnchor? Function()? resolvePageReturnAnchor,
  StaticBlurSnapshotController? blurController,
  VoidCallback? onClosed,
}) {
  return _showCourseDetailOverlay(
    context,
    course,
    time: '周${AppConstants.weekdayLabels[course.dayOfWeek - 1]} '
        '第${course.startSection}-${course.endSection}节'
        '${_formatCourseTime(course, sectionTimes)}',
    onJumpToWeek: onJumpToWeek,
    originRect: originRect,
    originRadius: originRadius,
    originPreview: originPreview,
    resolveReturnRect: resolveReturnRect,
    resolvePageReturnAnchor: resolvePageReturnAnchor,
    blurController: blurController,
    onClosed: onClosed,
  );
}

/// 弹出整周课详情（全天行色条原地变形长大，保留编辑和删除操作）。
Future<void> showFullWeekCourseDetailSheet(
  BuildContext context,
  FullWeekCourse course, {
  Rect? originRect,
  Rect? Function()? resolveReturnRect,
  PageMorphAnchor? Function()? resolvePageReturnAnchor,
  StaticBlurSnapshotController? blurController,
  VoidCallback? onClosed,
}) {
  return _showCourseDetailOverlay(
    context,
    course,
    time: '整周，教务系统没有给出具体星期和节次',
    originRect: originRect,
    resolveReturnRect: resolveReturnRect,
    resolvePageReturnAnchor: resolvePageReturnAnchor,
    blurController: blurController,
    onClosed: onClosed,
  );
}

Future<void> _showCourseDetailOverlay(
  BuildContext context,
  SemesterCourse course, {
  required String time,
  VoidCallback? onJumpToWeek,
  Rect? originRect,
  double originRadius = 6.0,
  Widget? originPreview,
  Rect? Function()? resolveReturnRect,
  PageMorphAnchor? Function()? resolvePageReturnAnchor,
  StaticBlurSnapshotController? blurController,
  VoidCallback? onClosed,
}) async {
  final blur =
      blurController ?? StaticBlurBackdropHost.captureController(context);
  final anchorRegistry = ScheduleAnchorScope.maybeOf(context);
  final navigator = Navigator.of(context, rootNavigator: false);
  final router = GoRouter.maybeOf(context);

  final route = _CourseDetailRoute(
    course: course,
    timeText: time,
    onJumpToWeek: onJumpToWeek,
    originRect: originRect,
    originRadius: originRadius,
    originPreview: originPreview,
    resolveReturnRect: resolveReturnRect,
    resolvePageReturnAnchor: resolvePageReturnAnchor ??
        () => course is FullWeekCourse
            ? anchorRegistry?.resolveFullWeekCourse(course.id)
            : anchorRegistry?.resolveCourse(course.id),
    blurController: blur,
    router: router,
    onClosed: onClosed,
  );

  await navigator.push(route);
}

/// 记录当前帧详情卡片的精确未缩放布局矩形、整体视觉缩放倍率与真实头尾高度，
/// 供手势命中、下拉无缝收起、中途打断反向与详情→编辑页生长衔接读取。
class _DetailLiveGeometry {
  Rect? layoutRect;
  Rect? visualRect;
  double visualScale = 1.0;
  double currentRadius = 24.0;
  double bandHeight = 86.0;
  double footerHeight = 72.0;
}

/// 关闭阶段快照：一次性透传给 [_CourseDetailCardBox]，消除离散字段重复传递。
class _DetailCloseSession {
  final double startProgress;
  final Rect? startLayoutRect;
  final double startScale;
  final Rect? targetRect;
  final bool targetGone;

  const _DetailCloseSession({
    required this.startProgress,
    required this.startLayoutRect,
    required this.startScale,
    required this.targetRect,
    required this.targetGone,
  });
}

/// 课程卡片长成详情的透明弹出路由：
/// - 走真实弹簧（打开 `settle`、收起 `exit`），随时打断反向零跳变；
/// - 监听 `AnimationStatus.dismissed` 在收起完成当帧即恢复底层原位卡片（零 1 帧闪烁）；
/// - 使用 `PopupRoute` 天然承接系统返回键、确认删除对话框层级与焦点管理，
///   不向底栏/顶栏写入 `LocalHistoryEntry`，确保 `AppBar` 标题零位移；
/// - 点击「编辑课程」/「复制课程」时支持瞬时无动画摘除并无缝交棒给 `MorphPageRoute`。
class _CourseDetailRoute extends PopupRoute<void> {
  final SemesterCourse course;
  final String timeText;
  final VoidCallback? onJumpToWeek;
  final Rect? originRect;
  final double originRadius;
  final Widget? originPreview;
  final Rect? Function()? resolveReturnRect;
  final PageMorphAnchor? Function() resolvePageReturnAnchor;
  final StaticBlurSnapshotController? blurController;
  final GoRouter? router;
  final VoidCallback? onClosed;

  final _DetailLiveGeometry _liveGeometry = _DetailLiveGeometry();
  _DetailCloseSession? _closeSession;
  bool _skipExitAnimation = false;
  bool _forceTargetGone = false;
  double? _pendingDragCloseVelocity;
  Rect? _pendingDragCloseLayoutRect;
  double? _pendingDragCloseScale;
  bool _closedNotified = false;

  _CourseDetailRoute({
    required this.course,
    required this.timeText,
    required this.onJumpToWeek,
    required this.originRect,
    required this.originRadius,
    required this.originPreview,
    required this.resolveReturnRect,
    required this.resolvePageReturnAnchor,
    required this.blurController,
    required this.router,
    required this.onClosed,
  });

  bool get _reduceMotion {
    final ctx = navigator?.context;
    return ctx != null && (MediaQuery.maybeDisableAnimationsOf(ctx) ?? false);
  }

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => '关闭课程详情';

  @override
  Duration get transitionDuration => _reduceMotion
      ? const Duration(milliseconds: 120)
      : const Duration(milliseconds: 360);

  @override
  Duration get reverseTransitionDuration => _reduceMotion
      ? const Duration(milliseconds: 120)
      : const Duration(milliseconds: 200);

  @override
  void install() {
    super.install();
    animation?.addStatusListener(_handleAnimationStatus);
  }

  void _handleAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !isActive) {
      // 在收起完成的同一帧立刻恢复原位卡片，消除等到 dispose 才恢复造成的 1 帧空白闪烁。
      _notifyClosedOnce();
    }
  }

  /// 供「编辑课程」/「复制课程」使用：立刻摘除详情层，避免回缩动画与编辑页生长重叠闪烁。
  void dismissImmediately() {
    if (!isCurrent) return;
    _skipExitAnimation = true;
    _notifyClosedOnce();
    navigator?.pop();
  }

  /// 供整周课删除成功后使用：显式标记原色条已删除，原位 0.92 缩小淡出而不飞向旧坐标。
  void dismissAsTargetGone() {
    if (!isCurrent) return;
    _forceTargetGone = true;
    navigator?.pop();
  }

  /// 供下拉关闭手势使用：锁定当前拖曳+微缩后的精确状态并带入手指速度收回或原地淡出。
  void dismissFromDrag({
    required Rect layoutRect,
    required double scale,
    required double normalizedVelocity,
  }) {
    if (!isCurrent) return;
    _pendingDragCloseLayoutRect = layoutRect;
    _pendingDragCloseScale = scale;
    _pendingDragCloseVelocity = normalizedVelocity;
    navigator?.pop();
  }

  void _notifyClosedOnce() {
    if (_closedNotified) return;
    _closedNotified = true;
    onClosed?.call();
  }

  @override
  bool didPop(void result) {
    if (_skipExitAnimation) {
      controller?.stop();
      controller?.value = 0.0;
    }
    return super.didPop(result);
  }

  @override
  Simulation? createSimulation({required bool forward}) {
    if (_reduceMotion) {
      if (!forward && _pendingDragCloseLayoutRect != null) {
        _closeSession = _DetailCloseSession(
          startProgress: controller!.value > 0.001 ? controller!.value : 1.0,
          startLayoutRect: _pendingDragCloseLayoutRect,
          startScale: 1.0,
          targetRect: null,
          targetGone: _forceTargetGone,
        );
        _pendingDragCloseLayoutRect = null;
        _pendingDragCloseScale = null;
        _pendingDragCloseVelocity = null;
      }
      return null;
    }
    final ctrl = controller!;
    if (forward) {
      _closeSession = null;
      return SpringSimulation(
        AppMotion.settle,
        ctrl.value,
        1.0,
        ctrl.velocity,
        snapToEnd: true,
        tolerance: AppMotion.normalizedTolerance,
      );
    }

    if (_skipExitAnimation) {
      return null;
    }

    final dragLayoutRect = _pendingDragCloseLayoutRect;
    final dragScale = _pendingDragCloseScale;
    final dragVelocity = _pendingDragCloseVelocity;
    _pendingDragCloseLayoutRect = null;
    _pendingDragCloseScale = null;
    _pendingDragCloseVelocity = null;

    final startProgress = ctrl.value;
    final startLayoutRect = dragLayoutRect ?? _liveGeometry.layoutRect;
    final startScale = dragScale ?? _liveGeometry.visualScale;
    final Rect? resolvedTarget;
    final bool targetGone;
    if (_forceTargetGone) {
      resolvedTarget = null;
      targetGone = true;
    } else if (originRect != null) {
      resolvedTarget =
          resolveReturnRect != null ? resolveReturnRect!() : originRect;
      targetGone = resolvedTarget == null || resolvedTarget.isEmpty;
    } else {
      resolvedTarget = null;
      targetGone = false;
    }

    _closeSession = _DetailCloseSession(
      startProgress: startProgress > 0.001 ? startProgress : 1.0,
      startLayoutRect: startLayoutRect,
      startScale: startScale,
      targetRect: resolvedTarget,
      targetGone: targetGone,
    );

    final velocity = dragVelocity ?? ctrl.velocity;
    return SpringSimulation(
      AppMotion.exit,
      ctrl.value,
      0.0,
      velocity,
      snapToEnd: true,
      // 详情变形收起距离大，采用精细容差避免末帧跳吸。
      tolerance: AppMotion.normalizedTolerance,
    );
  }

  @override
  void dispose() {
    animation?.removeStatusListener(_handleAnimationStatus);
    blurController?.dispose();
    _notifyClosedOnce();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _CourseDetailOverlay(
      route: this,
      animation: animation,
    );
  }
}

class _CourseDetailOverlay extends ConsumerStatefulWidget {
  final _CourseDetailRoute route;
  final Animation<double> animation;

  const _CourseDetailOverlay({
    required this.route,
    required this.animation,
  });

  @override
  ConsumerState<_CourseDetailOverlay> createState() =>
      _CourseDetailOverlayState();
}

class _CourseDetailOverlayState extends ConsumerState<_CourseDetailOverlay>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  late final AnimationController _dragController = AnimationController.unbounded(
    vsync: this,
    value: 0.0,
  );

  int? _activePointer;
  Offset? _pointerDownPos;
  double _rawDragY = 0.0;
  bool _draggingCard = false;
  bool _dragStartedInScrollBody = false;
  bool _actionInFlight = false;
  VelocityTracker? _velocityTracker;

  @override
  void dispose() {
    _scrollController.dispose();
    _dragController.dispose();
    super.dispose();
  }

  void _setDraggingCard(bool value) {
    if (!mounted || _draggingCard == value) return;
    setState(() => _draggingCard = value);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!mounted || _activePointer != null) return;
    if (!widget.route.isCurrent ||
        widget.animation.status == AnimationStatus.reverse) {
      return;
    }

    final cardRect = widget.route._liveGeometry.visualRect;
    if (cardRect == null || !cardRect.contains(event.position)) return;

    _activePointer = event.pointer;
    _pointerDownPos = event.position;
    _velocityTracker = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
    _setDraggingCard(false);

    final live = widget.route._liveGeometry;
    final scaledBand = live.bandHeight * live.visualScale;
    final scaledFooter = live.footerHeight * live.visualScale;
    final bandBottom = cardRect.top + scaledBand;
    final footerTop = cardRect.bottom - scaledFooter;
    _dragStartedInScrollBody =
        event.position.dy > bandBottom && event.position.dy < footerTop;

    if (_dragController.isAnimating) {
      _dragController.stop();
    }
    _rawDragY = _dragController.value;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!mounted || event.pointer != _activePointer) return;
    if (widget.animation.status == AnimationStatus.reverse) return;
    _velocityTracker?.addPosition(event.timeStamp, event.position);

    final start = _pointerDownPos;
    if (start == null) return;
    final totalDelta = event.position - start;

    if (!_draggingCard) {
      if (totalDelta.dy.abs() < kTouchSlop ||
          totalDelta.dy.abs() < totalDelta.dx.abs() * 1.15) {
        return;
      }
      final canScrollBody = _dragStartedInScrollBody &&
          _scrollController.hasClients &&
          _scrollController.position.maxScrollExtent > 0.5;
      final atTop = !_scrollController.hasClients ||
          _scrollController.offset <= 0.5;

      if (totalDelta.dy > 0) {
        if (!canScrollBody || atTop) {
          _setDraggingCard(true);
          _rawDragY = _dragController.value;
        }
      } else {
        // 向上拖动：无内部滚动余量或从顶部色带/底栏区起拖时触发橡皮筋阻力。
        if (!canScrollBody) {
          _setDraggingCard(true);
          _rawDragY = _dragController.value;
        }
      }
    }

    if (_draggingCard) {
      _rawDragY += event.delta.dy;
      if (_dragStartedInScrollBody &&
          _rawDragY < 0 &&
          _scrollController.hasClients &&
          _scrollController.position.maxScrollExtent > 0.5) {
        // 有内部滚动且向上推回 0 处时停止下拉跟手，交还正常滚动。
        _rawDragY = 0.0;
        _dragController.value = 0.0;
        _setDraggingCard(false);
        return;
      }
      if (_scrollController.hasClients && _scrollController.offset > 0.0) {
        _scrollController.jumpTo(0.0);
      }
      _dragController.value = _rawDragY;
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    if (!mounted || event.pointer != _activePointer) return;
    final wasDragging = _draggingCard;
    final velocityY = event is PointerUpEvent
        ? (_velocityTracker?.getVelocity().pixelsPerSecond.dy ?? 0.0)
        : 0.0;

    _activePointer = null;
    _pointerDownPos = null;
    _velocityTracker = null;
    _setDraggingCard(false);

    // 退场动画已开始时仅清理指针状态，不再干涉退场或触发二次 pop。
    if (widget.animation.status == AnimationStatus.reverse) {
      return;
    }

    if (!wasDragging) {
      // 回弹途中被轻点中断过 _dragController：松手必须补发弹回，防止永久卡在半空偏移。
      if (_dragController.value.abs() > 0.5) {
        AppMotion.animateSpring(
          _dragController,
          spring: AppMotion.pop,
          to: 0.0,
          velocity: 0.0,
          reduceMotion: AppMotion.reduceMotion(context),
          tolerance: const Tolerance(distance: 0.5, velocity: 10.0),
        );
      }
      return;
    }

    final screenHeight = MediaQuery.sizeOf(context).height;
    final drag = computeDetailDragTransform(
      rawDragY: _dragController.value,
      screenHeight: screenHeight,
    );
    if (shouldDismissDetailDrag(
      offsetY: drag.offsetY,
      velocityY: velocityY,
    )) {
      final live = widget.route._liveGeometry;
      final currentLayoutRect = live.layoutRect;
      final currentVisualRect = live.visualRect;
      final originRect = widget.route.originRect;
      final distance = (currentVisualRect != null && originRect != null)
          ? math.max(
              120.0,
              (currentVisualRect.center - originRect.center).distance,
            )
          : math.max(240.0, screenHeight * 0.4);
      final normalizedVelocity =
          -(math.max(0.0, velocityY) / distance).clamp(0.0, 6.0);
      _dragController.stop();
      _dragController.value = 0.0;
      _rawDragY = 0.0;
      if (currentLayoutRect != null) {
        widget.route.dismissFromDrag(
          layoutRect: currentLayoutRect,
          scale: live.visualScale,
          normalizedVelocity: normalizedVelocity,
        );
      } else if (widget.route.isCurrent) {
        Navigator.of(context).maybePop();
      }
      return;
    }

    // 未达到收回阈值或向上橡皮筋松手：继承速度弹性弹回原位。
    AppMotion.animateSpring(
      _dragController,
      spring: AppMotion.pop,
      to: 0.0,
      velocity: velocityY,
      reduceMotion: AppMotion.reduceMotion(context),
      tolerance: const Tolerance(distance: 0.5, velocity: 10.0),
    );
  }

  void _dismissByTap() {
    if (!mounted || !widget.route.isCurrent || _actionInFlight) return;
    Navigator.of(context).maybePop();
  }

  void _handleJumpToWeek() {
    final jump = widget.route.onJumpToWeek;
    if (jump == null || !mounted || !widget.route.isCurrent || _actionInFlight) {
      return;
    }
    _actionInFlight = true;
    Navigator.of(context).pop();
    jump();
  }

  void _openEditRoute(BuildContext context, String editExtra) {
    if (!mounted || !widget.route.isCurrent || _actionInFlight) return;
    _actionInFlight = true;
    final theme = Theme.of(context);
    final course = widget.route.course;
    final color = Color(AppConstants.courseDisplayColor(
      course.colorValue,
      dark: theme.brightness == Brightness.dark,
      style: ref.read(coursePaletteStyleProvider),
    ));
    final currentRect = widget.route._liveGeometry.visualRect ??
        computeCourseDetailTargetRect(
          originRect: widget.route.originRect,
          screenSize: MediaQuery.sizeOf(context),
          safePadding: MediaQuery.paddingOf(context),
          contentHeight: 320.0,
        ).targetRect;
    final currentRadius = widget.route._liveGeometry.currentRadius;
    final bandHeight = widget.route._liveGeometry.bandHeight;
    final timeText = widget.route.timeText;
    final detailTokens = LiquidGlassSurface.resolveTokensOf(
      context,
      variant: LiquidGlassVariant.thickDetail,
    );
    final morphBg =
        detailTokens.mode == LiquidGlassRenderMode.accessibilitySolid
            ? detailTokens.morphAnchorColor
            : Color.alphaBlend(
                detailTokens.centerTint,
                theme.scaffoldBackgroundColor,
              );

    PageMorphCoordinator.stage(
      path: '/course/edit',
      spec: PageMorphSpec(
        origin: PageMorphAnchor(
          rect: currentRect,
          backgroundColor: morphBg,
          borderRadius: currentRadius,
          centerContent: false,
          contentBuilder: (_) => _DetailMorphHeaderPreview(
            name: course.name,
            timeText: timeText,
            color: color,
            bandHeight: bandHeight,
          ),
        ),
        resolveReturnTarget: widget.route.resolvePageReturnAnchor,
      ),
    );

    final router = widget.route.router ?? GoRouter.maybeOf(context);
    widget.route.dismissImmediately();
    router?.push('/course/edit', extra: editExtra);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final course = widget.route.course;
    final color = Color(AppConstants.courseDisplayColor(
      course.colorValue,
      dark: theme.brightness == Brightness.dark,
      style: paletteStyle,
    ));
    final media = MediaQuery.of(context);
    final reduceMotion = AppMotion.reduceMotion(context);
    final originRect = widget.route.originRect;
    final hasOrigin = originRect != null && !originRect.isEmpty;

    final headerWidget = _CourseDetailHeaderBand(
      name: course.name,
      timeText: widget.route.timeText,
      color: color,
    );

    final bodyWidget = SingleChildScrollView(
      controller: _scrollController,
      // 下拉接管卡片期间锁住内部滚动，避免与卡片拖曳同时竞争。
      physics: _draggingCard
          ? const NeverScrollableScrollPhysics()
          : const ClampingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (course.location?.isNotEmpty == true)
            _DetailRow(Icons.room_outlined, '教室', course.location!),
          if (course.teacher?.isNotEmpty == true)
            _DetailRow(Icons.person_outline, '教师', course.teacher!),
          _DetailRow(
            Icons.date_range_outlined,
            '周次',
            _formatWeeks(course.weeks),
          ),
          if (course is Course) _PlatformSection(course: course),
          if (course.notes?.isNotEmpty == true)
            _DetailRow(Icons.notes_outlined, '备注', course.notes!),
        ],
      ),
    );

    final footerWidget = _CourseDetailFooter(
      route: widget.route,
      course: course,
      onJumpToWeek:
          widget.route.onJumpToWeek == null ? null : _handleJumpToWeek,
      onEdit: () => _openEditRoute(
        context,
        course is FullWeekCourse
            ? fullWeekCourseEditExtra(course.id)
            : course.id,
      ),
      onCopy: () => _openEditRoute(context, 'copy:${course.id}'),
    );

    final Widget? narrowPreview = hasOrigin
        ? (widget.route.originPreview ??
            _OriginNarrowPreview(course: course, originHeight: originRect.height))
        : null;

    final mergedAnimation = Listenable.merge([
      widget.animation,
      _dragController,
    ]);

    return Material(
      type: MaterialType.transparency,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerEnd,
        onPointerCancel: _handlePointerEnd,
        child: AnimatedBuilder(
          animation: mergedAnimation,
          builder: (context, _) {
            final t = widget.animation.value;
            final isClosing =
                widget.animation.status == AnimationStatus.reverse;
            final closeSession = isClosing ? widget.route._closeSession : null;
            final targetGone = closeSession?.targetGone ?? false;
            final closeFraction = closeSession != null
                ? (t / closeSession.startProgress).clamp(0.0, 1.0)
                : 1.0;

            final visuals = computeCourseDetailMorphVisuals(
              t: t,
              hasOrigin: hasOrigin,
              targetGone: targetGone,
              closeFraction: closeFraction,
              reduceMotion: reduceMotion,
              originRadius: widget.route.originRadius,
            );
            final drag = computeDetailDragTransform(
              rawDragY: isClosing ? 0.0 : _dragController.value,
              screenHeight: media.size.height,
            );
            // 仅在卡片不处于整卡半透明层（overallOpacity < 1）且玻璃面板已开始升起时开启实时背景模糊，
            // 避开 OpacityLayer saveLayer 隔离 BackdropFilter。
            final glassBackdropActive =
                visuals.overallOpacity >= 0.999 && visuals.panelProgress > 0.01;

            return Stack(
              fit: StackFit.expand,
              children: [
                // 1. 静态模糊 + 压暗遮罩（浅色 17%，深色 40%，零 BackdropFilter）。
                StaticBlurBackdrop(
                  snapshotController: widget.route.blurController,
                  blurOpacity: visuals.blurOpacity,
                  scrimProgress: visuals.scrimProgress,
                ),
                // 2. 点击空白处收起（含语义无障碍关闭）。
                Positioned.fill(
                  child: Semantics(
                    button: true,
                    label: '关闭课程详情',
                    onTap: _dismissByTap,
                    child: GestureDetector(
                      key: const Key('course-detail-backdrop'),
                      behavior: HitTestBehavior.opaque,
                      onTap: _dismissByTap,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                // 3. 单遍测量、支持卡片变形与整体中心等比缩放的课程详情卡片 + 独立 ScaffoldMessenger。
                ScaffoldMessenger(
                  child: _CourseDetailPositioner(
                    child: _CourseDetailCardBox(
                      key: const Key('course-detail-card'),
                      screenSize: media.size,
                      safePadding: media.padding,
                      progress: t,
                      hasOrigin: hasOrigin,
                      reduceMotion: reduceMotion,
                      originRect: originRect,
                      closeSession: closeSession,
                      dragOffsetY: drag.offsetY,
                      dragScale: drag.scale,
                      visuals: visuals,
                      courseColor: color,
                      isDark: theme.brightness == Brightness.dark,
                      liveGeometry: widget.route._liveGeometry,
                      narrow: narrowPreview != null &&
                              visuals.narrowTextOpacity > 0.002
                          ? IgnorePointer(
                              child: ExcludeSemantics(
                                child: Opacity(
                                  opacity: visuals.narrowTextOpacity,
                                  child: narrowPreview,
                                ),
                              ),
                            )
                          : null,
                      glassPanel: IgnorePointer(
                        child: LiquidGlassSurface(
                          variant: LiquidGlassVariant.thickDetail,
                          borderRadius: BorderRadius.vertical(
                            bottom: Radius.circular(visuals.radius),
                          ),
                          showShadow: false,
                          showSpecularRim: true,
                          backdropEnabled: glassBackdropActive,
                          child: const SizedBox.expand(),
                        ),
                      ),
                      header: Opacity(
                        opacity: visuals.detailContentOpacity,
                        child: headerWidget,
                      ),
                      body: Opacity(
                        opacity: visuals.detailContentOpacity,
                        child: bodyWidget,
                      ),
                      footer: IgnorePointer(
                        // 与淡入起点对齐：按钮一旦可见即可点，避免透明度 0.5 前吞掉点击。
                        ignoring: visuals.footerButtonsOpacity <= 0.0,
                        child: Opacity(
                          opacity: visuals.footerButtonsOpacity,
                          child: footerWidget,
                        ),
                      ),
                      snackOverlay: course is Course
                          ? const IgnorePointer(
                              child: Scaffold(
                                backgroundColor: Colors.transparent,
                                body: SizedBox.shrink(),
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CourseDetailHeaderBand extends StatelessWidget {
  final String name;
  final String timeText;
  final Color color;

  const _CourseDetailHeaderBand({
    required this.name,
    required this.timeText,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('course-detail-color-band'),
      constraints: const BoxConstraints(minHeight: 84),
      decoration: BoxDecoration(color: color),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      alignment: Alignment.centerLeft,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 20,
              height: 1.2,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            timeText,
            style: const TextStyle(
              fontSize: 13,
              height: 1.25,
              color: Color(0xE6FFFFFF),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailMorphHeaderPreview extends StatelessWidget {
  final String name;
  final String timeText;
  final Color color;
  final double bandHeight;

  const _DetailMorphHeaderPreview({
    required this.name,
    required this.timeText,
    required this.color,
    required this.bandHeight,
  });

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: double.infinity,
        height: bandHeight,
        child: _CourseDetailHeaderBand(
          name: name,
          timeText: timeText,
          color: color,
        ),
      ),
    );
  }
}

class _OriginNarrowPreview extends StatelessWidget {
  final SemesterCourse course;
  final double originHeight;

  const _OriginNarrowPreview({
    required this.course,
    required this.originHeight,
  });

  @override
  Widget build(BuildContext context) {
    if (course is FullWeekCourse) {
      return FullWeekBarContent(course: course as FullWeekCourse);
    }
    return CourseCardNarrowContent(
      course: course as Course,
      cardHeight: originHeight,
      style: CourseCardStyle.of(context),
    );
  }
}

class _CourseDetailFooter extends StatelessWidget {
  final _CourseDetailRoute route;
  final SemesterCourse course;
  final VoidCallback? onJumpToWeek;
  final VoidCallback onEdit;
  final VoidCallback onCopy;

  const _CourseDetailFooter({
    required this.route,
    required this.course,
    required this.onJumpToWeek,
    required this.onEdit,
    required this.onCopy,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final glassMode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: LiquidGlassVariant.thickDetail,
    );
    final isGlass = glassMode != LiquidGlassRenderMode.accessibilitySolid;
    final isDark = theme.brightness == Brightness.dark;
    final dividerColor = isGlass
        ? (isDark
            ? Colors.white.withValues(alpha: 0.10)
            : const Color(0xFF0F172A).withValues(alpha: 0.08))
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.65);
    final pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(23),
    );
    final outlinedStyle = OutlinedButton.styleFrom(
      shape: pillShape,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      backgroundColor: isGlass
          ? (isDark
              ? Colors.white.withValues(alpha: 0.06)
              : Colors.white.withValues(alpha: 0.50))
          : null,
      side: isGlass
          ? BorderSide(
              color: isDark
                  ? Colors.white.withValues(alpha: 0.22)
                  : theme.colorScheme.outline.withValues(alpha: 0.45),
            )
          : null,
    );
    return DecoratedBox(
      key: const Key('course-detail-footer'),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: dividerColor, width: 0.75),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onJumpToWeek != null) ...[
              SizedBox(
                width: double.infinity,
                child: TactilePress(
                  pressedScale: 0.97,
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(shape: pillShape),
                    onPressed: onJumpToWeek,
                    icon: const Icon(Icons.today_outlined, size: 18),
                    label: const Text('跳到本周'),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: TactilePress(
                    pressedScale: 0.97,
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        shape: pillShape,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                      ),
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('编辑课程', maxLines: 1, softWrap: false),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: course is FullWeekCourse
                      ? _DeleteFullWeekButton(
                          route: route,
                          course: course as FullWeekCourse,
                          style: outlinedStyle,
                        )
                      : TactilePress(
                          pressedScale: 0.97,
                          child: OutlinedButton.icon(
                            style: outlinedStyle,
                            onPressed: onCopy,
                            icon: const Icon(Icons.copy_outlined, size: 18),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('复制课程', maxLines: 1, softWrap: false),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DeleteFullWeekButton extends ConsumerStatefulWidget {
  final _CourseDetailRoute route;
  final FullWeekCourse course;
  final ButtonStyle style;

  const _DeleteFullWeekButton({
    required this.route,
    required this.course,
    required this.style,
  });

  @override
  ConsumerState<_DeleteFullWeekButton> createState() =>
      _DeleteFullWeekButtonState();
}

class _DeleteFullWeekButtonState extends ConsumerState<_DeleteFullWeekButton> {
  bool _deleting = false;

  Future<void> _handleDelete() async {
    if (_deleting || !widget.route.isCurrent) return;
    _deleting = true;
    try {
      final confirmed = await confirmAction(
        context,
        title: '删除整周课',
        message: '确定删除“${widget.course.name}”吗？',
        confirmLabel: '删除',
      );
      if (!confirmed || !mounted || !widget.route.isCurrent) return;
      await ref.read(fullWeekCourseRepositoryProvider).delete(widget.course.id);
      AppHaptics.success();
      if (!mounted || !widget.route.isCurrent) return;
      // 原色条刚被删除、底层流尚未必完成重建：显式标记目标失效，走 0.92 原位缩小淡出。
      widget.route.dismissAsTargetGone();
    } catch (e) {
      AppHaptics.error();
      if (mounted) {
        showMessage(context, '删除失败：$e');
      }
    } finally {
      _deleting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return TactilePress(
      pressedScale: 0.97,
      child: OutlinedButton.icon(
        style: widget.style,
        onPressed: _handleDelete,
        icon: const Icon(Icons.delete_outline, size: 18),
        label: const FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('删除', maxLines: 1, softWrap: false),
        ),
      ),
    );
  }
}

enum _DetailCardSlot { narrow, glassPanel, header, body, footer, snackOverlay }

/// 把 [_CourseDetailCardBox] 按其自算出的布局矩形放到屏幕对应位置，
/// 并在整体缩放阶段（下拉微缩、无来源 0.96->1、原卡消失 1->0.92）绕卡片中心做真正等比缩放，
/// 使内容永不右裁切、底栏永不压盖信息行，且 `tester.getRect` 自动反映视觉外框。
class _CourseDetailPositioner extends SingleChildRenderObjectWidget {
  const _CourseDetailPositioner({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCourseDetailPositioner();
}

class _RenderCourseDetailPositioner extends RenderShiftedBox {
  _RenderCourseDetailPositioner() : super(null);

  final LayerHandle<TransformLayer> _transformLayer =
      LayerHandle<TransformLayer>();

  @override
  void dispose() {
    _transformLayer.layer = null;
    super.dispose();
  }

  Matrix4 _centerScaleTransform(_RenderCourseDetailCardBox box) {
    final scale = box.visualScale;
    final offset = (box.parentData! as BoxParentData).offset;
    final cx = offset.dx + box.size.width / 2;
    final cy = offset.dy + box.size.height / 2;
    // 以卡片中心为原点等比缩放：translate(c) * scale(s) * translate(-c)。
    return Matrix4.translationValues(cx, cy, 0.0)
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1.0))
      ..multiply(Matrix4.translationValues(-cx, -cy, 0.0));
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final child = this.child;
    if (child == null) return;
    child.layout(
      BoxConstraints.loose(size),
      parentUsesSize: true,
    );
    final box = child as _RenderCourseDetailCardBox;
    (child.parentData! as BoxParentData).offset = box.layoutRect.topLeft;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      _transformLayer.layer = null;
      return;
    }
    final box = child as _RenderCourseDetailCardBox;
    if ((box.visualScale - 1.0).abs() < 0.0005) {
      _transformLayer.layer = null;
      super.paint(context, offset);
      return;
    }
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _centerScaleTransform(box),
      super.paint,
      oldLayer: _transformLayer.layer,
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final box = child as _RenderCourseDetailCardBox;
    if ((box.visualScale - 1.0).abs() >= 0.0005) {
      transform.multiply(_centerScaleTransform(box));
    }
    super.applyPaintTransform(child, transform);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    final box = child as _RenderCourseDetailCardBox;
    if ((box.visualScale - 1.0).abs() < 0.0005) {
      return hitTestChildren(result, position: position);
    }
    return result.addWithPaintTransform(
      transform: _centerScaleTransform(box),
      position: position,
      hitTest: (BoxHitTestResult result, Offset transformed) {
        return hitTestChildren(result, position: transformed);
      },
    );
  }
}

class _CourseDetailCardBox
    extends SlottedMultiChildRenderObjectWidget<_DetailCardSlot, RenderBox> {
  final Size screenSize;
  final EdgeInsets safePadding;
  final double progress;
  final bool hasOrigin;
  final bool reduceMotion;
  final Rect? originRect;
  final _DetailCloseSession? closeSession;
  final double dragOffsetY;
  final double dragScale;
  final CourseDetailMorphVisuals visuals;
  final Color courseColor;
  final bool isDark;
  final _DetailLiveGeometry liveGeometry;
  final Widget? narrow;
  final Widget glassPanel;
  final Widget header;
  final Widget body;
  final Widget footer;
  final Widget? snackOverlay;

  const _CourseDetailCardBox({
    super.key,
    required this.screenSize,
    required this.safePadding,
    required this.progress,
    required this.hasOrigin,
    required this.reduceMotion,
    required this.originRect,
    required this.closeSession,
    required this.dragOffsetY,
    required this.dragScale,
    required this.visuals,
    required this.courseColor,
    required this.isDark,
    required this.liveGeometry,
    required this.narrow,
    required this.glassPanel,
    required this.header,
    required this.body,
    required this.footer,
    required this.snackOverlay,
  });

  @override
  Iterable<_DetailCardSlot> get slots => _DetailCardSlot.values;

  @override
  Widget? childForSlot(_DetailCardSlot slot) => switch (slot) {
        _DetailCardSlot.narrow => narrow,
        _DetailCardSlot.glassPanel => glassPanel,
        _DetailCardSlot.header => header,
        _DetailCardSlot.body => body,
        _DetailCardSlot.footer => footer,
        _DetailCardSlot.snackOverlay => snackOverlay,
      };

  @override
  _RenderCourseDetailCardBox createRenderObject(BuildContext context) {
    return _RenderCourseDetailCardBox(
      screenSize: screenSize,
      safePadding: safePadding,
      progress: progress,
      hasOrigin: hasOrigin,
      reduceMotion: reduceMotion,
      originRect: originRect,
      closeSession: closeSession,
      dragOffsetY: dragOffsetY,
      dragScale: dragScale,
      visuals: visuals,
      courseColor: courseColor,
      isDark: isDark,
      liveGeometry: liveGeometry,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCourseDetailCardBox renderObject,
  ) {
    renderObject
      ..screenSize = screenSize
      ..safePadding = safePadding
      ..progress = progress
      ..hasOrigin = hasOrigin
      ..reduceMotion = reduceMotion
      ..originRect = originRect
      ..closeSession = closeSession
      ..dragOffsetY = dragOffsetY
      ..dragScale = dragScale
      ..visuals = visuals
      ..courseColor = courseColor
      ..isDark = isDark
      ..liveGeometry = liveGeometry;
  }
}

class _RenderCourseDetailCardBox extends RenderBox
    with SlottedContainerRenderObjectMixin<_DetailCardSlot, RenderBox> {
  _RenderCourseDetailCardBox({
    required Size screenSize,
    required EdgeInsets safePadding,
    required double progress,
    required bool hasOrigin,
    required bool reduceMotion,
    required Rect? originRect,
    required _DetailCloseSession? closeSession,
    required double dragOffsetY,
    required double dragScale,
    required CourseDetailMorphVisuals visuals,
    required Color courseColor,
    required bool isDark,
    required _DetailLiveGeometry liveGeometry,
  })  : _screenSize = screenSize,
        _safePadding = safePadding,
        _progress = progress,
        _hasOrigin = hasOrigin,
        _reduceMotion = reduceMotion,
        _originRect = originRect,
        _closeSession = closeSession,
        _dragOffsetY = dragOffsetY,
        _dragScale = dragScale,
        _visuals = visuals,
        _courseColor = courseColor,
        _isDark = isDark,
        _liveGeometry = liveGeometry;

  Size _screenSize;
  EdgeInsets _safePadding;
  double _progress;
  bool _hasOrigin;
  bool _reduceMotion;
  Rect? _originRect;
  _DetailCloseSession? _closeSession;
  double _dragOffsetY;
  double _dragScale;
  CourseDetailMorphVisuals _visuals;
  Color _courseColor;
  bool _isDark;
  _DetailLiveGeometry _liveGeometry;

  set screenSize(Size v) {
    if (_screenSize == v) return;
    _screenSize = v;
    markNeedsLayout();
  }

  set safePadding(EdgeInsets v) {
    if (_safePadding == v) return;
    _safePadding = v;
    markNeedsLayout();
  }

  set progress(double v) {
    if (_progress == v) return;
    _progress = v;
    markNeedsLayout();
  }

  set hasOrigin(bool v) {
    if (_hasOrigin == v) return;
    _hasOrigin = v;
    markNeedsLayout();
  }

  set reduceMotion(bool v) {
    if (_reduceMotion == v) return;
    _reduceMotion = v;
    markNeedsLayout();
  }

  set originRect(Rect? v) {
    if (_originRect == v) return;
    _originRect = v;
    markNeedsLayout();
  }

  set closeSession(_DetailCloseSession? v) {
    if (identical(_closeSession, v)) return;
    _closeSession = v;
    markNeedsLayout();
  }

  set dragOffsetY(double v) {
    if (_dragOffsetY == v) return;
    _dragOffsetY = v;
    markNeedsLayout();
  }

  set dragScale(double v) {
    if (_dragScale == v) return;
    _dragScale = v;
    markNeedsLayout();
  }

  set visuals(CourseDetailMorphVisuals v) {
    if (_visuals == v) return;
    final oldComposited = _visuals.overallOpacity < 0.999;
    final newComposited = v.overallOpacity < 0.999;
    final panelChanged = _visuals.panelProgress != v.panelProgress;
    _visuals = v;
    if (oldComposited != newComposited) {
      markNeedsCompositingBitsUpdate();
    }
    if (panelChanged) {
      markNeedsLayout();
    } else {
      markNeedsPaint();
    }
  }

  set courseColor(Color v) {
    if (_courseColor == v) return;
    _courseColor = v;
    markNeedsPaint();
  }

  set isDark(bool v) {
    if (_isDark == v) return;
    _isDark = v;
    markNeedsPaint();
  }

  set liveGeometry(_DetailLiveGeometry v) {
    _liveGeometry = v;
  }

  Rect _layoutRect = Rect.zero;
  Rect get layoutRect => _layoutRect;

  double _visualScale = 1.0;
  double get visualScale => _visualScale;

  double _bandHeight = 86.0;
  double _footerHeight = 72.0;

  final LayerHandle<ClipRRectLayer> _clipLayer = LayerHandle<ClipRRectLayer>();
  final LayerHandle<ClipRectLayer> _bodyClipLayer =
      LayerHandle<ClipRectLayer>();
  final LayerHandle<OpacityLayer> _opacityLayer = LayerHandle<OpacityLayer>();

  @override
  bool get alwaysNeedsCompositing => _visuals.overallOpacity < 0.999;

  @override
  void dispose() {
    _clipLayer.layer = null;
    _bodyClipLayer.layer = null;
    _opacityLayer.layer = null;
    super.dispose();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! BoxParentData) {
      child.parentData = BoxParentData();
    }
  }

  @override
  void performLayout() {
    final screen = constraints.biggest.isFinite && !constraints.biggest.isEmpty
        ? constraints.biggest
        : _screenSize;
    final probe = computeCourseDetailTargetRect(
      originRect: _originRect,
      screenSize: screen,
      safePadding: _safePadding,
      contentHeight: screen.height * 0.7,
    );
    final targetWidth = probe.targetWidth;
    final maxAllowedHeight = probe.maxAllowedHeight;

    final header = childForSlot(_DetailCardSlot.header)!;
    final footer = childForSlot(_DetailCardSlot.footer)!;
    final body = childForSlot(_DetailCardSlot.body)!;
    final narrow = childForSlot(_DetailCardSlot.narrow);
    final snack = childForSlot(_DetailCardSlot.snackOverlay);

    header.layout(
      BoxConstraints(
        minWidth: targetWidth,
        maxWidth: targetWidth,
        minHeight: 0,
        maxHeight: math.min(180.0, maxAllowedHeight * 0.5),
      ),
      parentUsesSize: true,
    );
    _bandHeight = header.size.height;

    footer.layout(
      BoxConstraints(
        minWidth: targetWidth,
        maxWidth: targetWidth,
        minHeight: 0,
        maxHeight: maxAllowedHeight * 0.45,
      ),
      parentUsesSize: true,
    );
    _footerHeight = footer.size.height;

    final bodyMaxHeight = math.max(
      40.0,
      maxAllowedHeight - _bandHeight - _footerHeight,
    );
    body.layout(
      BoxConstraints(
        minWidth: targetWidth,
        maxWidth: targetWidth,
        minHeight: 0,
        maxHeight: bodyMaxHeight,
      ),
      parentUsesSize: true,
    );

    final naturalHeight = _bandHeight + body.size.height + _footerHeight;
    final layout = computeCourseDetailTargetRect(
      originRect: _originRect,
      screenSize: screen,
      safePadding: _safePadding,
      contentHeight: naturalHeight,
    );
    final targetRect = layout.targetRect;
    final close = _closeSession;

    // 区分「卡片↔详情变形（改变布局框并由右边/底边裁切）」与
    // 「整体中心等比缩放（下拉微缩、无来源 0.96->1、原卡消失 1->0.92，布局框保持满宽不裁切）」。
    Rect rect;
    double scale;
    if (_reduceMotion) {
      rect = close?.startLayoutRect ?? targetRect;
      scale = 1.0;
    } else if (close != null && close.targetGone) {
      final frac = close.startProgress > 0.001
          ? (_progress / close.startProgress).clamp(0.0, 1.0)
          : 0.0;
      rect = close.startLayoutRect ?? targetRect;
      // 大幅下拉后继续轻缩淡出，绝不反向回涨。
      final endScale = math.min(0.92, close.startScale * 0.94);
      scale = ui.lerpDouble(endScale, close.startScale, frac)!;
    } else if (!_hasOrigin) {
      if (close != null) {
        final frac = close.startProgress > 0.001
            ? (_progress / close.startProgress).clamp(0.0, 1.0)
            : 0.0;
        // 无来源下拉松手关闭：留在松手时的布局位置原位继续轻缩淡出，严禁回跳屏幕中央或反向放大。
        rect = close.startLayoutRect ?? targetRect;
        final endScale = math.min(0.96, close.startScale * 0.96);
        scale = ui.lerpDouble(endScale, close.startScale, frac)!;
      } else {
        rect = targetRect;
        scale = _visuals.fallbackScale;
      }
    } else if (close != null &&
        close.startLayoutRect != null &&
        close.targetRect != null) {
      final frac = close.startProgress > 0.001
          ? (_progress / close.startProgress).clamp(0.0, 1.05)
          : 0.0;
      rect = Rect.lerp(close.targetRect!, close.startLayoutRect!, frac)!;
      // 若从下拉微缩态松手收回原卡：首帧保持 startScale 零跳变，随后在前段自然归 1 融入原卡。
      scale = ui.lerpDouble(
        1.0,
        close.startScale,
        morphSegment(frac.clamp(0.0, 1.0), 0.75, 1.0),
      )!;
    } else {
      rect = Rect.lerp(_originRect!, targetRect, _progress)!;
      scale = 1.0;
    }

    if (close == null &&
        !_reduceMotion &&
        (_dragOffsetY.abs() > 0.01 || (_dragScale - 1.0).abs() > 0.001)) {
      rect = rect.shift(Offset(0, _dragOffsetY));
      scale *= _dragScale;
    }

    final safeWidth =
        rect.width.clamp(1.0, math.max(1.0, constraints.maxWidth)).toDouble();
    final safeHeight =
        rect.height.clamp(1.0, math.max(1.0, constraints.maxHeight)).toDouble();
    _layoutRect = Rect.fromLTWH(rect.left, rect.top, safeWidth, safeHeight);
    _visualScale = scale.clamp(0.5, 1.2);
    size = constraints.constrain(Size(safeWidth, safeHeight));

    final visualRect = (_visualScale - 1.0).abs() < 0.0005
        ? _layoutRect
        : scaleRectAroundCenter(_layoutRect, _visualScale);

    _liveGeometry
      ..layoutRect = _layoutRect
      ..visualRect = visualRect
      ..visualScale = _visualScale
      ..currentRadius = _visuals.radius
      ..bandHeight = _bandHeight
      ..footerHeight = _footerHeight;

    (header.parentData! as BoxParentData).offset = Offset.zero;
    (body.parentData! as BoxParentData).offset = Offset(0, _bandHeight);
    (footer.parentData! as BoxParentData).offset =
        Offset(0, safeHeight - _footerHeight);

    final glassPanel = childForSlot(_DetailCardSlot.glassPanel);
    if (glassPanel != null) {
      final panelTop = _visuals.panelProgress >= 0.999
          ? _bandHeight
          : ui.lerpDouble(size.height, _bandHeight, _visuals.panelProgress)!;
      final panelHeight = math.max(0.0, size.height - panelTop);
      glassPanel.layout(
        BoxConstraints.tightFor(
          width: size.width,
          height: panelHeight,
        ),
        parentUsesSize: false,
      );
      (glassPanel.parentData! as BoxParentData).offset = Offset(0, panelTop);
    }

    if (narrow != null) {
      final originSize = _originRect?.size ?? Size(safeWidth, safeHeight);
      narrow.layout(
        BoxConstraints.tightFor(
          width: math.max(1.0, originSize.width),
          height: math.max(1.0, originSize.height),
        ),
        parentUsesSize: false,
      );
      (narrow.parentData! as BoxParentData).offset = Offset.zero;
    }

    if (snack != null) {
      snack.layout(BoxConstraints.tight(size), parentUsesSize: false);
      (snack.parentData! as BoxParentData).offset = Offset.zero;
    }
  }

  void _paintCardContents(PaintingContext context, Offset offset) {
    final bounds = offset & size;
    final rrect = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(_visuals.radius),
    );

    if (_visuals.shadowProgress > 0.002) {
      final shadowAlpha = (_isDark ? 0.42 : 0.22) * _visuals.shadowProgress;
      final blurRadius = 36.0 * _visuals.shadowProgress;
      final shadowPaint = Paint()
        ..color = Colors.black.withValues(alpha: shadowAlpha)
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          Shadow.convertRadiusToSigma(blurRadius),
        );
      context.canvas.drawRRect(
        rrect.shift(Offset(0, 14.0 * _visuals.shadowProgress)),
        shadowPaint,
      );
    }

    _clipLayer.layer = context.pushClipRRect(
      needsCompositing,
      offset,
      Offset.zero & size,
      RRect.fromRectAndRadius(
        Offset.zero & size,
        Radius.circular(_visuals.radius),
      ),
      (context, offset) {
        final panelTop = _visuals.panelProgress >= 0.999
            ? _bandHeight
            : ui.lerpDouble(size.height, _bandHeight, _visuals.panelProgress)!;
        final panelHeight = math.max(0.0, size.height - panelTop);

        // 变形未完全展开时用课程色铺底色带及玻璃尚未升起区域，避免空隙且不干扰已升起的厚磨砂玻璃。
        if (_visuals.detailContentOpacity < 0.999 ||
            panelTop > _bandHeight + 0.5) {
          final coverHeight = math.min(size.height, panelTop + 0.5);
          if (coverHeight > 0.5) {
            context.canvas.drawRect(
              Rect.fromLTWH(offset.dx, offset.dy, size.width, coverHeight),
              Paint()..color = _courseColor,
            );
          }
        }

        final narrow = childForSlot(_DetailCardSlot.narrow);
        if (narrow != null) {
          context.paintChild(
            narrow,
            offset + (narrow.parentData! as BoxParentData).offset,
          );
        }

        // 厚磨砂液态玻璃正文面（thickDetail）从色带下方升起，完整覆盖正文与底栏区域。
        final glassPanel = childForSlot(_DetailCardSlot.glassPanel);
        if (glassPanel != null && panelHeight > 0.5) {
          context.paintChild(
            glassPanel,
            offset + (glassPanel.parentData! as BoxParentData).offset,
          );
        }

        final header = childForSlot(_DetailCardSlot.header)!;
        context.paintChild(
          header,
          offset + (header.parentData! as BoxParentData).offset,
        );

        final body = childForSlot(_DetailCardSlot.body)!;
        final bodyClipHeight = math.max(0.0, size.height - _bandHeight);
        if (bodyClipHeight > 0.5) {
          _bodyClipLayer.layer = context.pushClipRect(
            needsCompositing,
            offset,
            Rect.fromLTWH(0, _bandHeight, size.width, bodyClipHeight),
            (context, offset) {
              context.paintChild(
                body,
                offset + (body.parentData! as BoxParentData).offset,
              );
            },
            oldLayer: _bodyClipLayer.layer,
          );
        } else {
          _bodyClipLayer.layer = null;
        }

        final footer = childForSlot(_DetailCardSlot.footer)!;
        context.paintChild(
          footer,
          offset + (footer.parentData! as BoxParentData).offset,
        );

        final snack = childForSlot(_DetailCardSlot.snackOverlay);
        if (snack != null) {
          context.paintChild(
            snack,
            offset + (snack.parentData! as BoxParentData).offset,
          );
        }
      },
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final overall = _visuals.overallOpacity.clamp(0.0, 1.0);
    if (overall <= 0.002) {
      _opacityLayer.layer = null;
      _clipLayer.layer = null;
      _bodyClipLayer.layer = null;
      return;
    }
    if (overall >= 0.999) {
      _opacityLayer.layer = null;
      _paintCardContents(context, offset);
      return;
    }
    _opacityLayer.layer = context.pushOpacity(
      offset,
      (overall * 255).round().clamp(0, 255),
      _paintCardContents,
      oldLayer: _opacityLayer.layer,
    );
  }

  @override
  bool hitTestSelf(Offset position) => (Offset.zero & size).contains(position);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    if (!(Offset.zero & size).contains(position)) return false;

    final footer = childForSlot(_DetailCardSlot.footer);
    if (footer != null) {
      final offset = (footer.parentData! as BoxParentData).offset;
      if (result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) =>
            footer.hitTest(result, position: transformed),
      )) {
        return true;
      }
    }

    final body = childForSlot(_DetailCardSlot.body);
    if (body != null && position.dy >= _bandHeight) {
      final offset = (body.parentData! as BoxParentData).offset;
      if (result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) =>
            body.hitTest(result, position: transformed),
      )) {
        return true;
      }
    }

    final header = childForSlot(_DetailCardSlot.header);
    if (header != null) {
      final offset = (header.parentData! as BoxParentData).offset;
      if (result.addWithPaintOffset(
        offset: offset,
        position: position,
        hitTest: (result, transformed) =>
            header.hitTest(result, position: transformed),
      )) {
        return true;
      }
    }

    return false;
  }
}

String _formatWeeks(List<int> weeks) {
  if (weeks.isEmpty) return '无';
  final sorted = List<int>.from(weeks)..sort();
  final ranges = <String>[];
  var start = sorted.first;
  var end = sorted.first;
  for (var i = 1; i < sorted.length; i++) {
    if (sorted[i] == end + 1) {
      end = sorted[i];
    } else {
      ranges.add(start == end ? '$start' : '$start-$end');
      start = sorted[i];
      end = sorted[i];
    }
  }
  ranges.add(start == end ? '$start' : '$start-$end');
  return ranges.join(', ');
}

String _formatCourseTime(Course course, Map<int, SectionTime> sectionTimes) {
  final clock = CourseClock(course, sectionTimes);
  final start = clock.startTime ?? '';
  final end = clock.endTime ?? '';
  if (start.isEmpty || end.isEmpty) return '';
  return ' ($start-$end)';
}

/// 「课程平台」区块，只负责显示；增删改在课程编辑页里做。
class _PlatformSection extends ConsumerWidget {
  final Course course;
  const _PlatformSection({required this.course});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final platforms = ref
            .watch(coursePlatformsProvider(
              (semesterId: course.semesterId, courseName: course.name),
            ))
            .valueOrNull ??
        const <CoursePlatform>[];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.apps_outlined, size: 18, color: theme.hintColor),
              const SizedBox(width: 10),
              Text(
                '课程平台',
                style:
                    theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
              ),
            ],
          ),
          if (platforms.isEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 28, top: 6),
              child: Text(
                '还没有填写，可在“编辑课程”里添加',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            for (final platform in platforms)
              ListTile(
                contentPadding: const EdgeInsets.only(left: 18),
                visualDensity: VisualDensity.compact,
                leading: Icon(coursePlatformIcon(platform.purpose)),
                title: Text(coursePlatformTitle(platform)),
                subtitle: platform.url == null
                    ? null
                    : Text(
                        platformUrlLabel(platform.url!),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                trailing: platform.url == null
                    ? null
                    : Icon(
                        isMailtoPlatformUrl(platform.url!)
                            ? Icons.mail_outline
                            : Icons.open_in_new,
                        size: 18,
                      ),
                onTap: platform.url == null
                    ? null
                    : () => _open(context, platform.url!),
                onLongPress: platform.url == null
                    ? null
                    : () => _copy(context, platform.url!),
              ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    if (!isAllowedPlatformUrl(url)) {
      AppHaptics.error();
      messenger.showSnackBar(const SnackBar(content: Text('链接协议不允许打开')));
      return;
    }
    final uri = Uri.tryParse(url);
    var opened = false;
    try {
      opened = uri != null &&
          await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    }
    if (!opened) {
      AppHaptics.error();
      messenger.showSnackBar(SnackBar(
        content: Text(isMailtoPlatformUrl(url)
            ? '没有可用的邮件应用，可长按复制邮箱'
            : '无法打开链接：$url'),
      ));
    }
  }

  Future<void> _copy(BuildContext context, String url) async {
    final messenger = ScaffoldMessenger.of(context);
    final isMail = isMailtoPlatformUrl(url);
    await Clipboard.setData(ClipboardData(text: platformUrlLabel(url)));
    AppHaptics.success();
    messenger.showSnackBar(
      SnackBar(content: Text(isMail ? '已复制邮箱' : '已复制链接')),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  const _DetailRow(this.icon, this.label, this.value);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.hintColor),
          const SizedBox(width: 10),
          SizedBox(
            width: 36,
            child: Text(
              label,
              style:
                  theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
            ),
          ),
          Expanded(
            child: Text(value, style: theme.textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
