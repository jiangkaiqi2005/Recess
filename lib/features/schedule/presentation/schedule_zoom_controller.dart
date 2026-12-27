import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/features/schedule/domain/today_zoom_math.dart';

/// 周视图纵向滚动绑定：供 [ScheduleZoomController] 在单日态跨周同步纵向滚动位置
/// 以及在进入今天时把当前时刻自动滚到可视区上三分之一处。
class WeekVerticalScrollBinding {
  final double? Function() readOffset;
  final void Function(double offset) jumpToOffset;
  final bool Function({required bool animate, required bool reduceMotion})
      scrollToCurrentTime;

  const WeekVerticalScrollBinding({
    required this.readOffset,
    required this.jumpToOffset,
    required this.scrollToCurrentTime,
  });
}

/// 整周放大到单日（「今日」视图）的单一真相数据源控制器（对应规格 §4.3 & §4.1）。
///
/// 仅维护两个核心连续数值：
/// - `zoom`（0.0 = 整周，1.0 = 单日）：同时驱动七列几何、卡片双版淡入淡出、圆角、
///   顶栏标题过渡以及底栏选中指示器（保证任意帧指示器与 `zoom` 零误差）；
/// - `day`（0.0 .. totalWeeks * 7 - 1，从学期第 1 天起算的连续天数）：单日态横向位置
///   唯一真相数，由此纯函数推导每页 `focus` 与外层 `PageView` 连续页码。
/// - 另在「非当前周点击『今日』」与「跨周回今天」时使用 `_pageSlideController` 并行驱动
///   相邻页滑入当前周，确保目标天全程锚定今天，顶栏与底栏绝不中途闪现无关星期。
class ScheduleZoomController {
  final AnimationController _zoomController;
  final AnimationController _dayController;
  final AnimationController _pageSlideController;

  /// 外部观察器（测试或诊断用），同步 clamped 后的 zoom 进度。
  ValueNotifier<double>? externalIndicatorProgress;

  /// 当 `day` 或跨周滑入变化时，同步外层 `PageView` 连续页码与当前查看周。
  final void Function(double continuousPage, int focusedWeek) onSyncPage;

  /// 仅在用户手指横向拖动/甩动单日跨天时回调（程序切天/点击绝不触发）。
  final VoidCallback onUserDayTick;

  int _totalWeeks;
  String? _semesterId;
  double _targetZoom = 0.0;
  bool _disposed = false;
  bool _suppressPageSync = false;
  bool _syncingVerticalScroll = false;
  bool _isProgrammaticPageSlide = false;
  bool _syncPageDuringExit = false;
  bool _clampingNegativeRebound = false;
  bool _scrollToNowFrameScheduled = false;

  // 单日横向拖动手势状态
  bool _dayDragging = false;
  double _rawDragDay = 0.0;
  int? _dragLastTickDay;
  int? _dragStartSettledDay;

  // 底栏指示器拖动手势状态
  bool _dockDragging = false;
  bool _dockBlockedNoCurrentWeek = false;
  double _dockBlockedAccumulatedDelta = 0.0;
  bool _dockStartedFromWeek = false;
  int? _dockTodayDayIndex;

  // 单日态跨周共享的纵向滚动偏移与待执行的「进入今天滚到当前时刻」请求
  double? _sharedVerticalOffset;
  int? _pendingScrollToNowWeek;
  bool _pendingScrollToNowReduceMotion = false;
  final Map<int, WeekVerticalScrollBinding> _scrollBindings =
      <int, WeekVerticalScrollBinding>{};

  /// 离散布尔状态：仅在切换时通知，确保缩放/切天过程中零逐帧重建。
  final ValueNotifier<bool> isZoomedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> mountNarrowNotifier = ValueNotifier<bool>(true);
  final Map<int, List<ValueNotifier<bool>>> _mountWideByPage =
      <int, List<ValueNotifier<bool>>>{};
  final Map<int, int> _pageRefCounts = <int, int>{};

  /// 供 `FadeTransition` 直接消费的派生动画（零额外 Ticker、零 Widget 重建）。
  late final Animation<double> narrowOpacityAnimation = _MappedZoomAnimation(
    parent: _zoomController,
    mapper: computeNarrowCardOpacity,
  );
  late final Animation<double> wideOpacityAnimation = _MappedZoomAnimation(
    parent: _zoomController,
    mapper: computeWideCardOpacity,
  );

  /// 合并的只读重绘/重排通知源，供 `CustomMultiChildLayout`、星期条与标题监听。
  late final Listenable repaintListenable = Listenable.merge([
    _zoomController,
    _dayController,
  ]);

