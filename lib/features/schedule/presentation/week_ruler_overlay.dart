import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/schedule/domain/week_ruler_math.dart';
import 'package:recess/features/schedule/presentation/schedule_bottom_bar.dart';
import 'package:recess/features/schedule/presentation/schedule_zoom_controller.dart';

/// 标尺展开前 30% 淡出残影所需的底栏视觉快照（与打开瞬间底栏像素一致）。
class RulerDockSnapshot {
  final double zoomProgress;
  final bool wasZoomed;
  final String? alternateWeekdayLabel;
  final int todayIconDay;

  const RulerDockSnapshot({
    this.zoomProgress = 0.0,
    this.wasZoomed = false,
    this.alternateWeekdayLabel,
    required this.todayIconDay,
  });

  /// 从当前 [ScheduleZoomController] 与日期上下文采集底栏视觉快照（单一真相源）。
  factory RulerDockSnapshot.capture({
    required ScheduleZoomController zoomController,
    required int? currentWeek,
    required DateTime? semesterStart,
    required DateTime now,
  }) {
    final onToday = zoomController.clampedZoom >= 0.5;
    final focusedWeek = zoomController.focusedWeek;
    final focusedWeekday = zoomController.focusedWeekday;
    final isViewingToday = currentWeek != null &&
        focusedWeek == currentWeek &&
        focusedWeekday == now.weekday;
    final alternateLabel = onToday && !isViewingToday
        ? '周${AppConstants.weekdayLabels[focusedWeekday - 1]}'
        : null;
    final iconDay = alternateLabel != null && semesterStart != null
        ? dateForWeekday(semesterStart, focusedWeek, focusedWeekday).day
        : now.day;
    return RulerDockSnapshot(
      zoomProgress: zoomController.zoom,
      wasZoomed: zoomController.isZoomed,
      alternateWeekdayLabel: alternateLabel,
      todayIconDay: iconDay,
    );
  }
}

/// 周标尺状态与弹簧控制器（对应规格 §4.2）。
///
/// 统一承接「长按底栏课表 280 ms 跟手滑动」与「标题菜单跳到第几周保持展开」两条入口：
/// - 展开用 `AppMotion.pop`，收起用 `AppMotion.exit`，随时可打断反向零跳变；
/// - 刚展开停留在原查看周不跳周，手指横向移动超过 8 dp 后用 `AppMotion.track` 弹簧
///   滑到手指处并持续贴合；
/// - 每跨一周触发 `AppHaptics.tick()` 并同步调用 [onJumpToWeek]（无翻页动画）；
/// - 上移超过标尺顶部 140 dp 进入取消区，气泡切换「松手回到第 N 周」并经 `track` 弹簧回原周。
class WeekRulerController extends ChangeNotifier {
  final AnimationController _expandController;

  /// 放大镜相对锚点 `_fingerWeek` 的偏置弹簧（`lensWeek = _fingerWeek + _lensOffsetTracker.value`）。
  ///
  /// 越过 8 dp 或进出取消区时，把当前偏差交给单 `Ticker` 的 `AppMotion.track` 弹簧衰减到 0；
  /// 拖动过程中手指继续移动只更新 `_fingerWeek`、绝不重设或拖慢弹簧收敛，
  /// 收敛后 `Ticker` 立刻停止，实现零延迟 1:1 紧贴指尖与静止零活动 `Ticker`。
  final SpringTracker _lensOffsetTracker;
  final AnimationController _lensStrengthController;

  /// 每跨一周的同步跳转回调（必须无翻页动画、不播重复翻页 tick）。
  final void Function(int week) onJumpToWeek;

  int _originWeek = 1;
  int _dragOriginWeek = 1;
  int _activeWeek = 1;
  int _totalWeeks = 1;
  bool _isOpen = false;
  bool _pinnedOpen = false;
  bool _dragging = false;
  bool _trackingFinger = false;
  bool _inCancelZone = false;
  Offset? _dragStartGlobal;
  double _fingerWeek = 1.0;
  double _lastTargetContinuousWeek = 1.0;
  Size? _overlaySize;
  RulerDockSnapshot? _dockSnapshot;

  /// 最近一次渲染测得的标尺宿主尺寸（兼容分屏与测试 `setSurfaceSize`）。
  Size? get overlaySize => _overlaySize;

  /// 打开瞬间捕获的底栏快照，供伸展前 30% 淡出残影保持状态一致。
  RulerDockSnapshot? get dockSnapshot => _dockSnapshot;

  void updateOverlaySize(Size size) {
    if (!size.isEmpty) {
      _overlaySize = size;
    }
  }

  /// 是否正在显示（包含展开/收起过渡动画过程），用于挂载浮层与原位隐藏底栏视觉副本。
  final ValueNotifier<bool> visibleNotifier = ValueNotifier<bool>(false);

  /// 逻辑上是否处于打开状态（供返回键拦截判断）。
  final ValueNotifier<bool> openNotifier = ValueNotifier<bool>(false);

  /// 标尺主体与悬浮气泡共享的稳定 [BackdropKey]（两者几何永不重叠，单次读取 backdrop 纹理）。
  final BackdropKey backdropKey = BackdropKey();

  late final Listenable paintListenable = Listenable.merge([
    _expandController,
    _lensOffsetTracker,
    _lensStrengthController,
    this,
  ]);

  WeekRulerController({
    required TickerProvider vsync,
    required this.onJumpToWeek,
  })  : _expandController = AnimationController.unbounded(
          vsync: vsync,
          value: 0.0,
        ),
        _lensOffsetTracker = SpringTracker(
          vsync: vsync,
          spring: AppMotion.track,
          initialValue: 0.0,
        ),
        _lensStrengthController = AnimationController.unbounded(
          vsync: vsync,
          value: 0.0,
        ) {
    _expandController.addListener(_handleExpandTick);
    _expandController.addStatusListener(_handleExpandStatus);
    _lensOffsetTracker.addListener(_handleLensOffsetTick);
  }

