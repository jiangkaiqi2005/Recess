import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/glass_pill_menu.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/schedule/domain/today_zoom_math.dart';
import 'package:recess/features/schedule/domain/week_ruler_math.dart';
import 'package:recess/features/schedule/presentation/schedule_anchor_registry.dart';
import 'package:recess/features/schedule/presentation/schedule_zoom_controller.dart';
import 'package:recess/features/schedule/presentation/week_ruler_overlay.dart';
import 'package:recess/features/semester/application/semester_mutations.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';
import '../application/schedule_providers.dart';
import '../../semester/application/semester_providers.dart';
import 'course_detail_sheet.dart';
import 'course_search_delegate.dart';
import 'schedule_bottom_bar.dart';
import 'week_view.dart';

/// 课程表主页：连续滚页标题（菜单含添加/导入与跳周） + 右侧搜索设置胶囊 + 悬浮双段底栏（含原地伸展周标尺）
/// + 可左右滑动的周视图（无缝整周放大到单日视图）。
class ScheduleScreen extends ConsumerStatefulWidget {
  const ScheduleScreen({super.key, this.now, this.dockIndicatorProgress});

  final DateTime Function()? now;

  /// 可选外部观察器，供测试读取底栏指示器实时进度（0=课表，1=今日），与 `zoom` 同源。
  final ValueNotifier<double>? dockIndicatorProgress;

  @override
  ConsumerState<ScheduleScreen> createState() => _ScheduleScreenState();
}

