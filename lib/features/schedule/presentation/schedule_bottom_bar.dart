import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/schedule/domain/today_zoom_math.dart';
import 'package:recess/features/schedule/presentation/schedule_zoom_controller.dart';
import 'package:recess/features/schedule/presentation/week_ruler_overlay.dart';

/// 课表页底部悬浮双段胶囊导航（对应规格 §4.1、§4.2、§4.3 与液态玻璃升级 #19）。
///
/// - 占位高度严格保持 `barBodyHeight + safeBottom` 不变，周标尺伸展时绝不触发课表网格重排；
/// - 选中指示器直接绑定 [zoomController] 的同一 `zoom` 连续源（任意帧误差为 0%）；
/// - 长按「课表」280 ms 直接驱动 [weekRulerController] 原地伸展标尺并保持同一根手指连续扫选；
/// - 取消后方实色淡出遮罩，通过统一 [LiquidGlassSurface] 呈现边缘折射与高光倒角环，
///   并按设备能力与无障碍设置自动在液态着色器 / 磨砂 / 实色间降级。
class ScheduleBottomBar extends StatefulWidget {
  final ScheduleZoomController zoomController;
  final WeekRulerController weekRulerController;
  final int? currentWeek;
  final int selectedWeek;
  final int totalWeeks;
  final DateTime now;
  final DateTime? semesterStart;
  final VoidCallback onBackToCurrent;
  final VoidCallback onTapScheduleInZoom;
  final VoidCallback onTapToday;
  final VoidCallback onBlockedNoCurrentWeek;
  final void Function(int page) onJumpToPageSilently;
  final VoidCallback onPrepareOpenRuler;

  const ScheduleBottomBar({
    super.key,
    required this.zoomController,
    required this.weekRulerController,
    required this.currentWeek,
    required this.selectedWeek,
    required this.totalWeeks,
    required this.now,
    required this.semesterStart,
    required this.onBackToCurrent,
    required this.onTapScheduleInZoom,
    required this.onTapToday,
    required this.onBlockedNoCurrentWeek,
    required this.onJumpToPageSilently,
    required this.onPrepareOpenRuler,
  });

  /// 胶囊固定尺寸（不含系统底部安全区）。
  static const double dockWidth = 192.0;
  static const double dockHeight = 56.0;
  static const double segmentWidth = 92.0;
  static const double segmentHeight = 48.0;
  static const double bottomMargin = 8.0;
  static const double topFadePadding = 12.0;

  /// 固定主体高度（不含安全区），供布局与测试核对。
  static const double barBodyHeight =
      topFadePadding + dockHeight + bottomMargin;

  @override
  State<ScheduleBottomBar> createState() => _ScheduleBottomBarState();
}

class _ScheduleBottomBarState extends State<ScheduleBottomBar> {
  final PressScaleController _schedulePressController = PressScaleController();
  final PressScaleController _todayPressController = PressScaleController();

  bool _schedulePressed = false;
  bool _todayPressed = false;
  bool _draggingDock = false;
  bool _dockDragSegmentIsToday = false;

  @override
  void dispose() {
    _schedulePressController.dispose();
    _todayPressController.dispose();
    super.dispose();
  }

  void _setSchedulePressed(bool pressed) {
    if (!mounted || _schedulePressed == pressed) return;
    setState(() => _schedulePressed = pressed);
  }

  void _setTodayPressed(bool pressed) {
    if (!mounted || _todayPressed == pressed) return;
    setState(() => _todayPressed = pressed);
  }

  void _handleTapSchedule() {
    if (widget.weekRulerController.isVisible) return;
    AppHaptics.press();
    if (widget.zoomController.isZoomed) {
      widget.onTapScheduleInZoom();
      return;
    }
    final dir = backToCurrentDirection(
      currentWeek: widget.currentWeek,
      selectedWeek: widget.selectedWeek,
    );
    if (dir != BackToCurrentDirection.none) {
      widget.onBackToCurrent();
    } else {
      // 已在当前周（或无当前周）：从当前位置施加平滑负向初速度脉冲提示可长按。
      _schedulePressController.nudge(velocity: -2.6);
    }
  }