  ScheduleZoomController({
    required TickerProvider vsync,
    required int totalWeeks,
    required this.onSyncPage,
    required this.onUserDayTick,
    this.externalIndicatorProgress,
  })  : _totalWeeks = totalWeeks < 1 ? 1 : totalWeeks,
        _zoomController = AnimationController.unbounded(
          vsync: vsync,
          value: 0.0,
        ),
        _dayController = AnimationController.unbounded(
          vsync: vsync,
          value: 0.0,
        ),
        _pageSlideController = AnimationController.unbounded(
          vsync: vsync,
          value: 0.0,
        ) {
    _zoomController.addListener(_handleZoomChanged);
    _zoomController.addStatusListener(_handleZoomStatusChanged);
    _dayController.addListener(_handleDayChanged);
    _dayController.addStatusListener(_handleDayOrSlideStatusChanged);
    _pageSlideController.addListener(_handlePageSlideChanged);
    _pageSlideController.addStatusListener(_handleDayOrSlideStatusChanged);
  }

  /// 原始连续缩放值（含 `fling` 轻微过冲，供底栏指示器弹性形变读取）。
  double get zoom => _zoomController.value;

  /// 钳制在 `[0.0, 1.0]` 的缩放进度。
  double get clampedZoom => _zoomController.value.clamp(0.0, 1.0);

  /// 直接暴露给底栏指示器与卡片渲染层监听的单一 `zoom` 源。
  Animation<double> get zoomListenable => _zoomController;

  /// 连续天数（0 = 第 1 周周一，含首尾周橡皮筋偏移）。
  double get day => _dayController.value;

  int get _maxDay => maxContinuousDayIndex(_totalWeeks);

  /// 逻辑上是否处于单日态（或正在放大/拖动中）。
  bool get isZoomed => isZoomedNotifier.value;

  /// 底栏拖动期间是否处于「无当前周禁止进入单日」拦截态（松手前读取）。
  bool get isDockDragBlockedNoCurrentWeek => _dockBlockedNoCurrentWeek;

  /// 当前聚焦的合法整数天索引 `[0, totalWeeks * 7 - 1]`。
  int get focusedDayIndex => _dayController.value.round().clamp(0, _maxDay);

  /// 当前聚焦天所属的 1-based 周次。
  int get focusedWeek => focusedDayIndex ~/ 7 + 1;

  /// 当前聚焦天所属的 1-based 星期（1=周一 .. 7=周日）。
  int get focusedWeekday => focusedDayIndex % 7 + 1;

  /// 由连续天数（或跨周滑入动画）推导的外层 `PageView` 连续页码（0-based）。
  double get page {
    if (_isProgrammaticPageSlide) {
      return _pageSlideController.value.clamp(
        0.0,
        (_totalWeeks - 1).toDouble(),
      );
    }
    return computeContinuousDayPage(
      day: _dayController.value,
      totalWeeks: _totalWeeks,
    );
  }

  /// 由连续天数推导第 [pageIndex] 页（0-based）的连续 `focus` 列位置。
  double focusForPage(int pageIndex) => computeFocusForPage(
        day: _dayController.value,
        pageIndex: pageIndex,
        totalWeeks: _totalWeeks,
      );

  /// 单日态跨周共享的纵向滚动偏移；整周态时返回 `null`。
  double? get sharedVerticalOffset => isZoomed ? _sharedVerticalOffset : null;

  /// 登记一个周页实例对 [pageIndex] 的引用计数，防止同周切学期时旧页销毁提前释放新页通知器。
  void acquirePage(int pageIndex) {
    if (_disposed) return;
    _pageRefCounts[pageIndex] = (_pageRefCounts[pageIndex] ?? 0) + 1;
  }

  /// 获取第 [pageIndex] 页第 [columnIndex] 列（0..6）是否应挂载宽版卡片的离散通知器。
  ///
  /// 仅当 `clampedZoom > 0.40 && |columnIndex - focus| < 1.5` 布尔翻转时才触发通知，
  /// 保障缩放与切天过程中其他列零重建。
  ValueListenable<bool> mountWideFor(int pageIndex, int columnIndex) {
    final list = _mountWideByPage.putIfAbsent(pageIndex, () {
      final focus = focusForPage(pageIndex);
      final z = clampedZoom;
      return List<ValueNotifier<bool>>.generate(
        7,
        (col) => ValueNotifier<bool>(
          shouldMountWideCard(zoom: z, columnIndex: col, focus: focus),
        ),
        growable: false,
      );
    });
    return list[columnIndex];
  }

  /// 递减周页实例引用计数；仅当引用归零时释放并销毁对应的宽版挂载通知器。
  void releasePage(int pageIndex) {
    final current = _pageRefCounts[pageIndex];
    if (current == null) return;
    if (current > 1) {
      _pageRefCounts[pageIndex] = current - 1;
      return;
    }
    _pageRefCounts.remove(pageIndex);
    final list = _mountWideByPage.remove(pageIndex);
    if (list != null) {
      for (final notifier in list) {
        notifier.dispose();
      }
    }
  }