  double get expandProgress => _expandController.value;
  double get clampedExpand => _expandController.value.clamp(0.0, 1.0);
  double get lensWeek => (_fingerWeek + _lensOffsetTracker.value).clamp(
        1.0,
        math.max(1, _totalWeeks).toDouble(),
      );
  double get lensStrength => _lensStrengthController.value.clamp(0.0, 1.0);

  int get originWeek => _originWeek;
  int get activeWeek => _activeWeek;
  bool get isOpen => _isOpen;
  bool get isVisible => visibleNotifier.value;
  bool get isPinnedOpen => _pinnedOpen;
  bool get isDragging => _dragging;
  bool get inCancelZone => _inCancelZone;

  /// 长按底栏「课表」280 ms 展开标尺（不松手直接进入跟手状态，初始停在查看周不跳周）。
  void openFromLongPress({
    required int originWeek,
    required int totalWeeks,
    required Offset fingerGlobalPos,
    required bool reduceMotion,
    RulerDockSnapshot? dockSnapshot,
  }) {
    final safeTotal = totalWeeks < 1 ? 1 : totalWeeks;
    final safeOrigin = originWeek.clamp(1, safeTotal);

    _originWeek = safeOrigin;
    _dragOriginWeek = safeOrigin;
    _activeWeek = safeOrigin;
    _totalWeeks = safeTotal;
    _dockSnapshot = dockSnapshot;
    _isOpen = true;
    _pinnedOpen = false;
    _dragging = true;
    _trackingFinger = false;
    _inCancelZone = false;
    _dragStartGlobal = fingerGlobalPos;
    _fingerWeek = safeOrigin.toDouble();
    _lastTargetContinuousWeek = safeOrigin.toDouble();

    _lensOffsetTracker.jumpTo(0.0);

    _syncVisibilityNotifiers();
    AppMotion.animateSpring(
      _expandController,
      spring: AppMotion.pop,
      to: 1.0,
      reduceMotion: reduceMotion,
    );
    AppMotion.animateSpring(
      _lensStrengthController,
      spring: AppMotion.track,
      to: 1.0,
      reduceMotion: reduceMotion,
    );
    notifyListeners();
  }

  /// 从标题菜单「跳到第几周」直接以保持展开态打开标尺。
  void openPinned({
    required int originWeek,
    required int totalWeeks,
    required bool reduceMotion,
    RulerDockSnapshot? dockSnapshot,
  }) {
    final safeTotal = totalWeeks < 1 ? 1 : totalWeeks;
    final safeOrigin = originWeek.clamp(1, safeTotal);

    _originWeek = safeOrigin;
    _dragOriginWeek = safeOrigin;
    _activeWeek = safeOrigin;
    _totalWeeks = safeTotal;
    _dockSnapshot = dockSnapshot;
    _isOpen = true;
    _pinnedOpen = true;
    _dragging = false;
    _trackingFinger = false;
    _inCancelZone = false;
    _dragStartGlobal = null;
    _fingerWeek = safeOrigin.toDouble();
    _lastTargetContinuousWeek = safeOrigin.toDouble();

    _lensOffsetTracker.jumpTo(0.0);
    _lensStrengthController.stop();
    _lensStrengthController.value = 0.0;

    _syncVisibilityNotifiers();
    AppMotion.animateSpring(
      _expandController,
      spring: AppMotion.pop,
      to: 1.0,
      reduceMotion: reduceMotion,
    );
    notifyListeners();
  }

  /// 保持展开态下在标尺上按下即刻开始跟手选周（零死区，兼容直接轻点与任意距离拖动）。
  void beginPinnedDrag({
    required Offset fingerGlobalPos,
    required Size screenSize,
    required bool reduceMotion,
  }) {
    if (!_isOpen) return;
    final rulerWidth =
        math.max(1.0, screenSize.width - kRulerHorizontalMargin * 2);
    final target = rulerXToWeek(
      dx: fingerGlobalPos.dx - kRulerHorizontalMargin,
      totalWeeks: _totalWeeks,
      width: rulerWidth,
    );
    _dragOriginWeek = _activeWeek;
    _dragging = true;
    _trackingFinger = true;
    _inCancelZone = false;
    _dragStartGlobal = fingerGlobalPos;
    _fingerWeek = target;
    _lastTargetContinuousWeek = target;

    AppMotion.animateSpring(
      _lensStrengthController,
      spring: AppMotion.track,
      to: 1.0,
      reduceMotion: reduceMotion,
    );
    // 保持展开态原本未显示放大镜与气泡：按下瞬间直接落位到指尖，零延迟跟手且不从远处飞过。
    _lensOffsetTracker.jumpTo(0.0);
    _syncActiveWeekFromLens();
    notifyListeners();
  }