  void _handleLongPressScheduleStart(LongPressStartDetails details) {
    if (widget.weekRulerController.isVisible) return;
    _setSchedulePressed(false);
    AppHaptics.open();
    final originWeek = widget.zoomController.isZoomed
        ? widget.zoomController.focusedWeek
        : widget.selectedWeek;
    final snapshot = RulerDockSnapshot.capture(
      zoomController: widget.zoomController,
      currentWeek: widget.currentWeek,
      semesterStart: widget.semesterStart,
      now: widget.now,
    );
    widget.onPrepareOpenRuler();
    widget.weekRulerController.openFromLongPress(
      originWeek: originWeek,
      totalWeeks: widget.totalWeeks,
      fingerGlobalPos: details.globalPosition,
      reduceMotion: AppMotion.reduceMotion(context),
      dockSnapshot: snapshot,
    );
  }

  void _handleLongPressScheduleMove(LongPressMoveUpdateDetails details) {
    if (!mounted) return;
    final media = MediaQuery.of(context);
    final screenSize = widget.weekRulerController.overlaySize ?? media.size;
    widget.weekRulerController.updateDrag(
      details.globalPosition,
      screenSize: screenSize,
      safeBottom: media.padding.bottom,
      reduceMotion: AppMotion.reduceMotion(context),
    );
  }

  void _handleLongPressScheduleEnd(LongPressEndDetails details) {
    if (!mounted) return;
    widget.weekRulerController.endDrag(
      reduceMotion: AppMotion.reduceMotion(context),
    );
  }

  void _handleLongPressScheduleCancel() {
    if (!mounted) return;
    widget.weekRulerController.cancelDrag(
      reduceMotion: AppMotion.reduceMotion(context),
    );
  }

  void _handleSemanticsLongPressSchedule() {
    if (widget.weekRulerController.isVisible) return;
    _setSchedulePressed(false);
    AppHaptics.open();
    final originWeek = widget.zoomController.isZoomed
        ? widget.zoomController.focusedWeek
        : widget.selectedWeek;
    final snapshot = RulerDockSnapshot.capture(
      zoomController: widget.zoomController,
      currentWeek: widget.currentWeek,
      semesterStart: widget.semesterStart,
      now: widget.now,
    );
    widget.onPrepareOpenRuler();
    widget.weekRulerController.openPinned(
      originWeek: originWeek,
      totalWeeks: widget.totalWeeks,
      reduceMotion: AppMotion.reduceMotion(context),
      dockSnapshot: snapshot,
    );
  }

  void _handleTapToday() {
    if (widget.weekRulerController.isVisible) return;
    AppHaptics.press();
    final zoom = widget.zoomController;
    final isAlreadyViewingToday = zoom.isZoomed &&
        widget.currentWeek != null &&
        zoom.focusedWeek == widget.currentWeek &&
        zoom.focusedWeekday == widget.now.weekday;
    if (isAlreadyViewingToday) {
      _todayPressController.nudge(velocity: -2.2);
    }
    widget.onTapToday();
  }

  void _onDockDragStart(DragStartDetails details) {
    if (widget.weekRulerController.isVisible) return;
    _draggingDock = true;
    _setSchedulePressed(false);
    _setTodayPressed(false);
    widget.zoomController.beginDockDrag(
      viewedWeek: widget.selectedWeek,
      currentWeek: widget.currentWeek,
      todayWeekday: widget.now.weekday,
    );
    _dockDragSegmentIsToday = widget.zoomController.zoom >= 0.5;
  }

  void _onDockDragUpdate(DragUpdateDetails details) {
    if (!_draggingDock) return;
    final delta = (details.primaryDelta ?? 0.0) / ScheduleBottomBar.segmentWidth;
    widget.zoomController.updateDockDrag(delta);
    final segmentIsToday = widget.zoomController.zoom >= 0.5;
    if (segmentIsToday != _dockDragSegmentIsToday) {
      _dockDragSegmentIsToday = segmentIsToday;
      AppHaptics.press();
    }
  }

  void _onDockDragEnd(DragEndDetails details) {
    if (!_draggingDock) return;
    _draggingDock = false;
    final velocity =
        (details.primaryVelocity ?? 0.0) / ScheduleBottomBar.segmentWidth;
    final blockedNoCurrentWeek =
        widget.zoomController.isDockDragBlockedNoCurrentWeek;
    final landingSegmentIsToday = !blockedNoCurrentWeek &&
        resolveDockDragWantsToday(
          zoom: widget.zoomController.zoom,
          velocityPerSegment: velocity,
        );
    widget.zoomController.endDockDrag(
      velocityPerSegment: velocity,
      viewedWeek: widget.selectedWeek,
      currentWeek: widget.currentWeek,
      reduceMotion: AppMotion.reduceMotion(context),
      jumpToPageSilently: widget.onJumpToPageSilently,
      onBlockedNoCurrentWeek: widget.onBlockedNoCurrentWeek,
    );
    if (!blockedNoCurrentWeek &&
        landingSegmentIsToday != _dockDragSegmentIsToday) {
      _dockDragSegmentIsToday = landingSegmentIsToday;
      AppHaptics.press();
    }
  }