class _ScheduleScreenState extends ConsumerState<ScheduleScreen>
    with TickerProviderStateMixin {
  /// 周次分页控制器（页索引 = 周次 - 1）。
  PageController? _controller;
  PageController get _pageController => _controller ??=
      PageController(initialPage: ref.read(selectedWeekProvider) - 1);

  late final ScheduleZoomController _zoomController = ScheduleZoomController(
    vsync: this,
    totalWeeks: _lastTotalWeeks ?? 18,
    externalIndicatorProgress: widget.dockIndicatorProgress,
    onSyncPage: _handleZoomSyncPage,
    onUserDayTick: AppHaptics.tick,
  );

  late final WeekRulerController _rulerController = WeekRulerController(
    vsync: this,
    onJumpToWeek: _handleRulerJumpToWeek,
  );

  final ScheduleAnchorRegistry _anchorRegistry = ScheduleAnchorRegistry();
  final GlobalKey _settingsButtonKey = GlobalKey();
  final GlobalKey _titleMenuAnchorKey = GlobalKey();
  Rect? _lastTitleSelectedPillRect;
  final GlobalKey _menuHostKey = GlobalKey();

  ModalRoute<dynamic>? _registeredRoute;
  late final ModalBackPopEntry _popEntry = ModalBackPopEntry(
    onBack: _handleBackButton,
    initialCanPop: true,
  );

  bool _pageSyncScheduled = false;
  bool _hasInitialSynced = false;
  int? _lastTotalWeeks;
  String? _lastSemesterId;

  // 严格区分用户手指翻周与程序翻周，确保程序翻周零 tick、用户翻周恰好一次 tick。
  bool _userDraggingPageView = false;
  bool _inProgrammaticJump = false;
  bool _syncingFromPageView = false;
  BallisticScrollActivity? _programmaticActivity;

  @override
  void initState() {
    super.initState();
    final initialSemester = ref.read(activeSemesterProvider).valueOrNull;
    _lastSemesterId = initialSemester?.id;
    _lastTotalWeeks = initialSemester?.totalWeeks;
    _zoomController.syncSemester(
      semesterId: initialSemester?.id,
      totalWeeks: initialSemester?.totalWeeks ?? 18,
    );
    _zoomController.isZoomedNotifier.addListener(_syncBackPopCanPop);
    _rulerController.openNotifier.addListener(_syncBackPopCanPop);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (!identical(route, _registeredRoute)) {
      _registeredRoute?.unregisterPopEntry(_popEntry);
      _registeredRoute = route;
      _registeredRoute?.registerPopEntry(_popEntry);
      _syncBackPopCanPop();
    }
  }

  @override
  void didUpdateWidget(covariant ScheduleScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(
      oldWidget.dockIndicatorProgress,
      widget.dockIndicatorProgress,
    )) {
      _zoomController.externalIndicatorProgress = widget.dockIndicatorProgress;
    }
  }

  @override
  void dispose() {
    _zoomController.isZoomedNotifier.removeListener(_syncBackPopCanPop);
    _rulerController.openNotifier.removeListener(_syncBackPopCanPop);
    _registeredRoute?.unregisterPopEntry(_popEntry);
    _registeredRoute = null;
    _popEntry.dispose();
    _programmaticActivity = null;
    _zoomController.dispose();
    _rulerController.dispose();
    _controller?.dispose();
    super.dispose();
  }

  void _syncBackPopCanPop() {
    final shouldIntercept =
        _rulerController.isOpen || _zoomController.isZoomed;
    if (_popEntry.canPopNotifier.value != !shouldIntercept) {
      _popEntry.canPopNotifier.value = !shouldIntercept;
    }
  }

  /// 系统返回键逐层关闭仲裁（规格 §7.9）：
  /// 1. 胶囊菜单（有打开菜单时交由菜单自己的 PopEntry 关闭，此处不连带关底层）；
  /// 2. 周标尺；
  /// 3. 课程详情（独立 PopupRoute，在打开期间优先拦截）；
  /// 4. 单日视图；
  /// 5. 退出应用。
  void _handleBackButton() {
    if (!mounted) return;
    final hostContext = _menuHostKey.currentContext;
    if (hostContext != null && GlassPillMenuHost.hasOpenMenu(hostContext)) {
      return;
    }
    final reduceMotion = AppMotion.reduceMotion(context);
    if (_rulerController.isOpen) {
      _rulerController.dismiss(reduceMotion: reduceMotion);
      return;
    }
    if (_zoomController.isZoomed) {
      _zoomController.exitToWeek(reduceMotion: reduceMotion);
    }
  }

  void _openImport() => context.push('/import');

  void _openWebViewImport() => context.push('/import/webview');

  Widget _buildTitleMenuContent({
    required int selectedWeek,
    required int totalWeeks,
    required int? currentWeek,
    required DateTime? semesterStart,
    required DateTime now,
    required String weekSubtitle,
  }) {
    return _ScheduleTitleContent(
      pageController: _pageController,
      zoomController: _zoomController,
      fallbackWeek: selectedWeek,
      totalWeeks: totalWeeks,
      currentWeek: currentWeek,
      semesterStart: semesterStart,
      now: now,
      weekSubtitle: weekSubtitle,
    );
  }

  PageMorphAnchor? _resolveTitleMenuAnchor() {
    if (!mounted) return null;
    final rect = resolveVisibleGlobalRect(_titleMenuAnchorKey, context);
    if (rect == null) return null;
    final theme = Theme.of(context);
    final semester = ref.read(activeSemesterProvider).valueOrNull;
    final now = (widget.now ?? DateTime.now)();
    return PageMorphAnchor(
      rect: rect,
      backgroundColor:
          theme.appBarTheme.backgroundColor ?? theme.scaffoldBackgroundColor,
      borderRadius: 0,
      contentBuilder: (_) => _buildTitleMenuContent(
        selectedWeek: ref.read(selectedWeekProvider),
        totalWeeks: semester?.totalWeeks ?? 18,
        currentWeek: semester == null ? null : teachingWeekOf(semester, now),
        semesterStart: semester?.startDate,
        now: now,
        weekSubtitle:
            '${now.month}月${now.day}日 周${AppConstants.weekdayLabels[now.weekday - 1]}',
      ),
    );
  }

  Color _resolveTopCapsuleMorphColor(
    BuildContext anchorContext,
    LiquidGlassTokens tokens,
  ) {
    if (tokens.mode == LiquidGlassRenderMode.accessibilitySolid) {
      return tokens.morphAnchorColor;
    }
    final theme = Theme.of(anchorContext);
    final appBarBg =
        theme.appBarTheme.backgroundColor ?? theme.scaffoldBackgroundColor;
    final opaqueBackdrop = appBarBg.a >= 0.99
        ? appBarBg
        : Color.alphaBlend(appBarBg, theme.scaffoldBackgroundColor);
    return Color.alphaBlend(tokens.centerTint, opaqueBackdrop);
  }

  PageMorphAnchor? _resolveSettingsAnchor() {
    if (!mounted) return null;
    final rect = resolveVisibleGlobalRect(_settingsButtonKey, context);
    if (rect == null) return null;
    final anchorContext = _settingsButtonKey.currentContext ?? context;
    final theme = Theme.of(anchorContext);
    final tokens = LiquidGlassSurface.resolveTokensOf(
      anchorContext,
      variant: LiquidGlassVariant.capsule,
    );
    final fill = _resolveTopCapsuleMorphColor(anchorContext, tokens);
    final iconColor = theme.colorScheme.onSurface;
    final iconShadows = _topCapsuleIconShadows(theme.brightness, tokens.mode);
    return PageMorphAnchor(
      rect: rect,
      backgroundColor: fill,
      borderRadius: rect.shortestSide / 2,
      centerContent: true,
      contentBuilder: (_) => Icon(
        Icons.settings_outlined,
        size: 21,
        color: iconColor,
        shadows: iconShadows,
      ),
    );
  }

  void _openSettings() {
    AppHaptics.press();
    final anchor = _resolveSettingsAnchor();
    if (anchor != null) {
      PageMorphCoordinator.stage(
        path: '/settings',
        spec: PageMorphSpec(
          origin: anchor,
          resolveReturnTarget: _resolveSettingsAnchor,
        ),
      );
    }
    context.push('/settings');
  }

  void _handleZoomSyncPage(double continuousPage, int focusedWeek) {
    if (!mounted) return;
    final totalWeeks = _lastTotalWeeks ?? 18;
    if (_pageController.hasClients &&
        _pageController.position.hasViewportDimension) {
      final pos = _pageController.position;
      final targetPixels = continuousPage *
          pos.viewportDimension *
          _pageController.viewportFraction;
      if ((pos.pixels - targetPixels).abs() > 0.05) {
        _userDraggingPageView = false;
        _programmaticActivity = null;
        _inProgrammaticJump = true;
        try {
          pos.jumpTo(
            targetPixels.clamp(pos.minScrollExtent, pos.maxScrollExtent),
          );
        } finally {
          _inProgrammaticJump = false;
        }
      }
    }
    if (focusedWeek != ref.read(selectedWeekProvider)) {
      _syncingFromPageView = true;
      try {
        ref
            .read(selectedWeekProvider.notifier)
            .goTo(focusedWeek, totalWeeks: totalWeeks);
      } finally {
        _syncingFromPageView = false;
      }
    }
  }

  void _handleRulerJumpToWeek(int week) {
    if (!mounted) return;
    final totalWeeks = _lastTotalWeeks ?? 18;
    final safeWeek = clampWeek(week, totalWeeks);
    _jumpToPageSilently(safeWeek - 1);
    if (ref.read(selectedWeekProvider) != safeWeek) {
      _syncingFromPageView = true;
      try {
        ref
            .read(selectedWeekProvider.notifier)
            .goTo(safeWeek, totalWeeks: totalWeeks);
      } finally {
        _syncingFromPageView = false;
      }
    }
  }

  void _prepareOpenRuler() {
    if (_zoomController.isZoomed) {
      // 标尺立即接管周次跳转，退场时不得再把 PageView 拉回旧周。
      _zoomController.exitToWeek(
        reduceMotion: AppMotion.reduceMotion(context),
        syncPage: false,
      );
    }
  }

  void _openWeekRulerPinned({
    required int selectedWeek,
    required int totalWeeks,
    required int? currentWeek,
    required DateTime? semesterStart,
    required DateTime now,
  }) {
    final originWeek = _zoomController.isZoomed
        ? _zoomController.focusedWeek
        : selectedWeek;
    final snapshot = RulerDockSnapshot.capture(
      zoomController: _zoomController,
      currentWeek: currentWeek,
      semesterStart: semesterStart,
      now: now,
    );
    _prepareOpenRuler();
    _rulerController.openPinned(
      originWeek: originWeek,
      totalWeeks: totalWeeks,
      reduceMotion: AppMotion.reduceMotion(context),
      dockSnapshot: snapshot,
    );
  }

  void _showNoCurrentWeekMessage(Semester? semester, DateTime now) {
    final beforeStart = semester == null || currentWeekOf(semester, now) < 1;
    showMessage(
      context,
      beforeStart ? '尚未开学' : '学期已结束',
      replace: true,
    );
  }

  void _handleTapToday({
    required Semester? semester,
    required int? currentWeek,
    required int selectedWeek,
    required DateTime now,
  }) {
    if (currentWeek == null) {
      _showNoCurrentWeekMessage(semester, now);
      return;
    }
    final todayDayIndex = (currentWeek - 1) * 7 + (now.weekday - 1);
    final reduceMotion = AppMotion.reduceMotion(context);
    if (_zoomController.isZoomed) {
      _zoomController.animateToDay(
        todayDayIndex,
        reduceMotion: reduceMotion,
        jumpToPageSilently: _jumpToPageSilently,
        scrollToNow: true,
      );
      return;
    }
    final currentPage = _pageController.hasClients
        ? (_pageController.page ?? (selectedWeek - 1).toDouble()).round()
        : (selectedWeek - 1);
    _zoomController.zoomToTodayFromWeek(
      currentPage: currentPage,
      todayDayIndex: todayDayIndex,
      reduceMotion: reduceMotion,
      jumpToPageSilently: _jumpToPageSilently,
    );
  }

  void _handleTapDayHeader({
    required int week,
    required int dayIndex,
    required int? currentWeek,
    required DateTime now,
  }) {
    if (_rulerController.isVisible) return;
    final targetDay = (week - 1) * 7 + dayIndex;
    final isToday = currentWeek != null &&
        week == currentWeek &&
        (dayIndex + 1) == now.weekday;
    final reduceMotion = AppMotion.reduceMotion(context);
    if (_zoomController.isZoomed) {
      _zoomController.animateToDay(
        targetDay,
        reduceMotion: reduceMotion,
        jumpToPageSilently: _jumpToPageSilently,
        scrollToNow: isToday,
      );
    } else {
      _zoomController.zoomToDay(
        targetDay,
        reduceMotion: reduceMotion,
        scrollToNow: isToday,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // 学期切换 / 总周数缩短 / 学期置空等副作用严格在 ref.listen（build 之外）执行，
    // 且必须在 loading 提前返回之前注册，避免首次加载完成后漏掉状态同步与总周数更新。
    ref.listen<AsyncValue<Semester?>>(activeSemesterProvider, (prev, next) {
      if (next.isLoading) return;
      final nextSemester = next.valueOrNull;
      final nextTotalWeeks = nextSemester?.totalWeeks ?? 18;
      final nextId = nextSemester?.id;
      final semesterChanged =
          _lastSemesterId != null && _lastSemesterId != nextId;
      final totalWeeksChanged =
          _lastTotalWeeks != null && _lastTotalWeeks != nextTotalWeeks;
      _lastSemesterId = nextId;
      _lastTotalWeeks = nextTotalWeeks;
      if (semesterChanged || totalWeeksChanged || nextSemester == null) {
        if (_rulerController.isVisible) {
          _rulerController.resetImmediately();
        }
      }
      _zoomController.syncSemester(
        semesterId: nextId,
        totalWeeks: nextTotalWeeks,
      );
      if (totalWeeksChanged && _controller != null) {
        _schedulePageSync(ref.read(selectedWeekProvider), force: true);
      }
    });

    final active = ref.watch(activeSemesterProvider);
    // 首次定位后再创建分页器，避免短暂显示第 1 周再重建目标周。
    if (_controller == null && active.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final semester = active.valueOrNull;
    final totalWeeks = semester?.totalWeeks ?? 18;
    final now = (widget.now ?? DateTime.now)();
    // 开学前或学期已结束时没有可翻到的「本周」。
    final currentWeek = semester == null ? null : teachingWeekOf(semester, now);
    final theme = Theme.of(context);
    final scaffoldBg = theme.scaffoldBackgroundColor;
    // 顶栏高度随系统字号缩放，避免两行标题在大字号下被挤压。
    final textScale =
        (MediaQuery.textScalerOf(context).scale(12) / 12).clamp(1.0, 1.6);

    // 外部周次变化（异步首屏定位、切换学期、深链跳转等）时对齐分页位置。
    ref.listen<int>(selectedWeekProvider, (prev, next) {
      if (_syncingFromPageView) return;
      if (_zoomController.isZoomed) {
        _zoomController.exitToWeek(reduceMotion: true, syncPage: false);
      }
      _schedulePageSync(next, force: true);
    });
    if (!_hasInitialSynced) {
      _hasInitialSynced = true;
      _schedulePageSync(ref.read(selectedWeekProvider));
    }

    final weekSubtitleText =
        '${now.month}月${now.day}日 周${AppConstants.weekdayLabels[now.weekday - 1]}';

    return ScheduleAnchorScope(
      registry: _anchorRegistry,
      child: GlassPillMenuHost(
        key: _menuHostKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            StaticBlurBackdropHost(
              child: Scaffold(
                extendBody: true,
                appBar: AppBar(
                  automaticallyImplyLeading: false,
                  toolbarHeight: 56 * textScale,
                  titleSpacing: 16,
                  centerTitle: false,
                  title: Consumer(
                    builder: (context, ref, _) {
                      final selectedWeek = ref.watch(selectedWeekProvider);
                      final isViewingCurrentWeek =
                          currentWeek != null && currentWeek == selectedWeek;

                      Widget buildTitleContent() => _buildTitleMenuContent(
                            selectedWeek: selectedWeek,
                            totalWeeks: totalWeeks,
                            currentWeek: currentWeek,
                            semesterStart: semester?.startDate,
                            now: now,
                            weekSubtitle: weekSubtitleText,
                          );

                      return KeyedSubtree(
                        key: _titleMenuAnchorKey,
                        child: GlassPillMenuTrigger<_TitleMenuAction>(
                          key: const Key('schedule-week-menu'),
                          tooltip: '周操作',
                          preferredHorizontalAlignment: Alignment.topLeft,
                          preferUpward: false,
                          onSelectedRect: (rect) =>
                              _lastTitleSelectedPillRect = rect,
                          onSelected: (action) {
                            final pillRect = _lastTitleSelectedPillRect;
                            _lastTitleSelectedPillRect = null;
                            switch (action) {
                              case _TitleMenuAction.manualAdd:
                                // 有胶囊起点时按胶囊锚点生长；无起点则直接 push。
                                if (pillRect != null && !pillRect.isEmpty) {
                                  final item = _titleAddMenuItems.firstWhere(
                                    (e) => e.value == action,
                                  );
                                  PageMorphCoordinator.stage(
                                    path: '/course/edit',
                                    spec: PageMorphSpec(
                                      origin: buildGlassPillMorphAnchor(
                                        pillRect: pillRect,
                                        item: item,
                                        brightness:
                                            Theme.of(context).brightness,
                                        context: context,
                                      ),
                                      resolveReturnTarget:
                                          _resolveTitleMenuAnchor,
                                    ),
                                  );
                                }
                                context.push('/course/edit');
                              case _TitleMenuAction.webviewImport:
                                // 含 WebView 不参与页面生长，保持平台默认转场。
                                _openWebViewImport();
                              case _TitleMenuAction.fileImport:
                                if (pillRect != null && !pillRect.isEmpty) {
                                  final item = _titleAddMenuItems.firstWhere(
                                    (e) => e.value == action,
                                  );
                                  PageMorphCoordinator.stage(
                                    path: '/import',
                                    spec: PageMorphSpec(
                                      origin: buildGlassPillMorphAnchor(
                                        pillRect: pillRect,
                                        item: item,
                                        brightness:
                                            Theme.of(context).brightness,
                                        context: context,
                                      ),
                                      resolveReturnTarget:
                                          _resolveTitleMenuAnchor,
                                    ),
                                  );
                                }
                                _openImport();
                              case _TitleMenuAction.jump:
                                _openWeekRulerPinned(
                                  selectedWeek: selectedWeek,
                                  totalWeeks: totalWeeks,
                                  currentWeek: currentWeek,
                                  semesterStart: semester?.startDate,
                                  now: now,
                                );
                              case _TitleMenuAction.setCurrent:
                                _setCurrentWeek(selectedWeek);
                              case _TitleMenuAction.semesterManage:
                                context.push('/semester');
                            }
                          },
                          itemBuilder: (context) => [
                            ..._titleAddMenuItems,
                            const GlassPillMenuItem(
                              value: _TitleMenuAction.jump,
                              icon: Icons.calendar_view_month_outlined,
                              label: '跳到第几周',
                            ),
                            if (!isViewingCurrentWeek)
                              GlassPillMenuItem(
                                value: _TitleMenuAction.setCurrent,
                                icon: Icons.edit_calendar_outlined,
                                label: '把第 $selectedWeek 周设为当前周',
                                highlighted: true,
                              ),
                            const GlassPillMenuItem(
                              value: _TitleMenuAction.semesterManage,
                              icon: Icons.calendar_month_outlined,
                              label: '学期管理',
                            ),
                          ],
                          floatingAnchorBuilder: (context, progress) =>
                              Semantics(
                            button: true,
                            label: '关闭周菜单',
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: buildTitleContent(),
                            ),
                          ),
                          builder: (context, isOpen) => buildTitleContent(),
                        ),
                      );
                    },
                  ),
                  actions: [
                    Padding(
                      padding: const EdgeInsets.only(right: 12),
                      child: Center(
                        child: Builder(
                          builder: (innerContext) => _TopActionsCapsule(
                            settingsKey: _settingsButtonKey,
                            onSearch: () =>
                                _openCourseSearch(innerContext, ref),
                            onSettings: _openSettings,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                bottomNavigationBar: Consumer(
                  builder: (context, ref, _) {
                    final selectedWeek = ref.watch(selectedWeekProvider);
                    return ScheduleBottomBar(
                      zoomController: _zoomController,
                      weekRulerController: _rulerController,
                      currentWeek: currentWeek,
                      selectedWeek: selectedWeek,
                      totalWeeks: totalWeeks,
                      now: now,
                      semesterStart: semester?.startDate,
                      onBackToCurrent: () {
                        if (currentWeek != null) {
                          _animateToWeek(currentWeek, totalWeeks);
                        }
                      },
                      onTapScheduleInZoom: () {
                        _zoomController.exitToWeek(
                          reduceMotion: AppMotion.reduceMotion(context),
                        );
                      },
                      onTapToday: () => _handleTapToday(
                        semester: semester,
                        currentWeek: currentWeek,
                        selectedWeek: selectedWeek,
                        now: now,
                      ),
                      onBlockedNoCurrentWeek: () =>
                          _showNoCurrentWeekMessage(semester, now),
                      onJumpToPageSilently: _jumpToPageSilently,
                      onPrepareOpenRuler: _prepareOpenRuler,
                    );
                  },
                ),
                body: _ZoomableScheduleBody(
                  pageController: _pageController,
                  zoomController: _zoomController,
                  totalWeeks: totalWeeks,
                  semesterId: semester?.id,
                  scaffoldBg: scaffoldBg,
                  now: widget.now,
                  accessibleNavigation:
                      MediaQuery.accessibleNavigationOf(context),
                  onScrollNotification: _handlePageScrollNotification,
                  onPageChanged: (index) {
                    final week = index + 1;
                    if (week != ref.read(selectedWeekProvider)) {
                      if (_userDraggingPageView &&
                          !_inProgrammaticJump &&
                          _programmaticActivity == null &&
                          !_zoomController.isZoomed) {
                        AppHaptics.tick();
                      }
                      _syncingFromPageView = true;
                      try {
                        ref
                            .read(selectedWeekProvider.notifier)
                            .goTo(week, totalWeeks: totalWeeks);
                      } finally {
                        _syncingFromPageView = false;
                      }
                    }
                  },
                  onImport: _openImport,
                  onWebViewImport: _openWebViewImport,
                  onTapDayHeader: (week, dayIndex) => _handleTapDayHeader(
                    week: week,
                    dayIndex: dayIndex,
                    currentWeek: currentWeek,
                    now: now,
                  ),
                ),
              ),
            ),
            // 周标尺路由级浮层：仅在标尺展开或收起期间挂载，底栏原地伸展且不触动网格占位。
            ValueListenableBuilder<bool>(
              valueListenable: _rulerController.visibleNotifier,
              builder: (context, visible, _) {
                if (!visible) return const SizedBox.shrink();
                return Consumer(
                  builder: (context, ref, _) {
                    final courses =
                        ref.watch(scheduleCoursesProvider).valueOrNull ??
                            const <Course>[];
                    final fullWeeks =
                        ref.watch(scheduleFullWeekCoursesProvider).valueOrNull ??
                            const <FullWeekCourse>[];
                    final counts = computeWeekCourseCounts(
                      courses: courses,
                      fullWeekCourses: fullWeeks,
                      totalWeeks: totalWeeks,
                    );
                    return WeekRulerOverlay(
                      controller: _rulerController,
                      totalWeeks: totalWeeks,
                      currentWeek: currentWeek,
                      semesterStart: semester?.startDate,
                      weekCourseCounts: counts,
                      now: now,
                    );
                  },
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  bool _handlePageScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 ||
        notification.metrics.axis != Axis.horizontal) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      if (notification.dragDetails != null) {
        // 用户手指触碰并拖动：立刻接管并退出程序翻周态。
        _userDraggingPageView = true;
        _programmaticActivity = null;
      }
    } else if (notification is ScrollEndNotification) {
      _userDraggingPageView = false;
      _programmaticActivity = null;
    }
    return false;
  }

  /// 把选中的周写成当前学期的手动当前周并提示。
  Future<void> _setCurrentWeek(int week) async {
    final semester = ref.read(activeSemesterProvider).valueOrNull;
    if (semester == null) return;
    try {
      await ref
          .read(semesterMutationsProvider)
          .save(semester.copyWith(currentWeekOverride: week));
    } catch (e) {
      AppHaptics.error();
      if (mounted) showMessage(context, '保存失败：$e');
      return;
    }
    if (!mounted) return;
    AppHaptics.success();
    if (ref.read(selectedWeekProvider) != week) {
      _animateToWeek(week, semester.totalWeeks);
    }
    showMessage(context, '当前周已改为第 $week 周', replace: true);
  }

  void _jumpToPageSilently(int page) {
    if (!_pageController.hasClients) return;
    _userDraggingPageView = false;
    _programmaticActivity = null;
    _inProgrammaticJump = true;
    try {
      _pageController.jumpToPage(page);
    } finally {
      _inProgrammaticJump = false;
    }
  }

  void _schedulePageSync(int week, {bool force = false}) {
    final target = week - 1;
    if (!force &&
        _pageController.hasClients &&
        _pageController.position.hasContentDimensions &&
        (_pageController.page ?? target).round() == target) {
      return;
    }
    if (_pageSyncScheduled) return;
    _pageSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pageSyncScheduled = false;
      if (!mounted || !_pageController.hasClients) return;
      if (_programmaticActivity != null ||
          _userDraggingPageView ||
          _zoomController.isZoomed) {
        return;
      }
      final latestTarget = ref.read(selectedWeekProvider) - 1;
      if ((_pageController.page ?? latestTarget).round() != latestTarget) {
        _jumpToPageSilently(latestTarget);
      }
    });
  }

  /// 程序跳周 / 回本周（全程零 tick）：
  /// - 系统开启「移除动画」时直接 `jumpToPage`；
  /// - 距离 > 2 页时先 `jumpToPage` 到目标相邻 2 页，跳过中间页构建；
  /// - 最后 ≤ 2 页使用 `AppMotion.settle`（不过冲、可随时被手指触摸打断）滑到位。
  void _animateToWeek(int week, int totalWeeks) {
    final safeWeek = clampWeek(week, totalWeeks);
    final targetPage = safeWeek - 1;
    if (!_pageController.hasClients || AppMotion.reduceMotion(context)) {
      if (_pageController.hasClients) {
        _jumpToPageSilently(targetPage);
      } else {
        ref
            .read(selectedWeekProvider.notifier)
            .goTo(safeWeek, totalWeeks: totalWeeks);
      }
      return;
    }

    final position = _pageController.position;
    if (!position.hasViewportDimension ||
        position is! ScrollPositionWithSingleContext) {
      _jumpToPageSilently(targetPage);
      return;
    }

    final currentPage =
        _pageController.page ?? (ref.read(selectedWeekProvider) - 1).toDouble();
    final jumpStartPage = computeFarWeekJumpStartPage(
      currentPage: currentPage,
      targetPage: targetPage,
    );
    final previousVelocity =
        jumpStartPage != null ? 0.0 : (_programmaticActivity?.velocity ?? 0.0);

    _userDraggingPageView = false;
    if (jumpStartPage != null) {
      _jumpToPageSilently(jumpStartPage);
    }

    final targetPixels = targetPage *
        position.viewportDimension *
        _pageController.viewportFraction;
    if ((position.pixels - targetPixels).abs() <= 0.5) {
      _jumpToPageSilently(targetPage);
      return;
    }

    final simulation = ScrollSpringSimulation(
      AppMotion.settle,
      position.pixels,
      targetPixels,
      previousVelocity,
      tolerance: position.physics.toleranceFor(position),
    );
    final activity = BallisticScrollActivity(
      position,
      simulation,
      position.context.vsync,
      false, // 不拦截触摸，用户随时可上手接管
    );
    _programmaticActivity = activity;
    position.beginActivity(activity);
  }

  /// 弹出课程搜索，选中后展示详情并支持跳到该周。
  /// [innerContext] 位于 `StaticBlurBackdropHost` 与 `ScheduleAnchorScope` 内层，
  /// 确保搜索结果详情能拿到静态模糊背景，点击编辑后返回能缩回对应网格卡片。
  Future<void> _openCourseSearch(
    BuildContext innerContext,
    WidgetRef ref,
  ) async {
    final totalWeeks =
        ref.read(activeSemesterProvider).valueOrNull?.totalWeeks ?? 18;
    final course = await showSearch<Course?>(
      context: innerContext,
      delegate: CourseSearchDelegate(ref),
    );
    if (!mounted || !innerContext.mounted || course == null) return;
    final sectionTimes = ref.read(sectionTimesProvider);
    showCourseDetailSheet(
      innerContext,
      course,
      sectionTimes,
      resolvePageReturnAnchor: () => _anchorRegistry.resolveCourse(course.id),
      onJumpToWeek: () {
        if (course.weeks.isNotEmpty) {
          if (_zoomController.isZoomed) {
            _zoomController.exitToWeek(
              reduceMotion: AppMotion.reduceMotion(context),
              syncPage: false,
            );
          }
          _animateToWeek(course.weeks.first, totalWeeks);
        }
      },
    );
  }
}

/// 课表主体区：隔离 `isZoomed` 离散切换并按页缓存 `WeekView` 实例，
/// 确保整周翻周与进入/退出单日态均零重建 `WeekView` 与课程卡片；
/// 单日态锁住 `PageView` 内置拖动并由单一连续天数 `day` 手势直接驱动横向滑动与跨周。
class _ZoomableScheduleBody extends StatefulWidget {
  final PageController pageController;
  final ScheduleZoomController zoomController;
  final int totalWeeks;
  final String? semesterId;
  final Color scaffoldBg;
  final DateTime Function()? now;
  final bool accessibleNavigation;
  final bool Function(ScrollNotification) onScrollNotification;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onImport;
  final VoidCallback onWebViewImport;
  final void Function(int week, int dayIndex) onTapDayHeader;

  const _ZoomableScheduleBody({
    required this.pageController,
    required this.zoomController,
    required this.totalWeeks,
    required this.semesterId,
    required this.scaffoldBg,
    required this.now,
    required this.accessibleNavigation,
    required this.onScrollNotification,
    required this.onPageChanged,
    required this.onImport,
    required this.onWebViewImport,
    required this.onTapDayHeader,
  });

  @override
  State<_ZoomableScheduleBody> createState() => _ZoomableScheduleBodyState();
}

class _ZoomableScheduleBodyState extends State<_ZoomableScheduleBody> {
  final Map<int, Widget> _pageCache = <int, Widget>{};

  @override
  void didUpdateWidget(covariant _ZoomableScheduleBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.semesterId != widget.semesterId ||
        oldWidget.totalWeeks != widget.totalWeeks ||
        oldWidget.scaffoldBg != widget.scaffoldBg ||
        !identical(oldWidget.pageController, widget.pageController) ||
        !identical(oldWidget.zoomController, widget.zoomController) ||
        !identical(oldWidget.now, widget.now)) {
      _pageCache.clear();
    }
  }

  Widget _buildCachedPage(BuildContext context, int index) {
    return _pageCache.putIfAbsent(index, () {
      final week = index + 1;
      return CustomPaint(
        foregroundPainter: _WeekFade(
          widget.pageController,
          widget.zoomController,
          index,
          widget.scaffoldBg,
        ),
        child: RepaintBoundary(
          key: PageStorageKey((widget.semesterId, week)),
          child: WeekView(
            key: ValueKey(week),
            selectedWeek: week,
            now: widget.now,
            zoomController: widget.zoomController,
            onImport: widget.onImport,
            onWebViewImport: widget.onWebViewImport,
            onTapDayHeader: (dayIndex) => widget.onTapDayHeader(week, dayIndex),
          ),
        ),
      );
    });
  }

  double _resolveColumnViewportWidth() {
    final box = context.findRenderObject() as RenderBox?;
    final width = (box != null && box.hasSize && box.size.width > 0.0)
        ? box.size.width
        : MediaQuery.sizeOf(context).width;
    return math.max(1.0, width - WeekView.timeAxisWidth);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.zoomController.isZoomedNotifier,
      builder: (context, isZoomed, _) {
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart:
              isZoomed ? (_) => widget.zoomController.beginDayDrag() : null,
          onHorizontalDragUpdate: isZoomed
              ? (details) {
                  final dx = details.primaryDelta ?? 0.0;
                  // 手指向左滑（dx < 0）-> 天数增大（下一天），1:1 匹配单列宽。
                  widget.zoomController.updateDayDrag(
                    -dx / _resolveColumnViewportWidth(),
                  );
                }
              : null,
          onHorizontalDragEnd: isZoomed
              ? (details) {
                  final vx = details.primaryVelocity ?? 0.0;
                  widget.zoomController.endDayDrag(
                    velocityDaysPerSec: -vx / _resolveColumnViewportWidth(),
                    reduceMotion: AppMotion.reduceMotion(context),
                  );
                }
              : null,
          onHorizontalDragCancel: isZoomed
              ? () => widget.zoomController.cancelDayDrag(
                    reduceMotion: AppMotion.reduceMotion(context),
                  )
              : null,
          child: NotificationListener<ScrollNotification>(
            onNotification: widget.onScrollNotification,
            child: PageView.builder(
              controller: widget.pageController,
              itemCount: widget.totalWeeks,
              // 普通翻页只构建可见周；辅助导航需要相邻页接收跨页焦点。
              allowImplicitScrolling: widget.accessibleNavigation,
              // 由 _SchedulePagePhysics 直接承接分页吸附与单次过冲仿真，
              // 避免 PageView 内置 _kPagePhysics 绕过自定义 createBallisticSimulation。
              pageSnapping: false,
              physics: isZoomed
                  ? const NeverScrollableScrollPhysics()
                  : const _SchedulePagePhysics(
                      parent: BouncingScrollPhysics(),
                    ),
              onPageChanged: widget.onPageChanged,
              itemBuilder: _buildCachedPage,
            ),
          ),
        );
      },
    );
  }
}

/// 顶栏标题内容：
/// - 整周态：主标题「第 N 周」（随 `PageController.page` 连续滚动）+ 今天日期副标题 `M月D日 周X`；
/// - 单日态：随 `zoom` 过渡为主标题「今天」或「周一..周日」，副标题变为 `M月D日 · 第 N 周`。
class _ScheduleTitleContent extends StatelessWidget {
  final PageController pageController;
  final ScheduleZoomController zoomController;
  final int fallbackWeek;
  final int totalWeeks;
  final int? currentWeek;
  final DateTime? semesterStart;
  final DateTime now;
  final String weekSubtitle;

  const _ScheduleTitleContent({
    required this.pageController,
    required this.zoomController,
    required this.fallbackWeek,
    required this.totalWeeks,
    required this.currentWeek,
    required this.semesterStart,
    required this.now,
    required this.weekSubtitle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = theme.textTheme.titleLarge?.copyWith(
      fontSize: 23,
      fontWeight: FontWeight.w700,
      height: 1.12,
      letterSpacing: -0.3,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.2,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final reduceMotion = AppMotion.reduceMotion(context);

    return AnimatedBuilder(
      animation: zoomController.repaintListenable,
      builder: (context, _) {
        final z = zoomController.clampedZoom;
        final visuals = computeScheduleTitleZoomVisuals(z);
        final focusedWeek = zoomController.focusedWeek;
        final focusedWeekday = zoomController.focusedWeekday;
        final isViewingToday = currentWeek != null &&
            focusedWeek == currentWeek &&
            focusedWeekday == now.weekday;
        final dayTitle = isViewingToday
            ? '今天'
            : '周${AppConstants.weekdayLabels[focusedWeekday - 1]}';

        String daySubtitle;
        if (isViewingToday) {
          daySubtitle = '${now.month}月${now.day}日 · 第 $focusedWeek 周';
        } else if (semesterStart != null) {
          final date = dateForWeekday(
            semesterStart!,
            focusedWeek,
            focusedWeekday,
          );
          daySubtitle = '${date.month}月${date.day}日 · 第 $focusedWeek 周';
        } else {
          daySubtitle = '第 $focusedWeek 周';
        }

        final Widget titleWidget;
        if (z <= 0.001) {
          titleWidget = _PageDrivenWeekTitle(
            pageController: pageController,
            fallbackWeek: fallbackWeek,
            totalWeeks: totalWeeks,
            style: titleStyle,
          );
        } else if (z >= 0.999 || reduceMotion) {
          titleWidget = Text(
            visuals.showDaySubtitle ? dayTitle : '第 $fallbackWeek 周',
            key: Key(
              visuals.showDaySubtitle
                  ? 'schedule-day-title-text'
                  : 'schedule-week-title-text',
            ),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: titleStyle,
          );
        } else {
          titleWidget = ClipRect(
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                // 保持与单行标题等高的隐形占位，避免 zoom ≈ 0.5 交叉瞬间 Stack 高度塌缩导致标题跳动。
                IgnorePointer(
                  child: ExcludeSemantics(
                    child: Opacity(
                      opacity: 0.0,
                      child: Text(
                        '今天',
                        maxLines: 1,
                        softWrap: false,
                        style: titleStyle,
                      ),
                    ),
                  ),
                ),
                if (visuals.weekOpacity > 0.005)
                  Transform.translate(
                    offset: Offset(0, visuals.weekOffsetY),
                    child: Opacity(
                      opacity: visuals.weekOpacity,
                      child: _PageDrivenWeekTitle(
                        pageController: pageController,
                        fallbackWeek: fallbackWeek,
                        totalWeeks: totalWeeks,
                        style: titleStyle,
                      ),
                    ),
                  ),
                if (visuals.dayOpacity > 0.005)
                  Transform.translate(
                    offset: Offset(0, visuals.dayOffsetY),
                    child: Opacity(
                      opacity: visuals.dayOpacity,
                      child: Text(
                        dayTitle,
                        key: const Key('schedule-day-title-text'),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: titleStyle,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            titleWidget,
            const SizedBox(height: 1),
            Text(
              visuals.showDaySubtitle ? daySubtitle : weekSubtitle,
              key: const Key('schedule-title-subtitle'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: subtitleStyle,
            ),
          ],
        );
      },
    );
  }
}

/// 由 `PageController.page` 直接驱动的连续滚动周标题（任意帧误差 < 2%）。
///
/// 停稳在整数页时渲染单一完整文本 `第 N 周`，便于语义与查找；拖动或滑页途中
/// 仅垂直滚动中间数字，静止后零活动 Ticker。
class _PageDrivenWeekTitle extends StatelessWidget {
  final PageController pageController;
  final int fallbackWeek;
  final int totalWeeks;
  final TextStyle? style;

  const _PageDrivenWeekTitle({
    required this.pageController,
    required this.fallbackWeek,
    required this.totalWeeks,
    required this.style,
  });

  double _currentPage() {
    if (pageController.hasClients &&
        pageController.position.hasContentDimensions) {
      return pageController.page ?? (fallbackWeek - 1).toDouble();
    }
    return (fallbackWeek - 1).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = AppMotion.reduceMotion(context);
    return AnimatedBuilder(
      animation: pageController,
      builder: (context, _) {
        final roll = computeWeekTitleRoll(
          page: _currentPage(),
          totalWeeks: totalWeeks,
        );
        if (roll.isSettled || reduceMotion) {
          return Text(
            '第 ${roll.settledWeek} 周',
            key: const Key('schedule-week-title-text'),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: style,
          );
        }
        return Semantics(
          label: '第 ${roll.settledWeek} 周',
          excludeSemantics: true,
          child: Row(
            key: const Key('schedule-week-title-rolling'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('第 ', maxLines: 1, softWrap: false, style: style),
              ClipRect(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Opacity(
                      opacity: 0.0,
                      child: Text(
                        '${roll.upperWeek}',
                        maxLines: 1,
                        softWrap: false,
                        style: style,
                      ),
                    ),
                    FractionalTranslation(
                      key: const Key('schedule-week-digit-lower'),
                      translation: Offset(0, -roll.fraction),
                      child: Opacity(
                        opacity: (1.0 - roll.fraction).clamp(0.0, 1.0),
                        child: Text(
                          '${roll.lowerWeek}',
                          maxLines: 1,
                          softWrap: false,
                          style: style,
                        ),
                      ),
                    ),
                    FractionalTranslation(
                      key: const Key('schedule-week-digit-upper'),
                      translation: Offset(0, 1.0 - roll.fraction),
                      child: Opacity(
                        opacity: roll.fraction.clamp(0.0, 1.0),
                        child: Text(
                          '${roll.upperWeek}',
                          maxLines: 1,
                          softWrap: false,
                          style: style,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Text(' 周', maxLines: 1, softWrap: false, style: style),
            ],
          ),
        );
      },
    );
  }
}

List<Shadow>? _topCapsuleIconShadows(
  Brightness brightness,
  LiquidGlassRenderMode mode,
) {
  if (mode == LiquidGlassRenderMode.accessibilitySolid) return null;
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

/// 顶栏右侧 44 dp 高液态玻璃胶囊，容纳搜索（静默打开）与设置（触发 press 打开）两个图标。
class _TopActionsCapsule extends StatelessWidget {
  final GlobalKey settingsKey;
  final VoidCallback onSearch;
  final VoidCallback onSettings;

  const _TopActionsCapsule({
    required this.settingsKey,
    required this.onSearch,
    required this.onSettings,
  });

  static const double height = 44.0;
  static const double radius = height * 0.5;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final mode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: LiquidGlassVariant.capsule,
    );
    final iconShadows = _topCapsuleIconShadows(brightness, mode);

    return SizedBox(
      key: const Key('schedule-top-actions-capsule'),
      height: height,
      child: LiquidGlassSurface(
        variant: LiquidGlassVariant.capsule,
        borderRadius: BorderRadius.circular(radius),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _CapsuleIconButton(
              icon: Icons.search_rounded,
              tooltip: '搜索课程',
              iconShadows: iconShadows,
              onTap: onSearch,
            ),
            KeyedSubtree(
              key: settingsKey,
              child: _CapsuleIconButton(
                icon: Icons.settings_outlined,
                tooltip: '设置',
                iconShadows: iconShadows,
                onTap: onSettings,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CapsuleIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final List<Shadow>? iconShadows;
  final VoidCallback onTap;

  const _CapsuleIconButton({
    required this.icon,
    required this.tooltip,
    required this.iconShadows,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = Theme.of(context).colorScheme.onSurface;
    return TactilePress(
      pressedScale: 0.90,
      onTap: onTap,
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Center(
              child: Icon(
                icon,
                size: 21,
                color: iconColor,
                shadows: iconShadows,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 翻页只重绘遮罩，不重建组件，也不缩放中文课程表触发 Impeller 重建字形图集；
/// 单日态跨周平滑过渡时自动淡去，让周日→下周一与周内切天视觉完全连贯。
class _WeekFade extends CustomPainter {
  final PageController controller;
  final ScheduleZoomController zoomController;
  final int index;
  final Color background;

  _WeekFade(this.controller, this.zoomController, this.index, this.background)
      : super(
          repaint: Listenable.merge([controller, zoomController.zoomListenable]),
        );

  @override
  void paint(Canvas canvas, Size size) {
    if (!controller.hasClients || !controller.position.hasContentDimensions) {
      return;
    }
    final zoomFactor = 1.0 - zoomController.clampedZoom;
    if (zoomFactor <= 0.001) return;
    final distance = ((controller.page ?? index.toDouble()) - index).abs();
    if (distance == 0) return;
    final color = background.withValues(
      alpha: distance.clamp(0.0, 1.0) * 0.08 * zoomFactor,
    );
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_WeekFade oldDelegate) =>
      controller != oldDelegate.controller ||
      zoomController != oldDelegate.zoomController ||
      index != oldDelegate.index ||
      background != oldDelegate.background;
}

/// 翻周分页物理：采用 `AppMotion.pageFling`（360 ms，bounce 0.205）继承手指速度，
/// 正常力度甩动产生 1%–2% 页宽的克制过冲，到达过冲峰值后以临界阻尼 `AppMotion.exit`
/// 平滑落回目标页（C¹ 连续、零二次反向下冲），避免尾帧 < 1 dp 振荡误触发已离屏周的 30 门课重建。
class _SchedulePagePhysics extends PageScrollPhysics {
  const _SchedulePagePhysics({super.parent});

  @override
  SpringDescription get spring => AppMotion.pageFling;

  @override
  _SchedulePagePhysics applyTo(ScrollPhysics? ancestor) {
    return _SchedulePagePhysics(parent: buildParent(ancestor));
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final base = super.createBallisticSimulation(position, velocity);
    if (base is! ScrollSpringSimulation) return base;
    return _SingleOvershootPageSimulation.tryWrap(
          base: base,
          start: position.pixels,
        ) ??
        base;
  }
}

/// 保留首次自然过冲峰值、峰值后切换临界阻尼单调落位的分页仿真器。
///
/// 在过冲峰值 `t_peak` 处速度恰好为 0，与临界阻尼回落段实现位置与速度双重连续（C¹），
/// 彻底消除欠阻尼尾段微幅二次下冲导致的离屏 `WeekView` 瞬时重挂载抖动。
class _SingleOvershootPageSimulation extends Simulation {
  final ScrollSpringSimulation _overshootPhase;
  final ScrollSpringSimulation _settlePhase;
  final double _peakTime;

  _SingleOvershootPageSimulation._({
    required ScrollSpringSimulation overshootPhase,
    required ScrollSpringSimulation settlePhase,
    required double peakTime,
  })  : _overshootPhase = overshootPhase,
        _settlePhase = settlePhase,
        _peakTime = peakTime,
        super(tolerance: overshootPhase.tolerance);

  static _SingleOvershootPageSimulation? tryWrap({
    required ScrollSpringSimulation base,
    required double start,
  }) {
    final target = base.x(10.0);
    final travel = target - start;
    if (travel.abs() <= base.tolerance.distance) return null;
    final dir = travel.sign;

    // 扫描找到首次越过 target 后速度归零的过冲峰值区间，再二分定位精确 t_peak。
    const step = 0.005;
    double? prevT;
    var crossedTarget = false;
    for (var t = step; t <= 1.2; t += step) {
      final pos = base.x(t);
      final vel = base.dx(t);
      if ((pos - target) * dir > 0.0) {
        crossedTarget = true;
      }
      if (crossedTarget && vel * dir <= 0.0) {
        var lo = prevT ?? 0.0;
        var hi = t;
        for (var i = 0; i < 20; i++) {
          final mid = (lo + hi) * 0.5;
          if (base.dx(mid) * dir > 0.0) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        final peakTime = (lo + hi) * 0.5;
        final peakPos = base.x(peakTime);
        if ((peakPos - target) * dir <= base.tolerance.distance) {
          return null;
        }
        final settle = ScrollSpringSimulation(
          AppMotion.exit,
          peakPos,
          target,
          0.0,
          tolerance: base.tolerance,
        );
        return _SingleOvershootPageSimulation._(
          overshootPhase: base,
          settlePhase: settle,
          peakTime: peakTime,
        );
      }
      prevT = t;
    }
    return null;
  }

  @override
  double x(double time) {
    if (time <= _peakTime) return _overshootPhase.x(time);
    return _settlePhase.x(time - _peakTime);
  }

  @override
  double dx(double time) {
    if (time <= _peakTime) return _overshootPhase.dx(time);
    return _settlePhase.dx(time - _peakTime);
  }

  @override
  bool isDone(double time) =>
      time > _peakTime && _settlePhase.isDone(time - _peakTime);
}

enum _TitleMenuAction {
  jump,
  setCurrent,
  semesterManage,
  manualAdd,
  webviewImport,
  fileImport,
}

const List<GlassPillMenuItem<_TitleMenuAction>> _titleAddMenuItems = [
  GlassPillMenuItem(
    value: _TitleMenuAction.manualAdd,
    icon: Icons.edit_outlined,
    label: '手动添加',
    iconBadgeColor: Color(0xFF3568D4),
    growsIntoPage: true,
  ),
  GlassPillMenuItem(
    value: _TitleMenuAction.webviewImport,
    icon: Icons.school_outlined,
    label: '教务系统导入',
    iconBadgeColor: Color(0xFF1F9D76),
  ),
  GlassPillMenuItem(
    value: _TitleMenuAction.fileImport,
    icon: Icons.file_upload_outlined,
    label: '文件导入',
    iconBadgeColor: Color(0xFFD97706),
    growsIntoPage: true,
  ),
];