  /// 更新拖动中的手指全局坐标（长按连续滑动与保持展开后二次拖动共用）。
  void updateDrag(
    Offset globalPos, {
    required Size screenSize,
    required double safeBottom,
    required bool reduceMotion,
  }) {
    if (!_isOpen || !_dragging) return;
    final rulerWidth =
        math.max(1.0, screenSize.width - kRulerHorizontalMargin * 2);
    final rulerTopGlobalY = screenSize.height -
        safeBottom -
        ScheduleBottomBar.bottomMargin -
        kRulerHeight;

    final nextCancel = shouldCancelRulerDrag(
      fingerGlobalY: globalPos.dy,
      rulerTopGlobalY: rulerTopGlobalY,
    );

    if (nextCancel != _inCancelZone) {
      _inCancelZone = nextCancel;
      if (_inCancelZone) {
        // 进入上移 140 dp 取消区：立刻翻回原查看周，气泡与鱼眼通过 track 弹簧平滑回原周。
        if (_activeWeek != _originWeek) {
          _commitWeekChange(_originWeek, playTick: false);
        }
        _retargetLens(_originWeek.toDouble(), reduceMotion: reduceMotion);
        notifyListeners();
        return;
      }
      // 离开取消区回到有效区：立刻以当前指尖为新锚点，由相对偏置弹簧平滑追回指尖。
      if (_trackingFinger) {
        final target = rulerXToWeek(
          dx: globalPos.dx - kRulerHorizontalMargin,
          totalWeeks: _totalWeeks,
          width: rulerWidth,
        );
        _lastTargetContinuousWeek = target;
        _retargetLens(target, reduceMotion: reduceMotion);
        _syncActiveWeekFromLens();
        notifyListeners();
        return;
      }
      notifyListeners();
    }

    if (_inCancelZone) return;

    if (!_trackingFinger) {
      final startX = _dragStartGlobal?.dx ?? globalPos.dx;
      if ((globalPos.dx - startX).abs() <= kRulerTrackActivationDistance) {
        return;
      }
      _trackingFinger = true;
      final target = rulerXToWeek(
        dx: globalPos.dx - kRulerHorizontalMargin,
        totalWeeks: _totalWeeks,
        width: rulerWidth,
      );
      _lastTargetContinuousWeek = target;
      // 刚越过 8 dp 时，将当前原周与指尖的差值交给 track 弹簧衰减到 0；
      // 此后连续拖动持续更新 _fingerWeek，弹簧收敛完毕后严格 1:1 紧贴指尖无任何拖尾。
      _retargetLens(target, reduceMotion: reduceMotion);
      _syncActiveWeekFromLens();
      notifyListeners();
      return;
    }

    final target = rulerXToWeek(
      dx: globalPos.dx - kRulerHorizontalMargin,
      totalWeeks: _totalWeeks,
      width: rulerWidth,
    );
    _lastTargetContinuousWeek = target;
    _fingerWeek = target;
    if (reduceMotion) {
      _lensOffsetTracker.jumpTo(0.0);
    }
    _syncActiveWeekFromLens();
    notifyListeners();
  }

  /// 手指抬起：
  /// - 处于取消区：回原周并收回标尺；
  /// - 长按未移动超 8 dp 就松手：平复鱼眼并保持展开；
  /// - 正常拖选松手：停在最终周并收回标尺。
  void endDrag({required bool reduceMotion}) {
    if (!_isOpen || !_dragging) return;
    _dragging = false;

    if (_inCancelZone) {
      if (_activeWeek != _originWeek) {
        _commitWeekChange(_originWeek, playTick: false);
      }
      dismiss(reduceMotion: reduceMotion);
      return;
    }

    if (!_trackingFinger && !_pinnedOpen) {
      _pinnedOpen = true;
      AppMotion.animateSpring(
        _lensStrengthController,
        spring: AppMotion.exit,
        to: 0.0,
        reduceMotion: reduceMotion,
      );
      notifyListeners();
      return;
    }

    final settled = _lastTargetContinuousWeek.round().clamp(1, _totalWeeks);
    if (settled != _activeWeek) {
      _commitWeekChange(settled, playTick: true);
    }
    dismiss(reduceMotion: reduceMotion);
  }

  /// 手势意外取消（如系统底边导航手势接管或来电打断）：
  /// - 保持展开态下被取消：回退至起拖前周次（不播 tick）、收起气泡并保持标尺展开，绝不误切周；
  /// - 长按未移动超 8 dp 时被取消：保持展开；
  /// - 长按拖选途中被取消：回退至原查看周并收起。
  void cancelDrag({required bool reduceMotion}) {
    if (!_isOpen || !_dragging) return;
    _dragging = false;

    if (_pinnedOpen) {
      final revertWeek = _inCancelZone ? _originWeek : _dragOriginWeek;
      _inCancelZone = false;
      if (_activeWeek != revertWeek) {
        _commitWeekChange(revertWeek, playTick: false);
      }
      _fingerWeek = revertWeek.toDouble();
      _lastTargetContinuousWeek = revertWeek.toDouble();
      _lensOffsetTracker.jumpTo(0.0);
      AppMotion.animateSpring(
        _lensStrengthController,
        spring: AppMotion.exit,
        to: 0.0,
        reduceMotion: reduceMotion,
      );
      notifyListeners();
      return;
    }

    if (_inCancelZone) {
      if (_activeWeek != _originWeek) {
        _commitWeekChange(_originWeek, playTick: false);
      }
      dismiss(reduceMotion: reduceMotion);
      return;
    }
    if (!_trackingFinger) {
      _pinnedOpen = true;
      AppMotion.animateSpring(
        _lensStrengthController,
        spring: AppMotion.exit,
        to: 0.0,
        reduceMotion: reduceMotion,
      );
      notifyListeners();
      return;
    }
    if (_activeWeek != _originWeek) {
      _commitWeekChange(_originWeek, playTick: false);
    }
    dismiss(reduceMotion: reduceMotion);
  }

  /// 无障碍读屏滑块逐周增减。
  void stepWeek(int delta, {required bool reduceMotion}) {
    if (!_isOpen) return;
    final next = (_activeWeek + delta).clamp(1, _totalWeeks);
    if (next == _activeWeek) return;
    _commitWeekChange(next, playTick: true);
    _retargetLens(next.toDouble(), reduceMotion: reduceMotion);
    notifyListeners();
  }

  /// 收起标尺（`AppMotion.exit`，随时可被打断反向零跳变）。
  void dismiss({required bool reduceMotion}) {
    if (!_isOpen && _expandController.value <= 0.001) return;
    _isOpen = false;
    _pinnedOpen = false;
    _dragging = false;
    _trackingFinger = false;
    _inCancelZone = false;
    _dragStartGlobal = null;
    // 立刻停掉放大镜偏置追踪，防止收起瞬间或 reduceMotion 下残留短时 Ticker。
    _lensOffsetTracker.stop();

    _syncVisibilityNotifiers();
    AppMotion.animateSpring(
      _lensStrengthController,
      spring: AppMotion.exit,
      to: 0.0,
      reduceMotion: reduceMotion,
    );
    AppMotion.animateSpring(
      _expandController,
      spring: AppMotion.exit,
      to: 0.0,
      reduceMotion: reduceMotion,
    );
    notifyListeners();
  }