  void _onDockDragCancel() {
    if (!_draggingDock) return;
    _draggingDock = false;
    widget.zoomController.cancelDockDrag(
      reduceMotion: AppMotion.reduceMotion(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final glassMode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: LiquidGlassVariant.capsule,
    );
    final isGlass = glassMode != LiquidGlassRenderMode.accessibilitySolid;

    final BoxDecoration indicatorDecoration;
    if (isGlass) {
      indicatorDecoration = isDark
          ? BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xFF8AAEFF).withValues(alpha: 0.34),
                  const Color(0xFF648EE8).withValues(alpha: 0.20),
                ],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.28),
                width: 0.8,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.36),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            )
          : BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: 0.82),
                  const Color(0xFFE8F1FF).withValues(alpha: 0.58),
                ],
              ),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.92),
                width: 0.9,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF182033).withValues(alpha: 0.10),
                  blurRadius: 10,
                  offset: const Offset(0, 2),
                ),
              ],
            );
    } else {
      indicatorDecoration = BoxDecoration(
        color: isDark
            ? scheme.primaryContainer.withValues(alpha: 0.94)
            : scheme.primaryContainer,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: scheme.primary.withValues(alpha: isDark ? 0.36 : 0.24),
          width: 1.0,
        ),
      );
    }

    final dockContent = AnimatedBuilder(
      animation: widget.zoomController.repaintListenable,
      builder: (context, _) {
        final snapshot = RulerDockSnapshot.capture(
          zoomController: widget.zoomController,
          currentWeek: widget.currentWeek,
          semesterStart: widget.semesterStart,
          now: widget.now,
        );
        final onToday = widget.zoomController.clampedZoom >= 0.5;
        // 规格 §4.3：单日态下「课表」段始终显示「课表」；
        // 缩回停稳后若查看周不是当前周，再原位滚变成「回本周」。
        final effectiveBackDir = snapshot.wasZoomed
            ? BackToCurrentDirection.none
            : backToCurrentDirection(
                currentWeek: widget.currentWeek,
                selectedWeek: widget.selectedWeek,
              );
        final alternateWeekdayLabel = snapshot.alternateWeekdayLabel;
        final todayIconDay = snapshot.todayIconDay;

        final geom = computeDockIndicatorGeometry(
          progress: snapshot.zoomProgress,
          inset: 4.0,
          segmentWidth: ScheduleBottomBar.segmentWidth,
          maxSquish: 6.0,
        );
        return Stack(
          children: [
            Positioned(
              key: const Key('schedule-dock-indicator'),
              left: geom.left,
              top: 4.0,
              width: geom.width,
              height: ScheduleBottomBar.segmentHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: indicatorDecoration,
                ),
              ),
            ),
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(4.0),
                child: Row(
                  children: [
                    _buildScheduleSegment(
                      context: context,
                      selected: !onToday,
                      direction: effectiveBackDir,
                      isGlass: isGlass,
                    ),
                    _buildTodaySegment(
                      context: context,
                      selected: onToday,
                      alternateLabel: alternateWeekdayLabel,
                      iconDay: todayIconDay,
                      isGlass: isGlass,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );

    // 占位高度永不变化：周标尺展开期间仅隐藏视觉层、停用实时采样并屏蔽新指针命中，
    // 不改变树结构以免销毁已赢得竞技场的长按识别器。
    return SizedBox(
      key: const Key('schedule-bottom-bar'),
      height: safeBottom + ScheduleBottomBar.barBodyHeight,
      child: ValueListenableBuilder<bool>(
        valueListenable: widget.weekRulerController.visibleNotifier,
        builder: (context, rulerVisible, child) {
          return ExcludeSemantics(
            excluding: rulerVisible,
            child: IgnorePointer(
              ignoring: rulerVisible,
              child: Opacity(
                opacity: rulerVisible ? 0.0 : 1.0,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: safeBottom + ScheduleBottomBar.bottomMargin,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 192×56 悬浮双段液态玻璃胶囊（移除后方 88% 淡出遮罩，允许彩块直接滑过）
                        GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onHorizontalDragStart: _onDockDragStart,
                          onHorizontalDragUpdate: _onDockDragUpdate,
                          onHorizontalDragEnd: _onDockDragEnd,
                          onHorizontalDragCancel: _onDockDragCancel,
                          child: SizedBox(
                            key: const Key('schedule-dock-capsule'),
                            width: ScheduleBottomBar.dockWidth,
                            height: ScheduleBottomBar.dockHeight,
                            child: LiquidGlassSurface(
                              variant: LiquidGlassVariant.capsule,
                              borderRadius: BorderRadius.circular(28),
                              backdropEnabled: !rulerVisible,
                              child: child!,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
        child: dockContent,
      ),
    );
  }

  List<Shadow>? _glassTextShadows(Brightness brightness, bool isGlass) {
    if (!isGlass) return null;
    if (brightness == Brightness.dark) {
      return [
        Shadow(
          color: Colors.black.withValues(alpha: 0.72),
          blurRadius: 6,
          offset: const Offset(0, 1),
        ),
      ];
    }
    return [
      Shadow(
        color: Colors.white.withValues(alpha: 0.86),
        blurRadius: 6,
        offset: const Offset(0, 0.5),
      ),
    ];
  }

  Color _segmentForegroundColor({
    required ColorScheme scheme,
    required Brightness brightness,
    required bool selected,
    required bool isGlass,
  }) {
    if (selected) return scheme.primary;
    if (!isGlass) return scheme.onSurfaceVariant;
    return scheme.onSurface.withValues(
      alpha: brightness == Brightness.dark ? 0.90 : 0.86,
    );
  }

  Widget _buildScheduleSegment({
    required BuildContext context,
    required bool selected,
    required BackToCurrentDirection direction,
    required bool isGlass,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isReturn = direction != BackToCurrentDirection.none;
    final fgColor = _segmentForegroundColor(
      scheme: scheme,
      brightness: theme.brightness,
      selected: selected,
      isGlass: isGlass,
    );
    final textShadows = _glassTextShadows(theme.brightness, isGlass);
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      fontSize: 14,
      height: 1.15,
      color: fgColor,
      fontWeight: selected || isReturn ? FontWeight.w600 : FontWeight.w500,
      shadows: textShadows,
    );

    return SizedBox(
      width: ScheduleBottomBar.segmentWidth,
      height: ScheduleBottomBar.segmentHeight,
      child: Semantics(
        button: true,
        selected: selected,
        label: isReturn ? '回本周' : '课表',
        hint: '长按打开周标尺',
        excludeSemantics: true,
        onTap: _handleTapSchedule,
        onLongPress: _handleSemanticsLongPressSchedule,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _setSchedulePressed(true),
          onPointerUp: (_) => _setSchedulePressed(false),
          onPointerCancel: (_) => _setSchedulePressed(false),
          child: RawGestureDetector(
            key: const Key('schedule-dock-schedule'),
            behavior: HitTestBehavior.opaque,
            gestures: <Type, GestureRecognizerFactory>{
              TapGestureRecognizer:
                  GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
                TapGestureRecognizer.new,
                (instance) {
                  instance.onTap = _handleTapSchedule;
                },
              ),
              LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<
                  LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(
                  duration: AppMotion.longPressDuration,
                ),
                (instance) {
                  instance.onLongPressStart = _handleLongPressScheduleStart;
                  instance.onLongPressMoveUpdate = _handleLongPressScheduleMove;
                  instance.onLongPressEnd = _handleLongPressScheduleEnd;
                  instance.onLongPressCancel = _handleLongPressScheduleCancel;
                },
              ),
            },
            child: PressScaleSpring(
              pressed: _schedulePressed,
              controller: _schedulePressController,
              child: _RollingScheduleSegmentContent(
                selected: selected,
                direction: direction,
                fgColor: fgColor,
                labelStyle: labelStyle,
                iconShadows: textShadows,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTodaySegment({
    required BuildContext context,
    required bool selected,
    required String? alternateLabel,
    required int iconDay,
    required bool isGlass,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fgColor = _segmentForegroundColor(
      scheme: scheme,
      brightness: theme.brightness,
      selected: selected,
      isGlass: isGlass,
    );
    final textShadows = _glassTextShadows(theme.brightness, isGlass);
    final labelStyle = theme.textTheme.labelLarge?.copyWith(
      fontSize: 14,
      height: 1.15,
      color: fgColor,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      shadows: textShadows,
    );

    return SizedBox(
      width: ScheduleBottomBar.segmentWidth,
      height: ScheduleBottomBar.segmentHeight,
      child: Semantics(
        button: true,
        selected: selected,
        label: alternateLabel ?? '今日',
        hint: alternateLabel != null ? '点击回到今天' : null,
        excludeSemantics: true,
        onTap: _handleTapToday,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _setTodayPressed(true),
          onPointerUp: (_) => _setTodayPressed(false),
          onPointerCancel: (_) => _setTodayPressed(false),
          child: GestureDetector(
            key: const Key('schedule-dock-today'),
            behavior: HitTestBehavior.opaque,
            onTap: _handleTapToday,
            child: PressScaleSpring(
              pressed: _todayPressed,
              controller: _todayPressController,
              child: _RollingTodaySegmentContent(
                selected: selected,
                alternateLabel: alternateLabel,
                todayDay: widget.now.day,
                alternateDay: iconDay,
                fgColor: fgColor,
                onFilledColor: scheme.onPrimary,
                labelStyle: labelStyle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 底栏「课表」段完整内容：把「图标 + 课表」与「方向箭头 + 回本周」两套各自居中的
/// 整体在 92 dp 段宽内同步上下滚动，切换全程图标不瞬切、水平零跳动。
class _RollingScheduleSegmentContent extends StatefulWidget {
  final bool selected;
  final BackToCurrentDirection direction;
  final Color fgColor;
  final TextStyle? labelStyle;
  final List<Shadow>? iconShadows;

  const _RollingScheduleSegmentContent({
    required this.selected,
    required this.direction,
    required this.fgColor,
    required this.labelStyle,
    required this.iconShadows,
  });

  @override
  State<_RollingScheduleSegmentContent> createState() =>
      _RollingScheduleSegmentContentState();
}

class _RollingScheduleSegmentContentState
    extends State<_RollingScheduleSegmentContent> {
  BackToCurrentDirection _lastArrowDirection = BackToCurrentDirection.left;

  @override
  void initState() {
    super.initState();
    if (widget.direction != BackToCurrentDirection.none) {
      _lastArrowDirection = widget.direction;
    }
  }

  @override
  void didUpdateWidget(covariant _RollingScheduleSegmentContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.direction != BackToCurrentDirection.none) {
      _lastArrowDirection = widget.direction;
    }
  }

  Widget _centeredRow({
    required Key key,
    required IconData icon,
    required String label,
  }) {
    return SizedBox.expand(
      key: key,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: widget.fgColor,
                  shadows: widget.iconShadows,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: widget.labelStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isReturn = widget.direction != BackToCurrentDirection.none;
    final scheduleIcon = widget.selected
        ? Icons.calendar_view_week_rounded
        : Icons.calendar_view_week_outlined;
    final arrowIcon = _lastArrowDirection == BackToCurrentDirection.right
        ? Icons.arrow_forward_rounded
        : Icons.arrow_back_rounded;

    final scheduleRow = _centeredRow(
      key: const Key('schedule-segment-normal-row'),
      icon: scheduleIcon,
      label: '课表',
    );
    final returnRow = _centeredRow(
      key: const Key('schedule-segment-return-row'),
      icon: arrowIcon,
      label: '回本周',
    );

    return _RollingSegmentSwap(
      showSecondary: isReturn,
      primary: scheduleRow,
      secondary: returnRow,
    );
  }
}

/// 底栏「今日」段完整内容：在单日态查看非今天时，原位滚动切换为对应星期（如「周三」），
/// 点击回到今天后平滑滚回「今日」，段宽不变且全程水平零跳动。
class _RollingTodaySegmentContent extends StatefulWidget {
  final bool selected;
  final String? alternateLabel;
  final int todayDay;
  final int alternateDay;
  final Color fgColor;
  final Color onFilledColor;
  final TextStyle? labelStyle;

  const _RollingTodaySegmentContent({
    required this.selected,
    required this.alternateLabel,
    required this.todayDay,
    required this.alternateDay,
    required this.fgColor,
    required this.onFilledColor,
    required this.labelStyle,
  });

  @override
  State<_RollingTodaySegmentContent> createState() =>
      _RollingTodaySegmentContentState();
}

class _RollingTodaySegmentContentState
    extends State<_RollingTodaySegmentContent> {
  String _lastAlternateLabel = '周一';
  int _lastAlternateDay = 1;

  @override
  void initState() {
    super.initState();
    if (widget.alternateLabel != null) {
      _lastAlternateLabel = widget.alternateLabel!;
      _lastAlternateDay = widget.alternateDay;
    }
  }

  @override
  void didUpdateWidget(covariant _RollingTodaySegmentContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.alternateLabel != null) {
      _lastAlternateLabel = widget.alternateLabel!;
      _lastAlternateDay = widget.alternateDay;
    }
  }

  Widget _centeredRow({
    required Key key,
    required int day,
    required String label,
  }) {
    return SizedBox.expand(
      key: key,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TodayCalendarIcon(
                  day: day,
                  filled: widget.selected,
                  color: widget.fgColor,
                  onFilledColor: widget.onFilledColor,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: widget.labelStyle,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showAlternate = widget.alternateLabel != null;
    final todayRow = _centeredRow(
      key: const Key('today-segment-normal-row'),
      day: widget.todayDay,
      label: '今日',
    );
    final alternateRow = _centeredRow(
      key: const Key('today-segment-weekday-row'),
      day: showAlternate ? widget.alternateDay : _lastAlternateDay,
      label: widget.alternateLabel ?? _lastAlternateLabel,
    );

    return _RollingSegmentSwap(
      showSecondary: showAlternate,
      primary: todayRow,
      secondary: alternateRow,
    );
  }
}

/// 底栏两段共用的原位垂直滚替容器（`AppMotion.settle` 弹簧驱动，切换全程水平零跳动）。
class _RollingSegmentSwap extends StatelessWidget {
  final bool showSecondary;
  final Widget primary;
  final Widget secondary;

  const _RollingSegmentSwap({
    required this.showSecondary,
    required this.primary,
    required this.secondary,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: SpringValueBuilder(
        target: showSecondary ? 1.0 : 0.0,
        spring: AppMotion.settle,
        builder: (context, t, _) {
          final clamped = t.clamp(0.0, 1.0);
          if (clamped <= 0.001) return primary;
          if (clamped >= 0.999) return secondary;
          return Stack(
            alignment: Alignment.center,
            children: [
              FractionalTranslation(
                translation: Offset(0, -clamped),
                child: Opacity(
                  opacity: (1.0 - clamped).clamp(0.0, 1.0),
                  child: primary,
                ),
              ),
              FractionalTranslation(
                translation: Offset(0, 1.0 - clamped),
                child: Opacity(
                  opacity: clamped,
                  child: secondary,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 自定义「今日」日历格图标（18×18 dp）：内嵌当天日期数字，随指示器过半在线框/实心间切换。
class TodayCalendarIcon extends StatelessWidget {
  final int day;
  final bool filled;
  final Color color;
  final Color onFilledColor;

  const TodayCalendarIcon({
    super.key,
    required this.day,
    required this.filled,
    required this.color,
    required this.onFilledColor,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      key: const Key('schedule-today-calendar-icon'),
      width: 18,
      height: 18,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _TodayCalendarPainter(
                filled: filled,
                color: color,
              ),
            ),
          ),
          Positioned(
            top: 4.5,
            left: 0,
            right: 0,
            bottom: 0,
            child: Center(
              child: Text(
                '$day',
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  fontSize: day >= 10 ? 8.5 : 9.5,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  color: filled ? onFilledColor : color,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TodayCalendarPainter extends CustomPainter {
  final bool filled;
  final Color color;

  const _TodayCalendarPainter({
    required this.filled,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTWH(1.0, 1.5, size.width - 2.0, size.height - 2.5);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(3.5));

    if (filled) {
      canvas.drawRRect(rrect, Paint()..color = color);
    } else {
      final stroke = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4;
      canvas.drawRRect(rrect, stroke);
      // 顶部日历横栏
      final headerRect = Rect.fromLTWH(
        rect.left,
        rect.top,
        rect.width,
        3.6,
      );
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          headerRect,
          topLeft: const Radius.circular(3.0),
          topRight: const Radius.circular(3.0),
        ),
        Paint()..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_TodayCalendarPainter oldDelegate) =>
      filled != oldDelegate.filled || color != oldDelegate.color;
}