  /// 注册某周（1-based）的纵向滚动绑定，并在必要时立刻对齐跨周偏移或滚到当前时刻。
  void registerScrollBinding(int week, WeekVerticalScrollBinding binding) {
    if (_disposed) return;
    _scrollBindings[week] = binding;
    if (isZoomed && _sharedVerticalOffset != null) {
      _syncingVerticalScroll = true;
      try {
        binding.jumpToOffset(_sharedVerticalOffset!);
      } finally {
        _syncingVerticalScroll = false;
      }
    }
    if (_pendingScrollToNowWeek == week) {
      if (!_tryDispatchPendingScrollToNow()) {
        _scheduleScrollToNowFrame();
      }
    }
  }

  void unregisterScrollBinding(int week, WeekVerticalScrollBinding binding) {
    if (identical(_scrollBindings[week], binding)) {
      _scrollBindings.remove(week);
    }
  }

  /// 供 `WeekView` 在完成异步数据首帧构建后重试待执行的「进入今天滚到当前时刻」。
  void retryPendingScrollToNow(int week) {
    if (_disposed || _pendingScrollToNowWeek != week || !isZoomed) return;
    _scheduleScrollToNowFrame();
  }

  /// 单日态中某页发生纵向滚动时同步到其余已挂载的相邻周，保证跨周时间轴零跳动。
  void notifyUserVerticalScroll(int sourceWeek, double offset) {
    if (!isZoomed || _syncingVerticalScroll) return;
    _sharedVerticalOffset = offset;
    _syncingVerticalScroll = true;
    try {
      for (final entry in _scrollBindings.entries) {
        if (entry.key == sourceWeek) continue;
        entry.value.jumpToOffset(offset);
      }
    } finally {
      _syncingVerticalScroll = false;
    }
  }