  /// 学期切换等场景同步强清标尺，不留残留 Ticker。
  void resetImmediately() {
    _isOpen = false;
    _pinnedOpen = false;
    _dragging = false;
    _trackingFinger = false;
    _inCancelZone = false;
    _dragStartGlobal = null;
    _dockSnapshot = null;
    _expandController.stop();
    _expandController.value = 0.0;
    _lensOffsetTracker.stop();
    _lensOffsetTracker.jumpTo(0.0);
    _lensStrengthController.stop();
    _lensStrengthController.value = 0.0;
    _syncVisibilityNotifiers();
    notifyListeners();
  }

  void _retargetLens(double newAnchor, {required bool reduceMotion}) {
    final currentLens = lensWeek;
    final prevVelocity = _lensOffsetTracker.velocity;
    _fingerWeek = newAnchor;
    if (reduceMotion) {
      _lensOffsetTracker.jumpTo(0.0);
      return;
    }
    final offset = currentLens - newAnchor;
    _lensOffsetTracker.jumpTo(offset);
    _lensOffsetTracker.animateTo(0.0, velocity: prevVelocity);
  }

  void _commitWeekChange(int week, {required bool playTick}) {
    _activeWeek = week;
    if (playTick) {
      AppHaptics.tick();
    }
    onJumpToWeek(week);
  }

  void _syncActiveWeekFromLens() {
    if (!_isOpen || !_dragging || !_trackingFinger || _inCancelZone) return;
    final crossed = lensWeek.round().clamp(1, _totalWeeks);
    if (crossed != _activeWeek) {
      _commitWeekChange(crossed, playTick: true);
    }
  }

  void _handleLensOffsetTick() {
    if (!_isOpen || !_dragging || !_trackingFinger || _inCancelZone) return;
    final prev = _activeWeek;
    _syncActiveWeekFromLens();
    if (_activeWeek != prev) {
      notifyListeners();
    }
  }

  void _handleExpandTick() {
    _syncVisibilityNotifiers();
  }

  void _handleExpandStatus(AnimationStatus status) {
    if (!_isOpen &&
        _expandController.value <= 0.001 &&
        !_expandController.isAnimating) {
      _lensOffsetTracker.stop();
      _lensStrengthController.stop();
      _lensStrengthController.value = 0.0;
      _syncVisibilityNotifiers();
    }
  }

  void _syncVisibilityNotifiers() {
    if (openNotifier.value != _isOpen) {
      openNotifier.value = _isOpen;
    }
    final visible = _isOpen || _expandController.value > 0.001;
    if (visibleNotifier.value != visible) {
      visibleNotifier.value = visible;
    }
  }

  @override
  void dispose() {
    _expandController.removeListener(_handleExpandTick);
    _expandController.removeStatusListener(_handleExpandStatus);
    _lensOffsetTracker.removeListener(_handleLensOffsetTick);
    _expandController.dispose();
    _lensOffsetTracker.dispose();
    _lensStrengthController.dispose();
    visibleNotifier.dispose();
    openNotifier.dispose();
    super.dispose();
  }
}

/// 周标尺路由级浮层：让悬浮底栏在原地从 `192×56` 伸展为 `(屏宽-32)×96`，
/// 底栏双段胶囊原地向两侧伸展为标尺，上方 16 dp 悬浮跟随气泡；不触动 `Scaffold.bottomNavigationBar` 占位高度。
class WeekRulerOverlay extends StatelessWidget {
  final WeekRulerController controller;
  final int totalWeeks;
  final int? currentWeek;
  final DateTime? semesterStart;
  final List<int> weekCourseCounts;
  final DateTime now;