  /// 同步当前学期信息（应在 provider 监听器中调用，避免在 `build()` 期间触发）：
  /// - 切换学期时静默退回整周；
  /// - 缩短总周数时安全夹紧连续天边界，并在下一帧同步 `PageView` 避免构建期副作用。
  void syncSemester({
    required String? semesterId,
    required int totalWeeks,
  }) {
    if (_disposed) return;
    final safeTotal = totalWeeks < 1 ? 1 : totalWeeks;
    final semesterChanged =
        _semesterId != null && semesterId != null && _semesterId != semesterId;
    _semesterId = semesterId;
    _totalWeeks = safeTotal;
    final clampedMax = _maxDay.toDouble();

    if (semesterChanged && (isZoomed || _zoomController.value > 0.001)) {
      _suppressPageSync = true;
      try {
        _stopProgrammaticPageSlide();
        _zoomController.stop();
        _dayController.stop();
        _targetZoom = 0.0;
        _syncPageDuringExit = false;
        _clampingNegativeRebound = false;
        _dockDragging = false;
        _dayDragging = false;
        _sharedVerticalOffset = null;
        _pendingScrollToNowWeek = null;
        _zoomController.value = 0.0;
        _dayController.value = _dayController.value.clamp(0.0, clampedMax);
      } finally {
        _suppressPageSync = false;
      }
      _updateDiscreteNotifiers();
      return;
    }

    var clamped = false;
    _suppressPageSync = true;
    try {
      if (_dayController.value > clampedMax) {
        _dayController.stop();
        _dayController.value = clampedMax;
        clamped = true;
      } else if (_dayController.value < 0.0 && !_dayDragging) {
        _dayController.stop();
        _dayController.value = 0.0;
        clamped = true;
      }
      if (_isProgrammaticPageSlide) {
        final maxPage = (_totalWeeks - 1).toDouble();
        if (_pageSlideController.value > maxPage) {
          _pageSlideController.stop();
          _pageSlideController.value = maxPage;
          clamped = true;
        }
      }
    } finally {
      _suppressPageSync = false;
    }

    if (clamped) {
      _updateWideNotifiers();
      if (isZoomed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_disposed || !isZoomed) return;
          onSyncPage(page, focusedWeek);
        });
      }
    }
  }

  /// 从整周或当前状态直接放大到指定连续天（点击星期条、或已在当前周点击「今日」）。
  void zoomToDay(
    int dayIndex, {
    required bool reduceMotion,
    SpringDescription? spring,
    double? velocity,
    bool scrollToNow = false,
  }) {
    final safeDay = dayIndex.clamp(0, _maxDay);
    final targetWeek = safeDay ~/ 7 + 1;
    _captureCurrentVerticalOffset(targetWeek);
    _stopProgrammaticPageSlide();
    _syncPageDuringExit = false;
    _clampingNegativeRebound = false;
    _dockDragging = false;
    _dayDragging = false;
    _targetZoom = 1.0;

    final alreadyZoomed = clampedZoom > 0.05;
    if (alreadyZoomed) {
      // 已在放大途中或单日态：连续弹簧滑到目标天（不跳变、零 tick）。
      _updateDiscreteNotifiers();
      _animateDayTo(
        safeDay,
        reduceMotion: reduceMotion,
        spring: spring ?? AppMotion.settle,
      );
    } else {
      _suppressPageSync = true;
      try {
        _dayController.stop();
        _dayController.value = safeDay.toDouble();
      } finally {
        _suppressPageSync = false;
      }
      // 先翻 isZoomedNotifier 再同步页码，确保从整周态放大时立即取消旧滑页活动并落位。
      _updateDiscreteNotifiers();
      _syncPageIfActive();
    }

    AppMotion.animateSpring(
      _zoomController,
      spring: spring ?? AppMotion.settle,
      to: 1.0,
      velocity: velocity,
      reduceMotion: reduceMotion,
    );
    _updateDiscreteNotifiers();

    if (scrollToNow) {
      _scheduleScrollToCurrentTime(targetWeek, reduceMotion: reduceMotion);
    }
  }

  /// 点击「今日」：若不在当前周，先直接跳到当前周相邻页再平滑滑入，同时放大今天（零 tick）。
  ///
  /// 滑入过程中目标天全程锚定今天，顶栏与底栏直接过渡到「今天」，绝不中途闪现无关星期。
  void zoomToTodayFromWeek({
    required int currentPage,
    required int todayDayIndex,
    required bool reduceMotion,
    required void Function(int page) jumpToPageSilently,
    SpringDescription? spring,
    double? velocity,
  }) {
    final safeToday = todayDayIndex.clamp(0, _maxDay);
    final targetPage = safeToday ~/ 7;
    final targetWeek = targetPage + 1;
    final effectiveSpring = spring ?? AppMotion.settle;

    _syncPageDuringExit = false;
    _clampingNegativeRebound = false;
    _dockDragging = false;
    _dayDragging = false;
    _targetZoom = 1.0;

    if (currentPage == targetPage || reduceMotion) {
      if (currentPage != targetPage) {
        jumpToPageSilently(targetPage);
      }
      zoomToDay(
        safeToday,
        reduceMotion: reduceMotion,
        spring: effectiveSpring,
        velocity: velocity,
        scrollToNow: true,
      );
      return;
    }

    // 不在当前周：静默跳到目标周相邻页后，用独立页滑控制器与 zoom 并行 settle，
    // 同时把 day 直接锚定在今天，避免横扫周五/周四导致顶栏与底栏闪字。
    _startAdjacentPageSlideToDay(
      currentPage: currentPage,
      targetDay: safeToday,
      spring: effectiveSpring,
      jumpToPageSilently: jumpToPageSilently,
    );
    AppMotion.animateSpring(
      _zoomController,
      spring: effectiveSpring,
      to: 1.0,
      velocity: velocity,
      reduceMotion: false,
    );
    _scheduleScrollToCurrentTime(targetWeek, reduceMotion: false);
  }

  /// 单日态内程序切天（如点星期条另一天，或点底栏「周X」平滑回到今天；全程零 tick）。
  void animateToDay(
    int dayIndex, {
    required bool reduceMotion,
    required void Function(int page) jumpToPageSilently,
    SpringDescription? spring,
    bool scrollToNow = false,
  }) {
    final safeTarget = dayIndex.clamp(0, _maxDay);
    final targetPage = safeTarget ~/ 7;
    final targetWeek = targetPage + 1;
    final currentPage = _isProgrammaticPageSlide
        ? _pageSlideController.value.round().clamp(0, _totalWeeks - 1)
        : focusedDayIndex ~/ 7;
    final effectiveSpring = spring ?? AppMotion.settle;

    _syncPageDuringExit = false;
    _clampingNegativeRebound = false;
    _dayDragging = false;
    _targetZoom = 1.0;

    if (reduceMotion) {
      _stopProgrammaticPageSlide();
      if (currentPage != targetPage) {
        jumpToPageSilently(targetPage);
      }
      _dayController.stop();
      _dayController.value = safeTarget.toDouble();
      _zoomController.stop();
      _zoomController.value = 1.0;
      _updateDiscreteNotifiers();
      if (scrollToNow) {
        _scheduleScrollToCurrentTime(targetWeek, reduceMotion: true);
      }
      return;
    }

    // 跨超过 1 周回今天时先跳到目标周相邻页再平滑滑入，跳过中间页且不闪无关星期。
    if ((currentPage - targetPage).abs() > 1) {
      _startAdjacentPageSlideToDay(
        currentPage: currentPage,
        targetDay: safeTarget,
        spring: effectiveSpring,
        jumpToPageSilently: jumpToPageSilently,
      );
    } else {
      _stopProgrammaticPageSlide();
      _animateDayTo(
        safeTarget,
        reduceMotion: false,
        spring: effectiveSpring,
      );
    }

    if (_zoomController.value < 0.995) {
      AppMotion.animateSpring(
        _zoomController,
        spring: effectiveSpring,
        to: 1.0,
        reduceMotion: false,
      );
    }
    if (scrollToNow) {
      _scheduleScrollToCurrentTime(targetWeek, reduceMotion: false);
    }
  }

  /// 退出单日态缩回正在查看的那一周（收比放快：默认 `AppMotion.exit`，随时可打断反向零跳变）。
  ///
  /// - [syncPage] 为 true（默认）：若跨周滑入或跨周拖天中途被打断退出，继续把 `PageView`
  ///   平滑收敛至最近整数页，避免停在小数页与滚字中间态；
  /// - [syncPage] 为 false（打开周标尺/搜索跳周/外部切周场景）：立即放弃页同步控制权，
  ///   绝不与新目标周竞争 `PageView`。
  void exitToWeek({
    required bool reduceMotion,
    SpringDescription? spring,
    double? velocity,
    bool syncPage = true,
  }) {
    _dockDragging = false;
    _dayDragging = false;
    _pendingScrollToNowWeek = null;
    _targetZoom = 0.0;
    _clampingNegativeRebound = false;
    final exitSpring = spring ?? AppMotion.exit;

    if (!syncPage) {
      _syncPageDuringExit = false;
      _stopProgrammaticPageSlide();
      _dayController.stop();
    } else if (_isProgrammaticPageSlide) {
      _syncPageDuringExit = true;
      final settledPage = _pageSlideController.value
          .round()
          .clamp(0, _totalWeeks - 1);
      // 保留 _dayController 当前位置不强行覆写，避免跨周滑入过半前被打断时七列几何单帧大跳变；
      // 页码收敛完全由 _pageSlideController 驱动，zoom -> 0 时各列原地平滑收拢回 7 等分。
      _dayController.stop();
      AppMotion.animateSpring(
        _pageSlideController,
        spring: exitSpring,
        to: settledPage.toDouble(),
        reduceMotion: reduceMotion,
      );
      if (reduceMotion || !_pageSlideController.isAnimating) {
        _finishExitPageAlignment(settledPage);
      }
    } else {
      final settledDay = focusedDayIndex;
      final currentPageVal = computeContinuousDayPage(
        day: _dayController.value,
        totalWeeks: _totalWeeks,
      );
      final settledPage = settledDay ~/ 7;
      final needsPageAlign =
          (currentPageVal - settledPage).abs() > 0.002 ||
              (_dayController.value - settledDay).abs() > 0.002;
      _syncPageDuringExit = needsPageAlign;
      if ((_dayController.value - settledDay).abs() > 0.001) {
        AppMotion.animateSpring(
          _dayController,
          spring: exitSpring,
          to: settledDay.toDouble(),
          reduceMotion: reduceMotion,
        );
      }
      if (needsPageAlign && (reduceMotion || !_dayController.isAnimating)) {
        _finishExitPageAlignment(settledPage);
      }
    }

    AppMotion.animateSpring(
      _zoomController,
      spring: exitSpring,
      to: 0.0,
      velocity: velocity,
      reduceMotion: reduceMotion,
    );
    _updateDiscreteNotifiers();
  }

  // ---- 底栏指示器 1:1 实时拖动 ----

  void beginDockDrag({
    required int viewedWeek,
    required int? currentWeek,
    required int todayWeekday,
  }) {
    _dockDragging = true;
    _clampingNegativeRebound = false;
    _zoomController.stop();
    _dockStartedFromWeek = !isZoomed || _zoomController.value < 0.5;
    _dockBlockedNoCurrentWeek = _dockStartedFromWeek && currentWeek == null;
    _dockBlockedAccumulatedDelta = 0.0;
    _dockTodayDayIndex = currentWeek == null
        ? null
        : ((currentWeek - 1) * 7 + (todayWeekday - 1)).clamp(0, _maxDay);

    if (_dockStartedFromWeek && !_dockBlockedNoCurrentWeek) {
      // 从整周起拖：聚焦到当前查看周的对应星期列，保证手指拖动时网格 1:1 实时变宽。
      final previewDay =
          ((viewedWeek - 1) * 7 + (todayWeekday - 1)).clamp(0, _maxDay);
      _captureCurrentVerticalOffset(viewedWeek);
      _stopProgrammaticPageSlide();
      _suppressPageSync = true;
      try {
        _dayController.stop();
        _dayController.value = previewDay.toDouble();
      } finally {
        _suppressPageSync = false;
      }
    }
  }

  void updateDockDrag(double deltaFraction) {
    if (!_dockDragging) return;
    if (_dockBlockedNoCurrentWeek) {
      // 无当前周时绝不进入单日态，指示器保持在 0.0，仅累计拖意图供松手提示 SnackBar。
      _dockBlockedAccumulatedDelta =
          (_dockBlockedAccumulatedDelta + deltaFraction).clamp(0.0, 1.5);
      _zoomController.value = 0.0;
      return;
    }
    final next = (_zoomController.value + deltaFraction).clamp(0.0, 1.0);
    _zoomController.value = next;
    _targetZoom = next >= 0.5 ? 1.0 : 0.0;
    _updateDiscreteNotifiers();
  }

  void endDockDrag({
    required double velocityPerSegment,
    required int viewedWeek,
    required int? currentWeek,
    required bool reduceMotion,
    required void Function(int page) jumpToPageSilently,
    required VoidCallback onBlockedNoCurrentWeek,
  }) {
    if (!_dockDragging) return;
    _dockDragging = false;
    final wantsToday = resolveDockDragWantsToday(
      zoom: _zoomController.value,
      velocityPerSegment: velocityPerSegment,
    );

    if (_dockBlockedNoCurrentWeek) {
      final triedToEnter =
          _dockBlockedAccumulatedDelta >= 0.35 || velocityPerSegment > 1.5;
      _dockBlockedNoCurrentWeek = false;
      _dockBlockedAccumulatedDelta = 0.0;
      _targetZoom = 0.0;
      // 严禁把正向甩动速度注入 _zoomController（防止未开学/已结束时冲高放大网格）；
      // 向左挤压时仅允许负向回弹并在回到 0.0 处截停，绝不越过 0.0 进入单日态。
      final safeVelocity = velocityPerSegment < 0.0 ? velocityPerSegment : 0.0;
      _clampingNegativeRebound = safeVelocity < 0.0;
      AppMotion.animateSpring(
        _zoomController,
        spring: safeVelocity < 0.0 ? AppMotion.fling : AppMotion.settle,
        to: 0.0,
        velocity: safeVelocity,
        reduceMotion: reduceMotion,
      );
      if (triedToEnter) {
        onBlockedNoCurrentWeek();
      }
      _updateDiscreteNotifiers();
      return;
    }

    if (wantsToday) {
      _clampingNegativeRebound = false;
      final todayDay = _dockTodayDayIndex;
      if (_dockStartedFromWeek &&
          todayDay != null &&
          currentWeek != null &&
          viewedWeek != currentWeek) {
        zoomToTodayFromWeek(
          currentPage: viewedWeek - 1,
          todayDayIndex: todayDay,
          reduceMotion: reduceMotion,
          jumpToPageSilently: jumpToPageSilently,
          spring: AppMotion.fling,
          velocity: velocityPerSegment,
        );
      } else {
        _targetZoom = 1.0;
        AppMotion.animateSpring(
          _zoomController,
          spring: AppMotion.fling,
          to: 1.0,
          velocity: velocityPerSegment,
          reduceMotion: reduceMotion,
        );
        if (_dockStartedFromWeek &&
            todayDay != null &&
            currentWeek != null &&
            viewedWeek == currentWeek) {
          _scheduleScrollToCurrentTime(
            currentWeek,
            reduceMotion: reduceMotion,
          );
        }
        _updateDiscreteNotifiers();
      }
    } else {
      // 若起始已在 0.0 且向左甩动（纯负侧挤压），保留向左弹性压缩但阻止二次回弹穿入正区。
      final startsAtZero = _zoomController.value <= 0.005;
      exitToWeek(
        reduceMotion: reduceMotion,
        spring: AppMotion.fling,
        velocity: velocityPerSegment,
      );
      if (startsAtZero && velocityPerSegment < 0.0) {
        _clampingNegativeRebound = true;
      }
    }
  }

  void cancelDockDrag({required bool reduceMotion}) {
    if (!_dockDragging) return;
    _dockDragging = false;
    _dockBlockedNoCurrentWeek = false;
    _dockBlockedAccumulatedDelta = 0.0;
    final target = _zoomController.value >= 0.5 ? 1.0 : 0.0;
    if (target >= 0.5) {
      _targetZoom = 1.0;
      AppMotion.animateSpring(
        _zoomController,
        spring: AppMotion.fling,
        to: 1.0,
        reduceMotion: reduceMotion,
      );
      _updateDiscreteNotifiers();
    } else {
      exitToWeek(reduceMotion: reduceMotion, spring: AppMotion.fling);
    }
  }

  // ---- 单日态横向手势（只改连续天数 day，绝不手势交接）----

  void beginDayDrag() {
    if (!isZoomed) return;
    _stopProgrammaticPageSlide();
    _syncPageIfActive();
    _syncPageDuringExit = false;
    _dayDragging = true;
    _dayController.stop();
    _rawDragDay = _dayController.value;
    _dragStartSettledDay = focusedDayIndex;
    _dragLastTickDay = _dragStartSettledDay;
  }

  void updateDayDrag(double deltaDays) {
    if (!_dayDragging) return;
    _rawDragDay += deltaDays;
    final visualDay = applyDayRubberBand(
      rawDay: _rawDragDay,
      totalWeeks: _totalWeeks,
    );
    _dayController.value = visualDay;
    final crossed = visualDay.round().clamp(0, _maxDay);
    if (_dragLastTickDay != crossed) {
      _dragLastTickDay = crossed;
      onUserDayTick();
    }
  }

  void endDayDrag({
    required double velocityDaysPerSec,
    required bool reduceMotion,
  }) {
    if (!_dayDragging) return;
    _dayDragging = false;
    final current = _dayController.value;
    final target = computeProjectedTargetDay(
      currentDay: current,
      velocityDaysPerSec: velocityDaysPerSec,
      totalWeeks: _totalWeeks,
    );
    // 快速轻甩但拖动尚未过半：在落定新的一天时触发恰好 1 次 tick。
    if (target != _dragStartSettledDay && target != _dragLastTickDay) {
      _dragLastTickDay = target;
      onUserDayTick();
    }
    AppMotion.animateSpring(
      _dayController,
      spring: AppMotion.fling,
      to: target.toDouble(),
      velocity: velocityDaysPerSec,
      reduceMotion: reduceMotion,
    );
  }

  void cancelDayDrag({required bool reduceMotion}) {
    if (!_dayDragging) return;
    _dayDragging = false;
    final target = focusedDayIndex;
    AppMotion.animateSpring(
      _dayController,
      spring: AppMotion.fling,
      to: target.toDouble(),
      reduceMotion: reduceMotion,
    );
  }

  // ---- 内部状态同步 ----

  /// 跨周跳到目标周的相邻页（跳过中间页构建），再以 [spring] 滑入目标周，
  /// 同时把 `_dayController` 直接锚定在 [targetDay]，保证顶栏与底栏绝不闪现无关星期。
  void _startAdjacentPageSlideToDay({
    required int currentPage,
    required int targetDay,
    required SpringDescription spring,
    required void Function(int page) jumpToPageSilently,
  }) {
    final targetPage = targetDay ~/ 7;
    final adjacentPage =
        currentPage > targetPage ? targetPage + 1 : targetPage - 1;
    if (currentPage != adjacentPage) {
      jumpToPageSilently(adjacentPage);
    }

    _suppressPageSync = true;
    try {
      _dayController.stop();
      _dayController.value = targetDay.toDouble();
      _pageSlideController.stop();
      _pageSlideController.value = adjacentPage.toDouble();
      _isProgrammaticPageSlide = true;
    } finally {
      _suppressPageSync = false;
    }
    _updateDiscreteNotifiers();
    AppMotion.animateSpring(
      _pageSlideController,
      spring: spring,
      to: targetPage.toDouble(),
      reduceMotion: false,
    );
  }

  void _stopProgrammaticPageSlide() {
    if (!_isProgrammaticPageSlide && !_pageSlideController.isAnimating) return;
    _isProgrammaticPageSlide = false;
    _pageSlideController.stop();
  }

  void _finishExitPageAlignment(int settledPage) {
    _syncPageDuringExit = false;
    _stopProgrammaticPageSlide();
    onSyncPage(settledPage.toDouble(), settledPage + 1);
  }

  void _animateDayTo(
    int targetDay, {
    required bool reduceMotion,
    required SpringDescription spring,
  }) {
    AppMotion.animateSpring(
      _dayController,
      spring: spring,
      to: targetDay.toDouble(),
      reduceMotion: reduceMotion,
    );
  }

  void _captureCurrentVerticalOffset(int week) {
    final offset = _scrollBindings[week]?.readOffset();
    if (offset != null) {
      _sharedVerticalOffset = offset;
    }
  }

  void _scheduleScrollToCurrentTime(int week, {required bool reduceMotion}) {
    _pendingScrollToNowWeek = week;
    _pendingScrollToNowReduceMotion = reduceMotion;
    _scheduleScrollToNowFrame();
  }

  void _scheduleScrollToNowFrame() {
    if (_disposed || _scrollToNowFrameScheduled) return;
    _scrollToNowFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToNowFrameScheduled = false;
      if (_disposed) return;
      _tryDispatchPendingScrollToNow();
    });
  }

  bool _tryDispatchPendingScrollToNow() {
    if (_disposed) return false;
    final week = _pendingScrollToNowWeek;
    if (week == null || !isZoomed) return false;
    final binding = _scrollBindings[week];
    if (binding == null) return false;
    final applied = binding.scrollToCurrentTime(
      animate: !_pendingScrollToNowReduceMotion,
      reduceMotion: _pendingScrollToNowReduceMotion,
    );
    if (applied) {
      _pendingScrollToNowWeek = null;
    }
    return applied;
  }

  void _handleZoomChanged() {
    if (_disposed) return;
    // 向左挤压（zoom < 0）后回弹回 0.0 时精准停在 0.0，严禁二次正向过冲误触发单日态。
    if (!_dockDragging && _targetZoom <= 0.001) {
      if (_zoomController.value < -0.001) {
        _clampingNegativeRebound = true;
      } else if (_clampingNegativeRebound && _zoomController.value > 0.0) {
        _clampingNegativeRebound = false;
        _sharedVerticalOffset = null;
        _pendingScrollToNowWeek = null;
        _zoomController.stop();
        _zoomController.value = 0.0;
        externalIndicatorProgress?.value = 0.0;
        _updateDiscreteNotifiers();
        return;
      }
    }
    externalIndicatorProgress?.value = clampedZoom;
    _updateDiscreteNotifiers();
  }

  void _handleZoomStatusChanged(AnimationStatus status) {
    if (_disposed) return;
    if ((status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) &&
        !_dockDragging &&
        _targetZoom <= 0.001 &&
        _zoomController.value <= 0.005) {
      _clampingNegativeRebound = false;
      _sharedVerticalOffset = null;
      _pendingScrollToNowWeek = null;
      _updateDiscreteNotifiers();
    }
  }

  void _handleDayChanged() {
    if (_disposed) return;
    _syncPageIfActive();
    _updateWideNotifiers();
  }

  void _handlePageSlideChanged() {
    if (_disposed || !_isProgrammaticPageSlide) return;
    _syncPageIfActive();
  }

  void _handleDayOrSlideStatusChanged(AnimationStatus status) {
    if (_disposed) return;
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    if (_isProgrammaticPageSlide && !_pageSlideController.isAnimating) {
      final finalPage = _pageSlideController.value
          .round()
          .clamp(0, _totalWeeks - 1);
      _isProgrammaticPageSlide = false;
      if (_syncPageDuringExit) {
        _finishExitPageAlignment(finalPage);
      } else if (isZoomed) {
        onSyncPage(finalPage.toDouble(), finalPage + 1);
      }
      return;
    }
    if (_syncPageDuringExit &&
        !_dayController.isAnimating &&
        !_pageSlideController.isAnimating) {
      final settledPage = focusedDayIndex ~/ 7;
      _finishExitPageAlignment(settledPage);
    }
  }

  void _syncPageIfActive() {
    if (_suppressPageSync || (!isZoomed && !_syncPageDuringExit)) return;
    final targetWeek = _isProgrammaticPageSlide
        ? (_pageSlideController.value.round().clamp(0, _totalWeeks - 1) + 1)
        : focusedWeek;
    onSyncPage(page, targetWeek);
  }

  void _updateDiscreteNotifiers() {
    final z = clampedZoom;
    final zoomed = _targetZoom > 0.5 ||
        (!_clampingNegativeRebound && z > 0.005) ||
        (_dockDragging && !_dockBlockedNoCurrentWeek && z > 0.001);
    if (isZoomedNotifier.value != zoomed) {
      isZoomedNotifier.value = zoomed;
    }
    final showNarrow = shouldMountNarrowCard(z);
    if (mountNarrowNotifier.value != showNarrow) {
      mountNarrowNotifier.value = showNarrow;
    }
    _updateWideNotifiers();
  }

  void _updateWideNotifiers() {
    final z = clampedZoom;
    for (final entry in _mountWideByPage.entries) {
      final focus = focusForPage(entry.key);
      final list = entry.value;
      for (var col = 0; col < 7; col++) {
        final shouldShow = shouldMountWideCard(
          zoom: z,
          columnIndex: col,
          focus: focus,
        );
        if (list[col].value != shouldShow) {
          list[col].value = shouldShow;
        }
      }
    }
  }

  void dispose() {
    _disposed = true;
    _pendingScrollToNowWeek = null;
    _zoomController.removeListener(_handleZoomChanged);
    _zoomController.removeStatusListener(_handleZoomStatusChanged);
    _dayController.removeListener(_handleDayChanged);
    _dayController.removeStatusListener(_handleDayOrSlideStatusChanged);
    _pageSlideController.removeListener(_handlePageSlideChanged);
    _pageSlideController.removeStatusListener(_handleDayOrSlideStatusChanged);
    _zoomController.dispose();
    _dayController.dispose();
    _pageSlideController.dispose();
    isZoomedNotifier.dispose();
    mountNarrowNotifier.dispose();
    for (final list in _mountWideByPage.values) {
      for (final notifier in list) {
        notifier.dispose();
      }
    }
    _mountWideByPage.clear();
    _pageRefCounts.clear();
    _scrollBindings.clear();
  }
}

class _MappedZoomAnimation extends Animation<double>
    with AnimationWithParentMixin<double> {
  @override
  final Animation<double> parent;
  final double Function(double) mapper;

  _MappedZoomAnimation({
    required this.parent,
    required this.mapper,
  });

  @override
  double get value => mapper(parent.value);
}