  const WeekRulerOverlay({
    super.key,
    required this.controller,
    required this.totalWeeks,
    required this.currentWeek,
    required this.semesterStart,
    required this.weekCourseCounts,
    required this.now,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final media = MediaQuery.of(context);
    final safeBottom = media.padding.bottom;
    final reduceMotion = AppMotion.reduceMotion(context);
    final glassMode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: LiquidGlassVariant.regularRuler,
    );
    final isGlass = glassMode != LiquidGlassRenderMode.accessibilitySolid;

    final overlay = Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final screenSize = Size(
            constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : media.size.width,
            constraints.maxHeight.isFinite
                ? constraints.maxHeight
                : media.size.height,
          );
          if (screenSize.width <= 0.0 || screenSize.height <= 0.0) {
            return const SizedBox.shrink();
          }
          controller.updateOverlaySize(screenSize);

          final rulerLeft = math.min(
            kRulerHorizontalMargin,
            screenSize.width * 0.5,
          );
          final rulerRight = math.max(
            rulerLeft + 1.0,
            screenSize.width - rulerLeft,
          );
          final rulerWidth = rulerRight - rulerLeft;
          final maxDockLeft = math.max(rulerLeft, screenSize.width - rulerLeft);
          final dockLeft = ((screenSize.width - ScheduleBottomBar.dockWidth) * 0.5)
              .clamp(rulerLeft, maxDockLeft)
              .toDouble();
          final dockRight = dockLeft + ScheduleBottomBar.dockWidth;
          final bottomAnchor = safeBottom + ScheduleBottomBar.bottomMargin;
          final maxCount = weekCourseCounts.isEmpty
              ? 0
              : weekCourseCounts.reduce(math.max);

          return AnimatedBuilder(
            animation: controller.paintListenable,
            builder: (context, _) {
              final t = controller.expandProgress;
              final c = controller.clampedExpand;
              if (c <= 0.001 && !controller.isOpen) {
                return const SizedBox.shrink();
              }

              final minLeftBound = math.min(8.0, rulerLeft);
              final l = ui
                  .lerpDouble(dockLeft, rulerLeft, t)!
                  .clamp(
                    minLeftBound,
                    math.max(minLeftBound, dockLeft + 12.0),
                  )
                  .toDouble();
              final maxRightBound = math.max(
                l + 1.0,
                screenSize.width - minLeftBound,
              );
              final minRightBound = math.min(maxRightBound, dockRight - 12.0);
              final r = ui
                  .lerpDouble(dockRight, rulerRight, t)!
                  .clamp(
                    minRightBound,
                    maxRightBound,
                  )
                  .toDouble();
              final h = ui
                  .lerpDouble(ScheduleBottomBar.dockHeight, kRulerHeight, t)!
                  .clamp(ScheduleBottomBar.dockHeight, kRulerHeight + 14.0);
              final contentOut = 1.0 - morphSegment(c, 0.0, 0.30);

              final lensWeek = controller.lensWeek;
              final lensStrength = controller.lensStrength;
              final inCancelZone = controller.inCancelZone;
              final displayWeek = inCancelZone
                  ? controller.originWeek
                  : lensWeek.round().clamp(1, math.max(1, totalWeeks)).toInt();
              final bubbleIn = reduceMotion
                  ? (lensStrength > 0.1 && c > 0.3 ? 1.0 : 0.0)
                  : Curves.easeOutCubic.transform(morphSegment(c, 0.35, 0.90)) *
                      lensStrength;

              // 气泡与鱼眼位置始终直接读取连续弹簧 lensWeek，进入 140 dp 取消区时平滑滑回 originWeek。
              final bubbleX = rulerLeft +
                  rulerWeekToX(
                    week: lensWeek,
                    totalWeeks: totalWeeks,
                    width: rulerWidth,
                  );
              final bubbleWidth = math.min(
                inCancelZone ? 176.0 : 156.0,
                math.max(80.0, screenSize.width - 24.0),
              );
              const bubbleHeight = 60.0;
              final bubbleLeft = (bubbleX - bubbleWidth * 0.5)
                  .clamp(
                    12.0,
                    math.max(12.0, screenSize.width - 12.0 - bubbleWidth),
                  )
                  .toDouble();
              final bubbleBottom = bottomAnchor +
                  kRulerHeight +
                  kRulerBubbleGap -
                  14.0 * (1.0 - bubbleIn);

              final activeWeek = controller.activeWeek
                  .clamp(1, math.max(1, totalWeeks))
                  .toInt();
              final canIncrease = activeWeek < totalWeeks;
              final canDecrease = activeWeek > 1;
              final canTapBackdrop =
                  controller.isPinnedOpen && !controller.isDragging;

              return Stack(
                fit: StackFit.expand,
                children: [
                  // 标尺打开期间用 opaque 拦截背景空白处所有手势，杜绝横滑翻周/滚动/长按卡片穿透；
                  // 始终固定占槽避免拖动开始时移槽重建打断 _ImmediateRulerDragRecognizer。
                  Positioned.fill(
                    key: const ValueKey('week-ruler-backdrop-slot'),
                    child: IgnorePointer(
                      ignoring: !controller.isOpen,
                      child: ExcludeSemantics(
                        excluding: !canTapBackdrop,
                        child: Semantics(
                          button: true,
                          label: '关闭周标尺',
                          onTap: canTapBackdrop
                              ? () => controller.dismiss(
                                    reduceMotion: reduceMotion,
                                  )
                              : null,
                          child: GestureDetector(
                            key: const Key('week-ruler-backdrop'),
                            behavior: HitTestBehavior.opaque,
                            onTap: canTapBackdrop
                                ? () => controller.dismiss(
                                      reduceMotion: reduceMotion,
                                    )
                                : null,
                            onLongPress: canTapBackdrop ? () {} : null,
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 原地伸展的底栏 → 周标尺容器（统一 .regularRuler 液态玻璃，无底部不透明遮罩）
                  Positioned(
                    key: const ValueKey('week-ruler-bar-slot'),
                    left: l,
                    width: math.max(0.0, r - l),
                    bottom: bottomAnchor,
                    height: h,
                    child: Semantics(
                      slider: true,
                      label: '周标尺',
                      value: '第 $activeWeek 周',
                      increasedValue:
                          canIncrease ? '第 ${activeWeek + 1} 周' : null,
                      decreasedValue:
                          canDecrease ? '第 ${activeWeek - 1} 周' : null,
                      onIncrease: canIncrease
                          ? () =>
                              controller.stepWeek(1, reduceMotion: reduceMotion)
                          : null,
                      onDecrease: canDecrease
                          ? () => controller.stepWeek(
                                -1,
                                reduceMotion: reduceMotion,
                              )
                          : null,
                      child: RawGestureDetector(
                        key: const Key('week-ruler-bar'),
                        behavior: HitTestBehavior.opaque,
                        gestures: <Type, GestureRecognizerFactory>{
                          _ImmediateRulerDragRecognizer:
                              GestureRecognizerFactoryWithHandlers<
                                  _ImmediateRulerDragRecognizer>(
                            _ImmediateRulerDragRecognizer.new,
                            (instance) {
                              instance.enabled = controller.isPinnedOpen;
                              instance.onDown = (globalPos) =>
                                  controller.beginPinnedDrag(
                                    fingerGlobalPos: globalPos,
                                    screenSize: screenSize,
                                    reduceMotion: reduceMotion,
                                  );
                              instance.onMove = (globalPos) =>
                                  controller.updateDrag(
                                    globalPos,
                                    screenSize: screenSize,
                                    safeBottom: safeBottom,
                                    reduceMotion: reduceMotion,
                                  );
                              instance.onUp = () => controller.endDrag(
                                    reduceMotion: reduceMotion,
                                  );
                              instance.onCancel = () => controller.cancelDrag(
                                    reduceMotion: reduceMotion,
                                  );
                            },
                          ),
                        },
                        child: LiquidGlassSurface(
                          variant: LiquidGlassVariant.regularRuler,
                          borderRadius: BorderRadius.circular(28),
                          grouped: true,
                          child: Stack(
                            children: [
                              // 底栏原内容在 0 -> 0.30 原地淡出（严格对齐打开瞬间底栏快照）
                              if (contentOut > 0.002)
                                Positioned(
                                  left: dockLeft - l,
                                  bottom: 0,
                                  width: ScheduleBottomBar.dockWidth,
                                  height: ScheduleBottomBar.dockHeight,
                                  child: IgnorePointer(
                                    child: Opacity(
                                      opacity: contentOut,
                                      child: _MorphingDockGhost(
                                        currentWeek: currentWeek,
                                        selectedWeek: controller.activeWeek,
                                        now: now,
                                        snapshot: controller.dockSnapshot,
                                      ),
                                    ),
                                  ),
                                ),
                              // 标尺竖条与刻度标签
                              if (c > 0.05)
                                Positioned(
                                  left: rulerLeft - l,
                                  bottom: 0,
                                  width: rulerWidth,
                                  height: kRulerHeight,
                                  child: CustomPaint(
                                    key: const Key('week-ruler-bars-canvas'),
                                    painter: _WeekRulerBarsPainter(
                                      totalWeeks: math.max(1, totalWeeks),
                                      currentWeek: currentWeek,
                                      originWeek: controller.originWeek,
                                      activeWeek: activeWeek,
                                      courseCounts: weekCourseCounts,
                                      maxCourseCount: maxCount,
                                      expandProgress: c,
                                      focusWeek: lensWeek,
                                      lensStrength: lensStrength,
                                      colorScheme: scheme,
                                      isDark: isDark,
                                      isGlass: isGlass,
                                      useStagger: !reduceMotion,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  // 手指上方 16 dp 悬浮气泡（正常显示「第 N 周 / 日期 · K 门课」，上移 140 dp 显示「松手回到第 N 周」）
                  if (bubbleIn > 0.005)
                    Positioned(
                      key: const ValueKey('week-ruler-bubble-slot'),
                      left: bubbleLeft,
                      bottom: bubbleBottom,
                      width: bubbleWidth,
                      height: bubbleHeight,
                      child: IgnorePointer(
                        child: Transform.scale(
                          scale: 0.6 + 0.4 * bubbleIn,
                          alignment: Alignment(
                            (((bubbleX - bubbleLeft) / bubbleWidth) * 2.0 - 1.0)
                                .clamp(-1.0, 1.0),
                            1.5,
                          ),
                          child: _WeekRulerBubble(
                            week: displayWeek,
                            originWeek: controller.originWeek,
                            inCancelZone: inCancelZone,
                            semesterStart: semesterStart,
                            courseCount: displayWeek >= 1 &&
                                    displayWeek <= weekCourseCounts.length
                                ? weekCourseCounts[displayWeek - 1]
                                : 0,
                            reduceMotion: reduceMotion,
                            intensity: bubbleIn.clamp(0.0, 1.0),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          );
        },
      ),
    );

    return BackdropGroup(
      backdropKey: controller.backdropKey,
      child: overlay,
    );
  }
}

/// 标尺展开前 30% 时在伸缩胶囊内淡出的底栏双段快照，严格同步打开瞬间的指示器进度与双段文案。
class _MorphingDockGhost extends StatelessWidget {
  final int? currentWeek;
  final int selectedWeek;
  final DateTime now;
  final RulerDockSnapshot? snapshot;

  const _MorphingDockGhost({
    required this.currentWeek,
    required this.selectedWeek,
    required this.now,
    required this.snapshot,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final zoomProgress = snapshot?.zoomProgress ?? 0.0;
    final wasZoomed = snapshot?.wasZoomed ?? false;
    final onToday = zoomProgress.clamp(0.0, 1.0) >= 0.5;
    final dir = wasZoomed
        ? BackToCurrentDirection.none
        : backToCurrentDirection(
            currentWeek: currentWeek,
            selectedWeek: selectedWeek,
          );
    final isReturn = dir != BackToCurrentDirection.none;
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
    final unselectedFg = isGlass
        ? scheme.onSurface.withValues(alpha: isDark ? 0.90 : 0.86)
        : scheme.onSurfaceVariant;
    final textShadows = isGlass
        ? [
            Shadow(
              color: (isDark ? Colors.black : Colors.white)
                  .withValues(alpha: isDark ? 0.72 : 0.86),
              blurRadius: 6,
              offset: Offset(0, isDark ? 1.0 : 0.5),
            ),
          ]
        : null;
    final scheduleFg = !onToday ? scheme.primary : unselectedFg;
    final todayFg = onToday ? scheme.primary : unselectedFg;
    final scheduleIcon = isReturn
        ? (dir == BackToCurrentDirection.right
            ? Icons.arrow_forward_rounded
            : Icons.arrow_back_rounded)
        : (!onToday
            ? Icons.calendar_view_week_rounded
            : Icons.calendar_view_week_outlined);
    final geom = computeDockIndicatorGeometry(
      progress: zoomProgress,
      inset: 4.0,
      segmentWidth: ScheduleBottomBar.segmentWidth,
      maxSquish: 6.0,
    );
    final todayLabel = snapshot?.alternateWeekdayLabel ?? '今日';
    final todayDay = snapshot?.todayIconDay ?? now.day;

    return Stack(
      key: const Key('week-ruler-dock-ghost'),
      children: [
        Positioned(
          left: geom.left,
          top: 4,
          width: geom.width,
          height: ScheduleBottomBar.segmentHeight,
          child: DecoratedBox(
            key: const Key('week-ruler-dock-ghost-indicator'),
            decoration: indicatorDecoration,
          ),
        ),
        Positioned.fill(
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Row(
              children: [
                SizedBox(
                  width: ScheduleBottomBar.segmentWidth,
                  height: ScheduleBottomBar.segmentHeight,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          scheduleIcon,
                          size: 18,
                          color: scheduleFg,
                          shadows: textShadows,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          isReturn ? '回本周' : '课表',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontSize: 14,
                            height: 1.15,
                            color: scheduleFg,
                            fontWeight: !onToday || isReturn
                                ? FontWeight.w600
                                : FontWeight.w500,
                            shadows: textShadows,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: ScheduleBottomBar.segmentWidth,
                  height: ScheduleBottomBar.segmentHeight,
                  child: Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TodayCalendarIcon(
                          day: todayDay,
                          filled: onToday,
                          color: todayFg,
                          onFilledColor: scheme.onPrimary,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          todayLabel,
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontSize: 14,
                            height: 1.15,
                            color: todayFg,
                            fontWeight:
                                onToday ? FontWeight.w600 : FontWeight.w500,
                            shadows: textShadows,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 标尺上方悬浮气泡：支持周数数字滚动切换与上移 140 dp 取消提示。
///
/// 采用统一 `.regularRuler` 液态玻璃材质并通过 [intensity] 驱动入退场，
/// 避免在 `BackdropFilter` 外层包裹局部 `Opacity` saveLayer 隔离背景采样。
class _WeekRulerBubble extends StatelessWidget {
  final int week;
  final int originWeek;
  final bool inCancelZone;
  final DateTime? semesterStart;
  final int courseCount;
  final bool reduceMotion;
  final double intensity;

  const _WeekRulerBubble({
    required this.week,
    required this.originWeek,
    required this.inCancelZone,
    required this.semesterStart,
    required this.courseCount,
    required this.reduceMotion,
    required this.intensity,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final glassMode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: LiquidGlassVariant.regularRuler,
    );
    final isGlass = glassMode != LiquidGlassRenderMode.accessibilitySolid;
    final titleColor = scheme.onSurface;
    final subtitleColor = isGlass
        ? (isDark ? const Color(0xFFC6D4EC) : const Color(0xFF2E3B52))
        : scheme.onSurfaceVariant;
    final textShadows = isGlass
        ? [
            Shadow(
              color: (isDark ? Colors.black : Colors.white)
                  .withValues(alpha: isDark ? 0.68 : 0.85),
              blurRadius: 5,
              offset: Offset(0, isDark ? 1.0 : 0.5),
            ),
          ]
        : null;

    final dateRange = formatWeekDateRange(semesterStart, week);
    final subtitle = dateRange != null
        ? '$dateRange · $courseCount 门课'
        : '$courseCount 门课';

    return KeyedSubtree(
      key: const Key('week-ruler-bubble'),
      child: LiquidGlassSurface(
        variant: LiquidGlassVariant.regularRuler,
        borderRadius: BorderRadius.circular(20),
        grouped: true,
        intensity: intensity,
        child: Opacity(
          opacity: intensity.clamp(0.0, 1.0),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: inCancelZone
                  ? Text(
                      '松手回到第 $originWeek 周',
                      key: const Key('week-ruler-cancel-text'),
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                        color: titleColor,
                        shadows: textShadows,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _RollingBubbleWeekTitle(
                          week: week,
                          color: titleColor,
                          shadows: textShadows,
                          reduceMotion: reduceMotion,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          key: const Key('week-ruler-bubble-subtitle'),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.2,
                            fontWeight:
                                isGlass ? FontWeight.w600 : FontWeight.w500,
                            color: subtitleColor,
                            shadows: textShadows,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 标尺气泡里的滚动周数标题：数字平滑垂直滚动，停稳时输出单一完整文本 `第 N 周`。
class _RollingBubbleWeekTitle extends StatelessWidget {
  final int week;
  final Color color;
  final List<Shadow>? shadows;
  final bool reduceMotion;

  const _RollingBubbleWeekTitle({
    required this.week,
    required this.color,
    required this.shadows,
    required this.reduceMotion,
  });

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 19,
      height: 1.2,
      fontWeight: FontWeight.w700,
      color: color,
      shadows: shadows,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    if (reduceMotion) {
      return Text(
        '第 $week 周',
        key: const Key('week-ruler-bubble-title'),
        maxLines: 1,
        softWrap: false,
        style: style,
      );
    }
    return SpringValueBuilder(
      target: week.toDouble(),
      spring: AppMotion.track,
      builder: (context, value, _) {
        final nearest = value.round();
        if ((value - nearest).abs() < 0.02) {
          return Text(
            '第 $nearest 周',
            key: const Key('week-ruler-bubble-title'),
            maxLines: 1,
            softWrap: false,
            style: style,
          );
        }
        final lower = value.floor();
        final upper = lower + 1;
        final fraction = (value - lower).clamp(0.0, 1.0);
        return Semantics(
          label: '第 $week 周',
          excludeSemantics: true,
          child: Row(
            key: const Key('week-ruler-bubble-title-rolling'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('第 ', style: style),
              ClipRect(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(opacity: 0.0, child: Text('$upper', style: style)),
                    FractionalTranslation(
                      translation: Offset(0, -fraction),
                      child: Opacity(
                        opacity: (1.0 - fraction).clamp(0.0, 1.0),
                        child: Text('$lower', style: style),
                      ),
                    ),
                    FractionalTranslation(
                      translation: Offset(0, 1.0 - fraction),
                      child: Opacity(
                        opacity: fraction,
                        child: Text('$upper', style: style),
                      ),
                    ),
                  ],
                ),
              ),
              Text(' 周', style: style),
            ],
          ),
        );
      },
    );
  }
}

/// 绘制周标尺全部圆头竖条、鱼眼起伏与避让当前周的刻度标签（纯 Canvas，零子树重建）。
class _WeekRulerBarsPainter extends CustomPainter {
  final int totalWeeks;
  final int? currentWeek;
  final int originWeek;
  final int activeWeek;
  final List<int> courseCounts;
  final int maxCourseCount;
  final double expandProgress;
  final double focusWeek;
  final double lensStrength;
  final ColorScheme colorScheme;
  final bool isDark;
  final bool isGlass;
  final bool useStagger;

  const _WeekRulerBarsPainter({
    required this.totalWeeks,
    required this.currentWeek,
    required this.originWeek,
    required this.activeWeek,
    required this.courseCounts,
    required this.maxCourseCount,
    required this.expandProgress,
    required this.focusWeek,
    required this.lensStrength,
    required this.colorScheme,
    required this.isDark,
    required this.isGlass,
    required this.useStagger,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final baseY = size.height - 26.0;
    final focusedInt = focusWeek.round().clamp(1, totalWeeks);
    final labelAlpha = morphSegment(expandProgress, 0.55, 0.95);
    final paint = Paint()..style = PaintingStyle.fill;
    final glassInk = isDark ? const Color(0xFFE2ECFC) : const Color(0xFF182033);
    final glassTickColor =
        isDark ? const Color(0xFFD5E1F6) : const Color(0xFF243047);

    for (var w = 1; w <= totalWeeks; w++) {
      final count = w <= courseCounts.length ? courseCounts[w - 1] : 0;
      final bar = computeRulerBarGeometry(
        week: w,
        totalWeeks: totalWeeks,
        originWeek: originWeek,
        courseCount: count,
        maxCourseCount: maxCourseCount,
        expandProgress: expandProgress,
        focusWeek: focusWeek,
        lensStrength: lensStrength,
        rulerWidth: size.width,
        useStagger: useStagger,
      );

      if (bar.grow > 0.0 && bar.height > 0.0) {
        final isFocused = (w == focusedInt && lensStrength > 0.3) ||
            (lensStrength <= 0.3 && w == activeWeek);
        final Color barColor;
        if (isFocused) {
          barColor = w == currentWeek
              ? colorScheme.primary
              : Color.lerp(
                  isGlass ? glassTickColor : colorScheme.onSurfaceVariant,
                  colorScheme.onSurface,
                  lensStrength > 0.3 ? lensStrength : 0.85,
                )!;
        } else if (w == currentWeek) {
          barColor = colorScheme.primary;
        } else if (currentWeek != null && w < currentWeek!) {
          barColor = isGlass
              ? glassInk.withValues(alpha: isDark ? 0.34 : 0.36)
              : colorScheme.onSurfaceVariant.withValues(alpha: 0.34);
        } else {
          barColor = isGlass
              ? glassInk.withValues(alpha: isDark ? 0.52 : 0.56)
              : colorScheme.onSurfaceVariant.withValues(alpha: 0.60);
        }

        paint.color = barColor;
        final rect = Rect.fromLTWH(
          bar.x - bar.width * 0.5,
          baseY - bar.height,
          bar.width,
          bar.height,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(bar.width * 0.5)),
          paint,
        );
      }

      if (labelAlpha > 0.005 &&
          shouldShowRulerTickLabel(
            week: w,
            totalWeeks: totalWeeks,
            currentWeek: currentWeek,
          )) {
        final isCurrent = w == currentWeek;
        final tickBaseColor = isCurrent
            ? colorScheme.primary
            : (isGlass ? glassTickColor : colorScheme.onSurfaceVariant);
        final tickShadows = isGlass
            ? [
                Shadow(
                  color: (isDark ? Colors.black : Colors.white).withValues(
                    alpha: (isDark ? 0.70 : 0.85) * labelAlpha,
                  ),
                  blurRadius: 3,
                  offset: Offset(0, isDark ? 1.0 : 0.5),
                ),
              ]
            : null;
        final painter = TextPainter(
          text: TextSpan(
            text: '$w',
            style: TextStyle(
              fontSize: 11,
              height: 1.15,
              fontWeight: isCurrent
                  ? FontWeight.w700
                  : (isGlass ? FontWeight.w600 : FontWeight.w500),
              color: tickBaseColor.withValues(alpha: labelAlpha),
              shadows: tickShadows,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(canvas, Offset(bar.x - painter.width * 0.5, baseY + 5.0));
        painter.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(_WeekRulerBarsPainter old) =>
      totalWeeks != old.totalWeeks ||
      currentWeek != old.currentWeek ||
      originWeek != old.originWeek ||
      activeWeek != old.activeWeek ||
      maxCourseCount != old.maxCourseCount ||
      expandProgress != old.expandProgress ||
      focusWeek != old.focusWeek ||
      lensStrength != old.lensStrength ||
      colorScheme != old.colorScheme ||
      isDark != old.isDark ||
      isGlass != old.isGlass ||
      useStagger != old.useStagger ||
      !identical(courseCounts, old.courseCounts);
}

/// 零死区标尺拖拽识别器：在保持展开态下按下瞬间申请赢得手势竞技场，
/// 在 `acceptGesture` 时同步回调 `onDown`，消除 `PanGestureRecognizer` 默认 36 dp
/// 起拖死区，使轻点与 1–2 周小幅拖拽都丝滑响应，同时在禁用或取消时彻底清理指针状态。
class _ImmediateRulerDragRecognizer extends OneSequenceGestureRecognizer {
  bool _enabled = false;
  ValueChanged<Offset>? onDown;
  ValueChanged<Offset>? onMove;
  VoidCallback? onUp;
  VoidCallback? onCancel;

  int? _activePointer;
  Offset? _downPosition;
  bool _accepted = false;

  bool get enabled => _enabled;
  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!_enabled && _activePointer != null) {
      final pointer = _activePointer!;
      _resetState();
      stopTrackingPointer(pointer);
    }
  }

  @override
  String get debugDescription => 'immediate ruler drag';

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (!_enabled || _activePointer != null) return false;
    final buttons = event.buttons;
    if (buttons != 0 && buttons != kPrimaryButton) return false;
    return super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _activePointer = event.pointer;
    _downPosition = event.position;
    _accepted = false;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
  }

  @override
  void acceptGesture(int pointer) {
    super.acceptGesture(pointer);
    if (pointer != _activePointer || _accepted || !_enabled) return;
    _accepted = true;
    final pos = _downPosition;
    if (pos != null && onDown != null) {
      invokeCallback<void>('onDown', () => onDown!(pos));
    }
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (event is PointerMoveEvent) {
      if (_accepted && onMove != null) {
        invokeCallback<void>('onMove', () => onMove!(event.position));
      }
    } else if (event is PointerUpEvent) {
      final wasAccepted = _accepted;
      _resetState();
      stopTrackingPointer(event.pointer);
      if (wasAccepted && onUp != null) {
        invokeCallback<void>('onUp', onUp!);
      }
    } else if (event is PointerCancelEvent) {
      final wasAccepted = _accepted;
      _resetState();
      stopTrackingPointer(event.pointer);
      if (wasAccepted && onCancel != null) {
        invokeCallback<void>('onCancel', onCancel!);
      }
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (pointer == _activePointer) {
      final wasAccepted = _accepted;
      _resetState();
      stopTrackingPointer(pointer);
      if (wasAccepted && onCancel != null) {
        invokeCallback<void>('onCancel', onCancel!);
      }
    }
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    if (pointer == _activePointer) {
      _resetState();
    }
  }

  @override
  void dispose() {
    _resetState();
    super.dispose();
  }

  void _resetState() {
    _activePointer = null;
    _downPosition = null;
    _accepted = false;
  }
}
