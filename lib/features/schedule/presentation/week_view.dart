import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/theme/course_card_color.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/glass_pill_menu.dart';
import 'package:recess/core/widgets/load_failed_view.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';
import 'package:recess/features/schedule/domain/today_zoom_math.dart';
import 'package:recess/features/schedule/presentation/schedule_anchor_registry.dart';
import 'package:recess/features/schedule/presentation/schedule_zoom_controller.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';
import 'package:recess/features/settings/application/current_time_line_provider.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';
import 'course_detail_sheet.dart';

export 'package:recess/core/theme/course_card_color.dart' show courseCardColor;

/// 每节高度（px）。节次多到超出屏幕时网格区可纵向滚动。
const double _sectionHeight = 56.0;

/// 卡片与节格之间的留白。
const double _cardInset = 2.0;

/// 左侧时间轴宽度。
const double _timeAxisWidth = 36.0;

/// 表格底部在系统导航条之外额外留出的空白。
const double _bottomGap = 24.0;

const _cardBorderRadius =
    BorderRadius.all(Radius.circular(kCardNarrowBorderRadius));
const _wideCardBorderRadius =
    BorderRadius.all(Radius.circular(kCardWideBorderRadius));
const _cardPadding = EdgeInsets.fromLTRB(5, 5, 4, 4);
final Color _cardLocationColor = Colors.white.withValues(alpha: 0.9);

/// 周视图课程表：左侧节次时间轴 + 右侧 7 天列，课程卡片按节次定位。
///
/// - 七列几何变形通过 `CustomMultiChildLayout` 直接监听 [zoomController] 执行 relayout，
///   缩放与切天过程中不触发周视图或 30 张课程卡片重建，亦不引入 `LayoutBuilder`；
/// - 点击课程卡片弹出详情，长按浮起卡片并展开悬浮胶囊快捷操作菜单。
class WeekView extends ConsumerStatefulWidget {
  /// 左侧时间轴固定宽度，供外部手势计算单列可视宽复用，避免魔法数字漂移。
  static const double timeAxisWidth = _timeAxisWidth;

  final int selectedWeek;
  final VoidCallback? onImport;
  final VoidCallback? onWebViewImport;
  final DateTime Function()? now;

  /// 单日放大视图共享控制器；独立挂载周视图（如单测）时可省略，默认停在整周态。
  final ScheduleZoomController? zoomController;

  /// 点击星期条中某一天（0=周一 .. 6=周日）的回调。
  final ValueChanged<int>? onTapDayHeader;

  const WeekView({
    super.key,
    required this.selectedWeek,
    this.onImport,
    this.onWebViewImport,
    this.now,
    this.zoomController,
    this.onTapDayHeader,
  });

  @override
  ConsumerState<WeekView> createState() => _WeekViewState();
}

class _WeekViewState extends ConsumerState<WeekView> {
  final _GridMetrics _gridMetrics = _GridMetrics();
  late final _WeekScrollController _scrollController = _WeekScrollController(
    resolveSharedOffset: () => widget.zoomController?.sharedVerticalOffset,
  )..addListener(_handleVerticalScroll);

  WeekVerticalScrollBinding? _scrollBinding;
  ScheduleZoomController? _boundZoomController;
  int? _boundWeek;
  ScheduleZoomController? _acquiredZoomController;
  int? _acquiredPageIndex;

  // 供「进入今天自动滚到可视区上三分之一处」读取当前周的实时时间轴参数。
  double? _lastTodayTimeOffsetY;
  bool _hasComputedTodayTimeOffset = false;

  @override
  void initState() {
    super.initState();
    _syncZoomPageAcquisition();
    _syncZoomScrollBinding();
  }

  @override
  void didUpdateWidget(covariant WeekView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedWeek != widget.selectedWeek) {
      _hasComputedTodayTimeOffset = false;
      _lastTodayTimeOffsetY = null;
    }
    if (!identical(oldWidget.zoomController, widget.zoomController) ||
        oldWidget.selectedWeek != widget.selectedWeek) {
      _syncZoomPageAcquisition();
      _syncZoomScrollBinding();
    }
  }

  @override
  void dispose() {
    _unbindZoomScroll();
    _releaseZoomPageAcquisition();
    _scrollController.removeListener(_handleVerticalScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _syncZoomPageAcquisition() {
    final nextController = widget.zoomController;
    final nextPage = widget.selectedWeek - 1;
    if (identical(_acquiredZoomController, nextController) &&
        _acquiredPageIndex == nextPage) {
      return;
    }
    // 先 acquire 新页再 release 旧页：同页切换时引用计数不断零，绝不误销毁活跃 ValueNotifier。
    nextController?.acquirePage(nextPage);
    _releaseZoomPageAcquisition();
    _acquiredZoomController = nextController;
    _acquiredPageIndex = nextController == null ? null : nextPage;
  }

  void _releaseZoomPageAcquisition() {
    final prevController = _acquiredZoomController;
    final prevPage = _acquiredPageIndex;
    _acquiredZoomController = null;
    _acquiredPageIndex = null;
    if (prevController != null && prevPage != null) {
      prevController.releasePage(prevPage);
    }
  }

  void _syncZoomScrollBinding() {
    final nextController = widget.zoomController;
    final nextWeek = widget.selectedWeek;
    if (identical(_boundZoomController, nextController) &&
        _boundWeek == nextWeek) {
      return;
    }
    _unbindZoomScroll();
    _boundZoomController = nextController;
    _boundWeek = nextWeek;
    if (nextController == null) return;

    final binding = WeekVerticalScrollBinding(
      readOffset: () =>
          _scrollController.hasClients ? _scrollController.offset : null,
      jumpToOffset: _jumpVerticalOffsetSafely,
      scrollToCurrentTime: _scrollToCurrentTime,
    );
    _scrollBinding = binding;
    nextController.registerScrollBinding(nextWeek, binding);
  }

  void _unbindZoomScroll() {
    final binding = _scrollBinding;
    final controller = _boundZoomController;
    final week = _boundWeek;
    if (binding != null && controller != null && week != null) {
      controller.unregisterScrollBinding(week, binding);
    }
    _scrollBinding = null;
    _boundZoomController = null;
    _boundWeek = null;
  }

  void _handleVerticalScroll() {
    final controller = widget.zoomController;
    if (controller == null || !_scrollController.hasClients) return;
    controller.notifyUserVerticalScroll(
      widget.selectedWeek,
      _scrollController.offset,
    );
  }

  void _jumpVerticalOffsetSafely(double offset) {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (!pos.hasContentDimensions) return;
    final target = offset.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((pos.pixels - target).abs() > 0.25) {
      _scrollController.jumpTo(target);
    }
  }

  bool _scrollToCurrentTime({
    required bool animate,
    required bool reduceMotion,
  }) {
    // 首帧尚未完成课程数据构建时不得提前消费滚到当前时刻请求。
    if (!_hasComputedTodayTimeOffset) return false;
    final timeOffset = _lastTodayTimeOffsetY;
    if (timeOffset == null) {
      // 已完成计算且当前时刻不在已配置的节次作息范围内，无需滚动，消费请求。
      return true;
    }
    if (!_scrollController.hasClients) return false;
    final pos = _scrollController.position;
    if (!pos.hasViewportDimension || !pos.hasContentDimensions) return false;

    final target = computeScrollOffsetForTime(
      timeOffsetY: timeOffset,
      viewportHeight: pos.viewportDimension,
      maxScrollExtent: pos.maxScrollExtent,
    );
    if ((pos.pixels - target).abs() <= 0.5) {
      widget.zoomController
          ?.notifyUserVerticalScroll(widget.selectedWeek, target);
      return true;
    }

    if (reduceMotion || !animate || pos is! ScrollPositionWithSingleContext) {
      _scrollController.jumpTo(target);
      widget.zoomController
          ?.notifyUserVerticalScroll(widget.selectedWeek, target);
      return true;
    }

    // 动画滚动期间由 _handleVerticalScroll 连续同步偏移，避免相邻周先瞬跳终值再回拉。
    final simulation = ScrollSpringSimulation(
      AppMotion.settle,
      pos.pixels,
      target,
      0.0,
      tolerance: pos.physics.toleranceFor(pos),
    );
    final activity = BallisticScrollActivity(
      pos,
      simulation,
      pos.context.vsync,
      false,
    );
    pos.beginActivity(activity);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final timeLineSettings = ref.watch(currentTimeLineSettingsProvider);
    final courseIndexAsync = ref.watch(courseWeekIndexProvider);
    final sectionTimes = ref.watch(sectionTimesProvider);
    final maxTimedSection = ref.watch(maxTimedSectionProvider);
    // 只取一次当前日期，避免多次 DateTime.now() 在午夜边界不一致。
    final currentTime = (widget.now ?? DateTime.now)();
    final todayWeekday = currentTime.weekday; // 1..7

    final textScaler = MediaQuery.textScalerOf(context);
    // 节高随系统字号缩放（clamp 1.0–1.6）：大字号下自动加高避免挤压。
    final sectionHeight =
        _sectionHeight * (textScaler.scale(12) / 12).clamp(1.0, 1.6);

    // 学期开学日期，用于推算选中周每天的实际日期。
    final semesterAsync = ref.watch(activeSemesterProvider);
    final semester = semesterAsync.valueOrNull;
    final semesterStart = semester?.startDate;
    // 仅当查看的是当前周时，才在表头标示"今天"并显示当前时间线。
    final currentWeek =
        semester != null ? teachingWeekOf(semester, currentTime) : null;
    final isCurrentWeek =
        currentWeek != null && currentWeek == widget.selectedWeek;

    final fullWeekIndex = ref.watch(fullWeekCourseIndexProvider);
    final weekFullWeek = fullWeekIndex.forWeek(widget.selectedWeek);
    final pageIndex = widget.selectedWeek - 1;

    return Column(
      children: [
        _DayHeaderRow(
          todayWeekday: todayWeekday,
          semesterStart: semesterStart,
          selectedWeek: widget.selectedWeek,
          isCurrentWeek: isCurrentWeek,
          zoomController: widget.zoomController,
          onTapDay: widget.onTapDayHeader,
        ),
        if (weekFullWeek.isNotEmpty)
          _AllDayRow(courses: weekFullWeek, paletteStyle: paletteStyle),
        Expanded(
          // 当前学期（上游）失败时不能当作无课程：同样进入失败重试状态。
          child: semesterAsync.hasError && !semesterAsync.isLoading
              ? LoadFailedView(
                  title: '课表加载失败',
                  message: '课程数据没有读取出来，点击重试重新加载',
                  onRetry: () => _retryReload(ref),
                )
              : courseIndexAsync.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => LoadFailedView(
                    title: '课表加载失败',
                    message: '课程数据没有读取出来，点击重试重新加载',
                    onRetry: () => _retryReload(ref),
                  ),
                  data: (courseIndex) {
                    final byDay = courseIndex.daysForWeek(widget.selectedWeek);
                    final sectionCount =
                        courseIndex.visibleSectionCount(maxTimedSection);
                    final totalHeight = sectionCount * sectionHeight;

                    _lastTodayTimeOffsetY = isCurrentWeek
                        ? currentTimeOffsetY(
                            now: currentTime,
                            sectionTimes: sectionTimes,
                            sectionCount: sectionCount,
                            sectionHeight: sectionHeight,
                          )
                        : null;
                    _hasComputedTodayTimeOffset = true;
                    if (isCurrentWeek) {
                      widget.zoomController
                          ?.retryPendingScrollToNow(widget.selectedWeek);
                    }

                    if (byDay == null) {
                      final zoom = widget.zoomController;
                      if (zoom == null) {
                        return _buildEmptyWeekBody(
                          hasFullWeek: weekFullWeek.isNotEmpty,
                          hasAnyCourses: courseIndex.hasAnyCourses ||
                              fullWeekIndex.hasAnyCourses,
                        );
                      }
                      // 单日态下空周仍展示时间轴与 7 列空日提示（保留全天行与跨周连贯性），
                      // 整周态沿用原有空周引导视图。
                      return ValueListenableBuilder<bool>(
                        valueListenable: zoom.isZoomedNotifier,
                        builder: (context, isZoomed, _) {
                          if (!isZoomed) {
                            return _buildEmptyWeekBody(
                              hasFullWeek: weekFullWeek.isNotEmpty,
                              hasAnyCourses: courseIndex.hasAnyCourses ||
                                  fullWeekIndex.hasAnyCourses,
                            );
                          }
                          return _buildGridBody(
                            context: context,
                            byDay: const [
                              <Course>[],
                              <Course>[],
                              <Course>[],
                              <Course>[],
                              <Course>[],
                              <Course>[],
                              <Course>[],
                            ],
                            sectionCount: sectionCount,
                            sectionHeight: sectionHeight,
                            sectionTimes: sectionTimes,
                            totalHeight: totalHeight,
                            isCurrentWeek: isCurrentWeek,
                            todayWeekday: todayWeekday,
                            pageIndex: pageIndex,
                            paletteStyle: paletteStyle,
                            timeLineSettings: timeLineSettings,
                          );
                        },
                      );
                    }

                    return _buildGridBody(
                      context: context,
                      byDay: byDay,
                      sectionCount: sectionCount,
                      sectionHeight: sectionHeight,
                      sectionTimes: sectionTimes,
                      totalHeight: totalHeight,
                      isCurrentWeek: isCurrentWeek,
                      todayWeekday: todayWeekday,
                      pageIndex: pageIndex,
                      paletteStyle: paletteStyle,
                      timeLineSettings: timeLineSettings,
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildEmptyWeekBody({
    required bool hasFullWeek,
    required bool hasAnyCourses,
  }) {
    if (hasFullWeek) {
      return const _NoSectionCoursesHint();
    }
    return _EmptyWeekHint(
      hasAnyCourses: hasAnyCourses,
      onImport: widget.onImport,
      onWebViewImport: widget.onWebViewImport,
    );
  }

  Widget _buildGridBody({
    required BuildContext context,
    required List<List<Course>> byDay,
    required int sectionCount,
    required double sectionHeight,
    required Map<int, SectionTime> sectionTimes,
    required double totalHeight,
    required bool isCurrentWeek,
    required int todayWeekday,
    required int pageIndex,
    required CoursePaletteStyle paletteStyle,
    required CurrentTimeLineSettings timeLineSettings,
  }) {
    final cardStyle = CourseCardStyle.of(context, paletteStyle: paletteStyle);
    final zoomController = widget.zoomController;

    void handleTapCourse(
      Course course, {
      required Rect? originRect,
      required double originRadius,
      required Widget? originPreview,
      required Rect? Function() resolveReturnRect,
      required PageMorphAnchor? Function() resolvePageReturnAnchor,
      required StaticBlurSnapshotController? blurController,
      required VoidCallback onClosed,
    }) {
      AppHaptics.press();
      showCourseDetailSheet(
        context,
        course,
        sectionTimes,
        originRect: originRect,
        originRadius: originRadius,
        originPreview: originPreview,
        resolveReturnRect: resolveReturnRect,
        resolvePageReturnAnchor: resolvePageReturnAnchor,
        blurController: blurController,
        onClosed: onClosed,
      );
    }

    GlassPillMenuSession<void>? handleLongPressCourse(
      Course course,
      Rect? cardRect,
      CourseStatus? status,
      PageMorphAnchor? Function() resolvePageReturnAnchor,
    ) {
      if (cardRect == null || cardRect.isEmpty) {
        if (context.mounted) {
          context.push('/course/edit', extra: course.id);
        }
        return null;
      }
      return _openCourseQuickMenu(
        context: context,
        course: course,
        cardRect: cardRect,
        cardStyle: cardStyle,
        sectionTimes: sectionTimes,
        status: status,
        isWideCard: (zoomController?.clampedZoom ?? 0.0) >= 0.5,
        resolvePageReturnAnchor: resolvePageReturnAnchor,
      );
    }

    return SingleChildScrollView(
      key: const Key('week-view-vertical-scroll'),
      controller: _scrollController,
      scrollDirection: Axis.vertical,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.only(
        bottom: MediaQuery.paddingOf(context).bottom + _bottomGap,
      ),
      child: RepaintBoundary(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TimeAxis(
              sectionCount: sectionCount,
              sectionHeight: sectionHeight,
              sectionTimes: sectionTimes,
            ),
            Expanded(
              child: ClipRect(
                child: CustomMultiChildLayout(
                  delegate: _DaysGridLayoutDelegate(
                    zoomController: zoomController,
                    pageIndex: pageIndex,
                    totalHeight: totalHeight,
                    metrics: _gridMetrics,
                  ),
                  children: [
                    for (var i = 0; i < 7; i++)
                      LayoutId(
                        id: i,
                        child: isCurrentWeek && (i + 1) == todayWeekday
                            ? _LiveTodayColumn(
                                nowProvider: widget.now,
                                pageIndex: pageIndex,
                                dayIndex: i,
                                sectionCount: sectionCount,
                                sectionHeight: sectionHeight,
                                sectionTimes: sectionTimes,
                                courses: byDay[i],
                                totalHeight: totalHeight,
                                cardStyle: cardStyle,
                                gridMetrics: _gridMetrics,
                                zoomController: zoomController,
                                scrollController: _scrollController,
                                showWeekTimeLine:
                                    timeLineSettings.showInWeekView,
                                showDayTimeLine:
                                    timeLineSettings.showInDayView,
                                onTapCourse: handleTapCourse,
                                onLongPressCourse: handleLongPressCourse,
                              )
                            : _DayColumn(
                                pageIndex: pageIndex,
                                dayIndex: i,
                                isTodayColumn: false,
                                sectionHeight: sectionHeight,
                                sectionTimes: sectionTimes,
                                courses: byDay[i],
                                totalHeight: totalHeight,
                                cardStyle: cardStyle,
                                gridMetrics: _gridMetrics,
                                zoomController: zoomController,
                                scrollController: _scrollController,
                                onTapCourse: handleTapCourse,
                                onLongPressCourse: handleLongPressCourse,
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const List<GlassPillMenuItem<_CourseQuickAction>> _courseQuickItems = [
    GlassPillMenuItem(
      value: _CourseQuickAction.edit,
      icon: Icons.edit_outlined,
      label: '编辑课程',
      growsIntoPage: true,
    ),
    GlassPillMenuItem(
      value: _CourseQuickAction.copy,
      icon: Icons.copy_outlined,
      label: '复制课程',
      growsIntoPage: true,
    ),
    GlassPillMenuItem(
      value: _CourseQuickAction.delete,
      icon: Icons.delete_outline,
      label: '删除课程',
      destructive: true,
    ),
  ];

  /// 长按课程卡片弹出悬浮胶囊快捷菜单（优先向上展开，支持 280 ms 长按不松手直接扫选）。
  GlassPillMenuSession<void> _openCourseQuickMenu({
    required BuildContext context,
    required Course course,
    required Rect cardRect,
    required CourseCardStyle cardStyle,
    required Map<int, SectionTime> sectionTimes,
    required CourseStatus? status,
    required bool isWideCard,
    required PageMorphAnchor? Function() resolvePageReturnAnchor,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final alignRight = cardRect.center.dx > screenWidth * 0.5;
    final brightness = Theme.of(context).brightness;
    final isDark = brightness == Brightness.dark;
    final radius = isWideCard ? _wideCardBorderRadius : _cardBorderRadius;
    final baseColor = courseCardColor(
      Color(course.colorValue),
      brightness,
      paletteStyle: cardStyle.paletteStyle,
    );
    final displayColor = isWideCard && status == CourseStatus.done
        ? desaturateCourseColor(baseColor, brightness)
        : baseColor;
    Rect? selectedPillRect;
    final session = openGlassPillMenu<_CourseQuickAction>(
      context: context,
      anchorRect: cardRect,
      preferredHorizontalAlignment:
          alignRight ? Alignment.topRight : Alignment.topLeft,
      preferUpward: true,
      onSelectedRect: (rect) => selectedPillRect = rect,
      floatingAnchorBuilder: (context, progress) {
        final clamped = progress.clamp(0.0, 1.0);
        // 缩放跟随真实弹簧进度（含 pop 弹性），阴影透明度严格夹在 [0, 1]。
        final scale = ui.lerpDouble(1.0, 1.03, progress)!.clamp(0.95, 1.08);
        return Transform.scale(
          scale: scale,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(
                    alpha: (isDark ? 0.42 : 0.22) * clamped,
                  ),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: IgnorePointer(
              child: isWideCard
                  ? ClipRRect(
                      borderRadius: radius,
                      child: ColoredBox(
                        color: displayColor,
                        child: CourseCardWideContent(
                          course: course,
                          cardHeight: cardRect.height,
                          sectionTimes: sectionTimes,
                          status: status,
                        ),
                      ),
                    )
                  : CourseCard(
                      course: course,
                      cardHeight: cardRect.height,
                      style: cardStyle,
                      onTap: _noop,
                      onLongPress: _noop,
                    ),
            ),
          ),
        );
      },
      items: _courseQuickItems,
    );

    unawaited(
      session.result.then((action) async {
        if (!context.mounted || action == null) return;
        switch (action) {
          case _CourseQuickAction.edit:
          case _CourseQuickAction.copy:
            final pillRect = selectedPillRect;
            if (pillRect != null && !pillRect.isEmpty) {
              final item =
                  _courseQuickItems.firstWhere((e) => e.value == action);
              PageMorphCoordinator.stage(
                path: '/course/edit',
                spec: PageMorphSpec(
                  origin: buildGlassPillMorphAnchor(
                    pillRect: pillRect,
                    item: item,
                    brightness: brightness,
                    context: context,
                  ),
                  resolveReturnTarget: resolvePageReturnAnchor,
                ),
              );
            }
            context.push(
              '/course/edit',
              extra: action == _CourseQuickAction.edit
                  ? course.id
                  : 'copy:${course.id}',
            );
          case _CourseQuickAction.delete:
            final confirmed = await confirmAction(
              context,
              title: '删除课程',
              message: '确定删除「${course.name}」吗？此操作不可撤销。',
              confirmLabel: '删除',
            );
            if (!confirmed || !context.mounted) return;
            try {
              await ref.read(courseRepositoryProvider).delete(course.id);
              AppHaptics.success();
              if (context.mounted) {
                showMessage(context, '已删除「${course.name}」', replace: true);
              }
            } catch (e) {
              AppHaptics.error();
              if (context.mounted) showMessage(context, '删除失败：$e');
            }
        }
      }),
    );

    return session;
  }

  /// 重试重新加载真正失败的数据源：课程流与当前学期（上游）一起失效，
  /// 不把上游失败当成无课程。不会切换学期或重置查看周。
  void _retryReload(WidgetRef ref) {
    ref.invalidate(activeSemesterProvider);
    ref.invalidate(scheduleCoursesProvider);
    ref.invalidate(scheduleFullWeekCoursesProvider);
  }
}

/// 跨周同步纵向滚动控制器：
/// - 整周态沿用原生 `PageStorage` 各自记忆各周滚动位置；
/// - 单日态新挂载相邻周时，首帧直接对齐 [resolveSharedOffset]，避免时间轴跳动。
class _WeekScrollController extends ScrollController {
  final double? Function() resolveSharedOffset;

  _WeekScrollController({required this.resolveSharedOffset});

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) {
    return _WeekScrollPosition(
      physics: physics,
      context: context,
      initialPixels: initialScrollOffset,
      keepScrollOffset: keepScrollOffset,
      oldPosition: oldPosition,
      debugLabel: debugLabel,
      resolveSharedOffset: resolveSharedOffset,
    );
  }
}

class _WeekScrollPosition extends ScrollPositionWithSingleContext {
  final double? Function() resolveSharedOffset;
  bool _appliedSharedInitial = false;

  _WeekScrollPosition({
    required super.physics,
    required super.context,
    super.initialPixels,
    super.keepScrollOffset,
    super.oldPosition,
    super.debugLabel,
    required this.resolveSharedOffset,
  });

  @override
  void restoreScrollOffset() {
    final shared = resolveSharedOffset();
    if (shared != null) {
      _appliedSharedInitial = true;
      correctPixels(shared);
      return;
    }
    super.restoreScrollOffset();
  }

  @override
  bool applyContentDimensions(double minScrollExtent, double maxScrollExtent) {
    if (_appliedSharedInitial) {
      _appliedSharedInitial = false;
      final shared = resolveSharedOffset();
      if (shared != null) {
        final clamped = shared.clamp(minScrollExtent, maxScrollExtent);
        if ((pixels - clamped).abs() > 0.01) {
          correctPixels(clamped);
        }
      }
    }
    return super.applyContentDimensions(minScrollExtent, maxScrollExtent);
  }
}

/// 7 列网格最新总宽度共享盒，由 [_DaysGridLayoutDelegate.performLayout] 写入、
/// 供子卡片的 [_FixedWidthClipSlot] 在同一布局遍次零重建读取。
class _GridMetrics {
  double gridWidth = 0.0;
}

/// 七列横向变形布局代理（规格 §4.3）：
/// 以 [ScheduleZoomController.repaintListenable] 作为 `relayout` 源，仅在布局和绘制阶段
/// 变动每列的 `left` 与 `width`，缩放与切天全程绝不触发任何子组件重建。
class _DaysGridLayoutDelegate extends MultiChildLayoutDelegate {
  final ScheduleZoomController? zoomController;
  final int pageIndex;
  final double totalHeight;
  final _GridMetrics metrics;

  _DaysGridLayoutDelegate({
    required this.zoomController,
    required this.pageIndex,
    required this.totalHeight,
    required this.metrics,
  }) : super(relayout: zoomController?.repaintListenable);

  @override
  Size getSize(BoxConstraints constraints) =>
      Size(constraints.maxWidth, totalHeight);

  @override
  void performLayout(Size size) {
    metrics.gridWidth = size.width;
    final zoom = zoomController?.clampedZoom ?? 0.0;
    final focus = zoomController?.focusForPage(pageIndex) ?? 0.0;

    for (var i = 0; i < 7; i++) {
      if (!hasChild(i)) continue;
      final geom = computeDayColumnGeometry(
        index: i,
        focus: focus,
        zoom: zoom,
        totalWidth: size.width,
      );
      layoutChild(
        i,
        BoxConstraints.tightFor(width: geom.width, height: totalHeight),
      );
      positionChild(i, Offset(geom.left, 0.0));
    }
  }

  @override
  bool shouldRelayout(_DaysGridLayoutDelegate oldDelegate) =>
      !identical(zoomController, oldDelegate.zoomController) ||
      pageIndex != oldDelegate.pageIndex ||
      totalHeight != oldDelegate.totalHeight ||
      !identical(metrics, oldDelegate.metrics);
}

enum _CourseQuickAction { edit, copy, delete }

typedef _CourseTapHandler = void Function(
  Course course, {
  required Rect? originRect,
  required double originRadius,
  required Widget? originPreview,
  required Rect? Function() resolveReturnRect,
  required PageMorphAnchor? Function() resolvePageReturnAnchor,
  required StaticBlurSnapshotController? blurController,
  required VoidCallback onClosed,
});

typedef _CourseLongPressHandler = GlassPillMenuSession<void>? Function(
  Course course,
  Rect? cardRect,
  CourseStatus? status,
  PageMorphAnchor? Function() resolvePageReturnAnchor,
);

void _noop() {}

/// 采集包含当前缩放变换（如按压 0.97）的真实屏幕全局矩形，供卡片与整周色条共用。
Rect? _resolveTransformedGlobalRect(GlobalKey? key) {
  final box = key?.currentContext?.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || box.size.isEmpty) return null;
  return MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
}

/// 今日列的时间感知包装：每分钟刷新一次当前时间线与每门课的上课状态，
/// 不占用 60fps 动画循环，也不触发其他六列重建。
class _LiveTodayColumn extends StatefulWidget {
  final DateTime Function()? nowProvider;
  final int pageIndex;
  final int dayIndex;
  final int sectionCount;
  final double sectionHeight;
  final Map<int, SectionTime> sectionTimes;
  final List<Course> courses;
  final double totalHeight;
  final CourseCardStyle cardStyle;
  final _GridMetrics gridMetrics;
  final ScheduleZoomController? zoomController;
  final ScrollController scrollController;
  final bool showWeekTimeLine;
  final bool showDayTimeLine;
  final _CourseTapHandler onTapCourse;
  final _CourseLongPressHandler onLongPressCourse;

  const _LiveTodayColumn({
    required this.nowProvider,
    required this.pageIndex,
    required this.dayIndex,
    required this.sectionCount,
    required this.sectionHeight,
    required this.sectionTimes,
    required this.courses,
    required this.totalHeight,
    required this.cardStyle,
    required this.gridMetrics,
    required this.zoomController,
    required this.scrollController,
    required this.showWeekTimeLine,
    required this.showDayTimeLine,
    required this.onTapCourse,
    required this.onLongPressCourse,
  });

  @override
  State<_LiveTodayColumn> createState() => _LiveTodayColumnState();
}

class _LiveTodayColumnState extends State<_LiveTodayColumn> {
  Timer? _minuteTimer;
  late DateTime _now = (widget.nowProvider ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    // 仅在使用真实时钟时开启分钟级刷新；测试注入固定时钟时保持确定性。
    if (widget.nowProvider == null) {
      _minuteTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (!mounted) return;
        setState(() => _now = DateTime.now());
      });
    }
  }

  @override
  void didUpdateWidget(covariant _LiveTodayColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.nowProvider != null) {
      _now = widget.nowProvider!();
    }
  }

  @override
  void dispose() {
    _minuteTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nowOffset = currentTimeOffsetY(
      now: _now,
      sectionTimes: widget.sectionTimes,
      sectionCount: widget.sectionCount,
      sectionHeight: widget.sectionHeight,
    );
    final statuses = <String, CourseStatus>{
      for (final c in widget.courses)
        c.id: courseStatusAt(
          course: c,
          now: _now,
          sectionTimes: widget.sectionTimes,
        ),
    };
    final ongoingIds = <String>{
      for (final entry in statuses.entries)
        if (entry.value == CourseStatus.ongoing) entry.key,
    };

    return _DayColumn(
      pageIndex: widget.pageIndex,
      dayIndex: widget.dayIndex,
      isTodayColumn: true,
      sectionHeight: widget.sectionHeight,
      sectionTimes: widget.sectionTimes,
      courses: widget.courses,
      totalHeight: widget.totalHeight,
      cardStyle: widget.cardStyle,
      gridMetrics: widget.gridMetrics,
      zoomController: widget.zoomController,
      scrollController: widget.scrollController,
      ongoingCourseIds: ongoingIds,
      courseStatuses: statuses,
      currentTimeOffset: nowOffset,
      currentTime: _now,
      showWeekTimeLine: widget.showWeekTimeLine,
      showDayTimeLine: widget.showDayTimeLine,
      onTapCourse: widget.onTapCourse,
      onLongPressCourse: widget.onLongPressCourse,
    );
  }
}

/// 星期表头下方的全天行：本周的整周课各占一条横跨 7 列的色条。
class _AllDayRow extends StatelessWidget {
  final List<FullWeekCourse> courses;
  final CoursePaletteStyle paletteStyle;
  const _AllDayRow({required this.courses, required this.paletteStyle});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const Key('week-view-all-day-row'),
      padding: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.dividerColor)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _timeAxisWidth,
            height: 28,
            child: Center(
              child: Text(
                '全天',
                softWrap: false,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              children: [
                for (final c in courses)
                  _AllDayCourseBar(
                    key: ValueKey('all-day-${c.id}'),
                    course: c,
                    paletteStyle: paletteStyle,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 全天行中的单条整周课色条：按下缩到 0.97，松手从当前缩放矩形长成详情，展开期间原条隐藏。
class _AllDayCourseBar extends StatefulWidget {
  final FullWeekCourse course;
  final CoursePaletteStyle paletteStyle;
  const _AllDayCourseBar({
    super.key,
    required this.course,
    required this.paletteStyle,
  });

  @override
  State<_AllDayCourseBar> createState() => _AllDayCourseBarState();
}

class _AllDayCourseBarState extends State<_AllDayCourseBar> {
  final GlobalKey _outerKey = GlobalKey();
  final GlobalKey _innerKey = GlobalKey();
  int? _activePointer;
  Offset? _downPosition;
  bool _pressed = false;
  bool _hidden = false;
  ScheduleAnchorRegistry? _registry;
  String? _registeredId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRegistry();
  }

  @override
  void didUpdateWidget(covariant _AllDayCourseBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.course.id != widget.course.id) {
      _syncRegistry();
    }
  }

  @override
  void dispose() {
    _unregister();
    super.dispose();
  }

  void _syncRegistry() {
    final nextRegistry = ScheduleAnchorScope.maybeOf(context);
    if (identical(_registry, nextRegistry) &&
        _registeredId == widget.course.id) {
      return;
    }
    _unregister();
    _registry = nextRegistry;
    _registeredId = widget.course.id;
    _registry?.registerFullWeekCourse(widget.course.id, _resolvePageAnchor);
  }

  void _unregister() {
    final id = _registeredId;
    if (id != null) {
      _registry?.unregisterFullWeekCourse(id, _resolvePageAnchor);
      _registeredId = null;
    }
  }

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  Rect? _visibleUnscaledRect() {
    if (!mounted) return null;
    return resolveVisibleGlobalRect(_outerKey, context);
  }

  Rect? _visualPressedRect() {
    if (!mounted) return null;
    return _resolveTransformedGlobalRect(_innerKey) ?? _visibleUnscaledRect();
  }

  PageMorphAnchor? _resolvePageAnchor() {
    final rect = _visibleUnscaledRect();
    if (rect == null) return null;
    final theme = Theme.of(context);
    final course = widget.course;
    final color = courseCardColor(
      Color(course.colorValue),
      theme.brightness,
      paletteStyle: widget.paletteStyle,
    );
    return PageMorphAnchor(
      rect: rect,
      backgroundColor: color,
      borderRadius: 6.0,
      centerContent: false,
      contentBuilder: (_) => FullWeekBarContent(course: course),
    );
  }

  void _handleTap() {
    if (!mounted || _hidden) return;
    final originRect = _visualPressedRect();
    final blurController = StaticBlurBackdropHost.captureController(context);
    setState(() {
      _pressed = false;
      _activePointer = null;
      _downPosition = null;
      _hidden = true;
    });
    final registry = ScheduleAnchorScope.maybeOf(context);
    final courseId = widget.course.id;
    AppHaptics.press();
    showFullWeekCourseDetailSheet(
      context,
      widget.course,
      originRect: originRect,
      resolveReturnRect: _visibleUnscaledRect,
      resolvePageReturnAnchor: () =>
          registry?.resolveFullWeekCourse(courseId) ?? _resolvePageAnchor(),
      blurController: blurController,
      onClosed: () {
        if (mounted && _hidden) {
          setState(() => _hidden = false);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = widget.course;
    final bar = DecoratedBox(
      key: _innerKey,
      decoration: BoxDecoration(
        color: courseCardColor(
          Color(c.colorValue),
          theme.brightness,
          paletteStyle: widget.paletteStyle,
        ),
        borderRadius: BorderRadius.circular(6),
      ),
      child: FullWeekBarContent(course: c),
    );

    return Padding(
      padding: const EdgeInsets.all(_cardInset),
      child: KeyedSubtree(
        key: _outerKey,
        child: _hidden
            // 隐藏原条期间保持原高不令下方网格跳动。
            ? IgnorePointer(
                child: ExcludeSemantics(
                  child: Opacity(opacity: 0.0, child: bar),
                ),
              )
            : Semantics(
                button: true,
                excludeSemantics: true,
                label: '${c.name}，整周',
                hint: '点击查看详情',
                onTap: _handleTap,
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (event) {
                    if (!mounted || _activePointer != null) return;
                    _activePointer = event.pointer;
                    _downPosition = event.position;
                    _setPressed(true);
                  },
                  onPointerMove: (event) {
                    if (!mounted ||
                        event.pointer != _activePointer ||
                        !_pressed) {
                      return;
                    }
                    final start = _downPosition;
                    if (start != null &&
                        (event.position - start).distance > kTouchSlop) {
                      _activePointer = null;
                      _downPosition = null;
                      _setPressed(false);
                    }
                  },
                  onPointerCancel: (event) {
                    if (!mounted || event.pointer != _activePointer) return;
                    _activePointer = null;
                    _downPosition = null;
                    _setPressed(false);
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapCancel: () {
                      _activePointer = null;
                      _downPosition = null;
                      _setPressed(false);
                    },
                    onTapUp: (_) => _handleTap(),
                    child: PressScaleSpring(
                      pressed: _pressed,
                      pressedScale: 0.97,
                      child: bar,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// 本周只有整周课时的网格区提示。
class _NoSectionCoursesHint extends StatelessWidget {
  const _NoSectionCoursesHint();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: const Alignment(0, -0.6),
      child: Text(
        '本周没有按节次安排的课程',
        style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
      ),
    );
  }
}

/// 顶部星期表头：左上角显示月份，每列星期下方显示日期；点击任意一天可直接放大/切换到该天，
/// 单日态底部以连续追踪 `focus` 的主色指示条与底色高亮选中天（零重建）。
class _DayHeaderRow extends StatelessWidget {
  final int todayWeekday;
  final DateTime? semesterStart;
  final int selectedWeek;
  final bool isCurrentWeek;
  final ScheduleZoomController? zoomController;
  final ValueChanged<int>? onTapDay;

  const _DayHeaderRow({
    required this.todayWeekday,
    required this.semesterStart,
    required this.selectedWeek,
    required this.isCurrentWeek,
    required this.zoomController,
    required this.onTapDay,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 一次性算出选中周 7 天的日期，月份标签与各列日期共用同一份结果。
    final dates = semesterStart != null
        ? [
            for (var d = 1; d <= 7; d++)
              dateForWeekday(semesterStart!, selectedWeek, d),
          ]
        : <DateTime>[];
    final hasDates = dates.isNotEmpty;
    // 跨月周与 WakeUp 一致只显示周一所在月，窄时间轴放不下 "7-8月"。
    final monthLabel = hasDates ? '${dates.first.month}月' : null;
    final dayStyle = theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.normal,
      color: theme.hintColor,
    );
    final dateStyle = theme.textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.normal,
      color: theme.hintColor,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    TextStyle? highlight(TextStyle? style) => style?.copyWith(
          fontWeight: FontWeight.bold,
          color: theme.colorScheme.primary,
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          SizedBox(
            width: _timeAxisWidth,
            child: monthLabel != null
                ? Text(
                    monthLabel,
                    key: const Key('week-view-month-label'),
                    textAlign: TextAlign.center,
                    softWrap: false,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  )
                : null,
          ),
          Expanded(
            child: CustomPaint(
              key: const Key('week-view-day-header-indicator'),
              painter: zoomController == null
                  ? null
                  : _DayHeaderFocusPainter(
                      zoomController: zoomController!,
                      pageIndex: selectedWeek - 1,
                      primaryColor: theme.colorScheme.primary,
                    ),
              child: Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: List.generate(7, (i) {
                    final day = i + 1;
                    final isToday = isCurrentWeek && day == todayWeekday;
                    final date = hasDates ? dates[i] : null;
                    final dayLabel = '周${AppConstants.weekdayLabels[i]}';
                    final child = Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              dayLabel,
                              style: isToday ? highlight(dayStyle) : dayStyle,
                            ),
                            if (date != null) ...[
                              const SizedBox(height: 2),
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 1),
                                child: Text(
                                  '${date.day}',
                                  style: isToday
                                      ? highlight(dateStyle)
                                      : dateStyle,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );

                    return Expanded(
                      child: onTapDay == null
                          ? child
                          : Semantics(
                              button: true,
                              label: date != null
                                  ? '$dayLabel ${date.month}月${date.day}日'
                                  : dayLabel,
                              hint: '点击查看当天课程',
                              onTap: () => onTapDay!(i),
                              child: GestureDetector(
                                key: ValueKey('week-day-header-$day'),
                                behavior: HitTestBehavior.opaque,
                                onTap: () => onTapDay!(i),
                                child: child,
                              ),
                            ),
                    );
                  }),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 星期条选中指示器绘制器：随 `zoom` 淡入，水平位置连续等于当前页的 `focus`（零重建）。
class _DayHeaderFocusPainter extends CustomPainter {
  final ScheduleZoomController zoomController;
  final int pageIndex;
  final Color primaryColor;

  _DayHeaderFocusPainter({
    required this.zoomController,
    required this.pageIndex,
    required this.primaryColor,
  }) : super(repaint: zoomController.repaintListenable);

  @override
  void paint(Canvas canvas, Size size) {
    final z = zoomController.clampedZoom;
    if (z <= 0.005 || size.width <= 0.0) return;

    final colWidth = size.width / 7.0;
    final focus = zoomController.focusForPage(pageIndex).clamp(0.0, 6.0);
    final left = focus * colWidth;

    // 柔和选中底色块
    final bgRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left + 2.0, 0.0, math.max(0.0, colWidth - 4.0), size.height - 4.0),
      const Radius.circular(10.0),
    );
    canvas.drawRRect(
      bgRect,
      Paint()..color = primaryColor.withValues(alpha: 0.10 * z),
    );

    // 底部 3 dp 圆角主色指示条
    final barWidth = math.max(0.0, colWidth - 8.0);
    final barRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left + 4.0, size.height - 3.0, barWidth, 3.0),
      const Radius.circular(2.0),
    );
    canvas.drawRRect(
      barRect,
      Paint()..color = primaryColor.withValues(alpha: z),
    );
  }

  @override
  bool shouldRepaint(_DayHeaderFocusPainter oldDelegate) =>
      !identical(zoomController, oldDelegate.zoomController) ||
      pageIndex != oldDelegate.pageIndex ||
      primaryColor != oldDelegate.primaryColor;
}

/// 左侧节次 + 该节起止时间（上下排列，使用自定义时间表）。
/// 节次号与起止时间分两级字号，未设时间的节次只显示节次号。
class _TimeAxis extends StatelessWidget {
  final int sectionCount;
  final double sectionHeight;
  final Map<int, SectionTime> sectionTimes;
  const _TimeAxis({
    required this.sectionCount,
    required this.sectionHeight,
    required this.sectionTimes,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sectionStyle = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w700,
      height: 1.1,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    // 36 宽的时间轴放不下 11sp 的 "08:00"，起止时间是全页唯一降到 10sp 的文字。
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 10,
      letterSpacing: -0.2,
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.15,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return SizedBox(
      key: const Key('week-view-time-axis'),
      width: _timeAxisWidth,
      height: sectionCount * sectionHeight,
      child: Column(
        children: List.generate(sectionCount, (i) {
          final section = i + 1;
          final sectionTime = sectionTimes[section];
          final startTime = sectionTime?.startTime ?? '';
          final endTime = sectionTime?.endTime ?? '';
          return SizedBox(
            height: sectionHeight,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$section',
                  key: ValueKey('section-axis-$section'),
                  semanticsLabel: '第$section节',
                  softWrap: false,
                  style: sectionStyle,
                ),
                if (startTime.isNotEmpty)
                  Text(startTime, softWrap: false, style: timeStyle),
                if (endTime.isNotEmpty)
                  Text(endTime, softWrap: false, style: timeStyle),
              ],
            ),
          );
        }),
      ),
    );
  }
}

/// 单日列：按节次定位课程卡片，不画网格线。
/// 由单列统一承接点击、按压微缩与长按扫选菜单，避免每张卡片各自创建手势识别器。
class _DayColumn extends StatefulWidget {
  final int pageIndex;
  final int dayIndex;
  final bool isTodayColumn;
  final List<Course> courses;
  final double sectionHeight;
  final Map<int, SectionTime> sectionTimes;
  final double totalHeight;
  final CourseCardStyle cardStyle;
  final _GridMetrics gridMetrics;
  final ScheduleZoomController? zoomController;
  final ScrollController scrollController;
  final Set<String> ongoingCourseIds;
  final Map<String, CourseStatus> courseStatuses;
  final double? currentTimeOffset;
  final DateTime? currentTime;
  final bool showWeekTimeLine;
  final bool showDayTimeLine;
  final _CourseTapHandler onTapCourse;
  final _CourseLongPressHandler onLongPressCourse;

  const _DayColumn({
    required this.pageIndex,
    required this.dayIndex,
    required this.isTodayColumn,
    required this.courses,
    required this.sectionHeight,
    required this.sectionTimes,
    required this.totalHeight,
    required this.cardStyle,
    required this.gridMetrics,
    required this.zoomController,
    required this.scrollController,
    this.ongoingCourseIds = const {},
    this.courseStatuses = const {},
    this.currentTimeOffset,
    this.currentTime,
    this.showWeekTimeLine = false,
    this.showDayTimeLine = false,
    required this.onTapCourse,
    required this.onLongPressCourse,
  });

  @override
  State<_DayColumn> createState() => _DayColumnState();
}

class _DayColumnState extends State<_DayColumn> {
  final ValueNotifier<String?> _pressedCourseId = ValueNotifier<String?>(null);
  String? _liftedCourseId;
  String? _hiddenDetailCourseId;
  int? _activePointer;
  Offset? _pointerDownPos;
  GlassPillMenuSession<void>? _activeMenuSession;
  bool _menuHandoffClosing = false;
  final Map<String, GlobalKey> _cardKeys = <String, GlobalKey>{};
  final Map<String, GlobalKey> _innerCardKeys = <String, GlobalKey>{};
  final Map<String, PageMorphAnchor? Function()> _registeredResolvers =
      <String, PageMorphAnchor? Function()>{};
  ScheduleAnchorRegistry? _anchorRegistry;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnchorRegistry();
  }

  @override
  void didUpdateWidget(covariant _DayColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.courses, oldWidget.courses)) {
      final validIds = {for (final c in widget.courses) c.id};
      _cardKeys.removeWhere((id, _) => !validIds.contains(id));
      _innerCardKeys.removeWhere((id, _) => !validIds.contains(id));
      _syncAnchorRegistry();
    }
  }

  @override
  void dispose() {
    _clearAnchorRegistry();
    _activeMenuSession?.disposeImmediately();
    _activeMenuSession = null;
    _pressedCourseId.dispose();
    super.dispose();
  }

  void _clearAnchorRegistry() {
    final registry = _anchorRegistry;
    if (registry != null) {
      for (final entry in _registeredResolvers.entries) {
        registry.unregisterCourse(entry.key, entry.value);
      }
    }
    _registeredResolvers.clear();
  }

  void _syncAnchorRegistry() {
    final nextRegistry = ScheduleAnchorScope.maybeOf(context);
    if (!identical(nextRegistry, _anchorRegistry)) {
      _clearAnchorRegistry();
      _anchorRegistry = nextRegistry;
    }
    final registry = _anchorRegistry;
    if (registry == null) return;

    final currentIds = {for (final c in widget.courses) c.id};
    final staleIds = _registeredResolvers.keys
        .where((id) => !currentIds.contains(id))
        .toList();
    for (final id in staleIds) {
      final resolver = _registeredResolvers.remove(id);
      if (resolver != null) {
        registry.unregisterCourse(id, resolver);
      }
    }
    for (final id in currentIds) {
      if (_registeredResolvers.containsKey(id)) continue;
      PageMorphAnchor? resolver() => _resolveLocalCourseAnchor(id);
      _registeredResolvers[id] = resolver;
      registry.registerCourse(id, resolver);
    }
  }

  GlobalKey _keyFor(String courseId) =>
      _cardKeys.putIfAbsent(courseId, () => GlobalKey());

  GlobalKey _innerKeyFor(String courseId) =>
      _innerCardKeys.putIfAbsent(courseId, () => GlobalKey());

  Course? _hitCourse(double dy) {
    // 逆序匹配与 Stack 绘制层级一致：后绘制（叠在上层）的课程优先命中。
    for (var i = widget.courses.length - 1; i >= 0; i--) {
      final c = widget.courses[i];
      final top = (c.startSection - 1) * widget.sectionHeight + _cardInset;
      final bottom = c.endSection * widget.sectionHeight - _cardInset;
      if (dy >= top && dy <= bottom) return c;
    }
    return null;
  }

  Rect? _rectFor(String courseId) {
    if (!mounted) return null;
    final box =
        _cardKeys[courseId]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Rect? _visibleRectFor(String courseId) {
    if (!mounted) return null;
    final key = _cardKeys[courseId];
    if (key == null) return null;
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    var viewport = screen;
    final scrollable = Scrollable.maybeOf(context);
    final scrollBox = scrollable?.context.findRenderObject() as RenderBox?;
    if (scrollBox != null && scrollBox.hasSize && !scrollBox.size.isEmpty) {
      final scrollRect = scrollBox.localToGlobal(Offset.zero) & scrollBox.size;
      viewport = screen.intersect(scrollRect);
    }
    return resolveVisibleGlobalRect(key, context, viewport: viewport);
  }

  /// 采集卡片当前正在显示的真实缩放矩形（例如按压 0.97 时直接从此矩形继续长成详情）。
  Rect? _visualRectFor(String courseId) {
    if (!mounted) return null;
    return _resolveTransformedGlobalRect(_innerCardKeys[courseId]) ??
        _rectFor(courseId);
  }

  PageMorphAnchor? _resolveLocalCourseAnchor(String courseId) {
    if (!mounted) return null;
    Course? course;
    for (final c in widget.courses) {
      if (c.id == courseId) {
        course = c;
        break;
      }
    }
    if (course == null) return null;
    final rect = _visibleRectFor(courseId);
    if (rect == null) return null;
    final target = course;
    final zoom = widget.zoomController?.clampedZoom ?? 0.0;
    final isWide = zoom >= 0.5;
    final status = widget.courseStatuses[target.id];
    final baseColor = courseCardColor(
      Color(target.colorValue),
      widget.cardStyle.brightness,
      paletteStyle: widget.cardStyle.paletteStyle,
    );
    final color = isWide && status == CourseStatus.done
        ? desaturateCourseColor(baseColor, widget.cardStyle.brightness)
        : baseColor;
    final radius = computeCardBorderRadius(zoom);
    final sectionTimes = widget.sectionTimes;
    return PageMorphAnchor(
      rect: rect,
      backgroundColor: color,
      borderRadius: radius,
      centerContent: false,
      contentBuilder: (ctx) => isWide
          ? CourseCardWideContent(
              course: target,
              cardHeight: rect.height,
              sectionTimes: sectionTimes,
              status: status,
            )
          : CourseCardNarrowContent(
              course: target,
              cardHeight: rect.height,
              style: CourseCardStyle.of(
                ctx,
                paletteStyle: widget.cardStyle.paletteStyle,
              ),
            ),
    );
  }

  PageMorphAnchor? _resolveCourseReturnAnchor(String courseId) {
    return _anchorRegistry?.resolveCourse(courseId) ??
        _resolveLocalCourseAnchor(courseId);
  }

  void _setPressed(String? id) {
    if (!mounted || _pressedCourseId.value == id) return;
    _pressedCourseId.value = id;
  }

  bool _consumeLiftedGuard() {
    if (_liftedCourseId == null) return true;
    if (!_menuHandoffClosing) return false;
    // 极速退回后若上一轮菜单交棒收尾尚未结束，先同步强清再响应新的点击或长按。
    _activeMenuSession?.disposeImmediately();
    _activeMenuSession = null;
    _menuHandoffClosing = false;
    _liftedCourseId = null;
    return true;
  }

  void _triggerCourseDetail(Course hit) {
    if (!mounted || _hiddenDetailCourseId != null || !_consumeLiftedGuard()) {
      return;
    }
    final visualRect = _visualRectFor(hit.id);
    final zoom = widget.zoomController?.clampedZoom ?? 0.0;
    final isWide = zoom >= 0.5;
    final originRadius = computeCardBorderRadius(zoom);
    final originPreview = isWide && visualRect != null
        ? CourseCardWideContent(
            course: hit,
            cardHeight: visualRect.height,
            sectionTimes: widget.sectionTimes,
            status: widget.courseStatuses[hit.id],
          )
        : null;
    final blurController = StaticBlurBackdropHost.captureController(context);
    _pressedCourseId.value = null;
    setState(() {
      _activePointer = null;
      _pointerDownPos = null;
      _hiddenDetailCourseId = hit.id;
    });
    widget.onTapCourse(
      hit,
      originRect: visualRect,
      originRadius: originRadius,
      originPreview: originPreview,
      resolveReturnRect: () => _visibleRectFor(hit.id),
      resolvePageReturnAnchor: () => _resolveCourseReturnAnchor(hit.id),
      blurController: blurController,
      onClosed: () {
        if (mounted && _hiddenDetailCourseId == hit.id) {
          setState(() => _hiddenDetailCourseId = null);
        }
      },
    );
  }

  void _triggerCourseMenu(Course hit) {
    if (!mounted || _hiddenDetailCourseId != null || !_consumeLiftedGuard()) {
      return;
    }
    _setPressed(null);
    final cardRect = _rectFor(hit.id);
    final session = widget.onLongPressCourse(
      hit,
      cardRect,
      widget.courseStatuses[hit.id],
      () => _resolveCourseReturnAnchor(hit.id),
    );
    // 兜底直接跳编辑页未创建菜单会话时，不得隐藏卡片或锁死整列。
    if (session == null) return;
    _activeMenuSession = session;
    _menuHandoffClosing = false;
    unawaited(
      session.result.then((_) {
        if (identical(_activeMenuSession, session)) {
          _menuHandoffClosing = true;
        }
      }),
    );
    // 仅在浮层真正摘除后恢复底层课程卡片与清空句柄，避免交棒收尾期间双影叠加。
    unawaited(
      session.closed.then((_) {
        if (identical(_activeMenuSession, session)) {
          _activeMenuSession = null;
          _menuHandoffClosing = false;
        }
        if (mounted && _liftedCourseId == hit.id) {
          setState(() => _liftedCourseId = null);
        }
      }),
    );
    AppHaptics.grab();
    if (mounted) {
      setState(() => _liftedCourseId = hit.id);
    }
  }

  void _startLongPress(LongPressStartDetails details) {
    final hit = _hitCourse(details.localPosition.dy);
    if (hit == null) return;
    _triggerCourseMenu(hit);
  }

  @override
  Widget build(BuildContext context) {
    final timeOffset = widget.currentTimeOffset;
    final zoomController = widget.zoomController;
    final shouldMountTimeIndicator = timeOffset != null &&
        (widget.showWeekTimeLine ||
            (widget.showDayTimeLine && zoomController != null));
    if (widget.courses.isEmpty &&
        !shouldMountTimeIndicator &&
        zoomController == null) {
      return SizedBox(height: widget.totalHeight);
    }
    final reduceMotion = AppMotion.reduceMotion(context);
    // 用 Listener 零延迟响应按下微缩（0.97），避免与长按识别器竞争产生 100 ms 延迟。
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (!mounted || _activePointer != null) return;
        final hit = _hitCourse(event.localPosition.dy);
        if (hit == null) return;
        _activePointer = event.pointer;
        _pointerDownPos = event.position;
        _setPressed(hit.id);
      },
      onPointerMove: (event) {
        if (!mounted ||
            event.pointer != _activePointer ||
            _pressedCourseId.value == null) {
          return;
        }
        final start = _pointerDownPos;
        if (start != null && (event.position - start).distance > kTouchSlop) {
          _activePointer = null;
          _pointerDownPos = null;
          _setPressed(null);
        }
      },
      onPointerCancel: (event) {
        if (!mounted || event.pointer != _activePointer) return;
        _activePointer = null;
        _pointerDownPos = null;
        _setPressed(null);
      },
      child: RawGestureDetector(
        behavior: HitTestBehavior.translucent,
        gestures: <Type, GestureRecognizerFactory>{
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            TapGestureRecognizer.new,
            (instance) {
              instance.onTapDown = (details) {
                final hit = _hitCourse(details.localPosition.dy);
                if (hit != null) _setPressed(hit.id);
              };
              instance.onTapCancel = () {
                _activePointer = null;
                _pointerDownPos = null;
                _setPressed(null);
              };
              instance.onTapUp = (details) {
                _activePointer = null;
                _pointerDownPos = null;
                final hit = _hitCourse(details.localPosition.dy);
                if (hit != null) {
                  _triggerCourseDetail(hit);
                } else {
                  _setPressed(null);
                }
              };
            },
          ),
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
            () => LongPressGestureRecognizer(
              duration: AppMotion.longPressDuration,
            ),
            (instance) {
              instance.onLongPressStart = _startLongPress;
              instance.onLongPressMoveUpdate = (details) {
                _activeMenuSession?.updateScrub(details.globalPosition);
              };
              instance.onLongPressEnd = (details) {
                _activeMenuSession?.endScrub(details.globalPosition);
              };
              instance.onLongPressCancel = () {
                _activeMenuSession?.cancelScrub();
              };
            },
          ),
        },
        child: SizedBox(
          height: widget.totalHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (widget.courses.isEmpty && zoomController != null)
                _EmptyDayPrompt(
                  pageIndex: widget.pageIndex,
                  dayIndex: widget.dayIndex,
                  isTodayColumn: widget.isTodayColumn,
                  totalHeight: widget.totalHeight,
                  zoomController: zoomController,
                  scrollController: widget.scrollController,
                ),
              for (final course in widget.courses)
                _positionedCard(course, reduceMotion),
              if (shouldMountTimeIndicator)
                _CurrentTimeIndicator(
                  top: timeOffset,
                  currentTime: widget.currentTime,
                  pageIndex: widget.pageIndex,
                  dayIndex: widget.dayIndex,
                  zoomController: zoomController,
                  showInWeekView: widget.showWeekTimeLine,
                  showInDayView: widget.showDayTimeLine,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _positionedCard(Course course, bool reduceMotion) {
    final height = (course.endSection - course.startSection + 1) *
            widget.sectionHeight -
        _cardInset * 2;
    final isHidden =
        _liftedCourseId == course.id || _hiddenDetailCourseId == course.id;
    final isOngoing = widget.ongoingCourseIds.contains(course.id);
    final status = widget.courseStatuses[course.id];

    Widget content;
    if (isHidden) {
      // 详情展开或长按浮起期间隐藏网格原位卡片，同时保留外框 Key 供收起时动态定位。
      content = const SizedBox.shrink();
    } else {
      final card = CourseCard(
        key: ValueKey(course.id),
        course: course,
        cardHeight: height,
        style: widget.cardStyle,
        sectionTimes: widget.sectionTimes,
        status: status,
        isOngoing: isOngoing,
        pageIndex: widget.pageIndex,
        dayIndex: widget.dayIndex,
        gridMetrics: widget.gridMetrics,
        zoomController: widget.zoomController,
        onTap: () => _triggerCourseDetail(course),
        onLongPress: () => _triggerCourseMenu(course),
      );

      final innerCard = KeyedSubtree(
        key: _innerKeyFor(course.id),
        child: card,
      );

      if (!reduceMotion) {
        // 用 ValueListenableBuilder 隔离按压状态并把 CourseCard 放进 child，
        // 按下或划过卡片时绝不触发同列其余 CourseCard 重建。
        content = ValueListenableBuilder<String?>(
          valueListenable: _pressedCourseId,
          child: innerCard,
          builder: (context, pressedId, child) => PressScaleSpring(
            pressed: pressedId == course.id,
            pressedScale: 0.97,
            child: child!,
          ),
        );
      } else {
        content = innerCard;
      }
    }

    // 锚点 Key 放在缩放层外部，确保 _rectFor 始终采集未缩放的真实网格矩形。
    return Positioned(
      key: ValueKey(course.id),
      top: (course.startSection - 1) * widget.sectionHeight + _cardInset,
      left: _cardInset,
      right: _cardInset,
      height: height,
      child: KeyedSubtree(
        key: _keyFor(course.id),
        child: content,
      ),
    );
  }
}

/// 单日态空日居中提示（今天显示「今天没有课」，其他天显示「这天没有课」）。
/// 仅在 `|dayIndex - focus| < 1.5 && zoom > 0.40` 时挂载，并随纵向滚动位置保持在当前可视区内。
class _EmptyDayPrompt extends StatelessWidget {
  final int pageIndex;
  final int dayIndex;
  final bool isTodayColumn;
  final double totalHeight;
  final ScheduleZoomController zoomController;
  final ScrollController scrollController;

  const _EmptyDayPrompt({
    required this.pageIndex,
    required this.dayIndex,
    required this.isTodayColumn,
    required this.totalHeight,
    required this.zoomController,
    required this.scrollController,
  });

  double _computeVisibleTop() {
    final hasMetrics = scrollController.hasClients &&
        scrollController.position.hasViewportDimension;
    final viewportTop = hasMetrics ? scrollController.offset : 0.0;
    final viewportHeight = hasMetrics
        ? scrollController.position.viewportDimension
        : math.min(totalHeight, 480.0);
    final maxTop = math.max(40.0, totalHeight - 100.0);
    return (viewportTop + viewportHeight * 0.34).clamp(40.0, maxTop).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = isTodayColumn ? '今天没有课' : '这天没有课';
    final content = IgnorePointer(
      child: FadeTransition(
        opacity: zoomController.wideOpacityAnimation,
        child: Column(
          key: ValueKey('empty-day-hint-$dayIndex'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.event_available_outlined,
              size: 44,
              color: theme.hintColor.withValues(alpha: 0.72),
            ),
            const SizedBox(height: 10),
            Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(
                color: theme.hintColor,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );

    return ValueListenableBuilder<bool>(
      valueListenable: zoomController.mountWideFor(pageIndex, dayIndex),
      builder: (context, shouldMount, _) {
        if (!shouldMount) return const SizedBox.shrink();
        return AnimatedBuilder(
          animation: scrollController,
          child: content,
          builder: (context, child) => Positioned(
            left: 0,
            right: 0,
            top: _computeVisibleTop(),
            child: child!,
          ),
        );
      },
    );
  }
}

/// 今日列的当前时刻细线与起点圆点；按整周/单日独立开关显隐，缩放过渡期间平滑淡入淡出（零重建）。
class _CurrentTimeIndicator extends StatelessWidget {
  final double top;
  final DateTime? currentTime;
  final int pageIndex;
  final int dayIndex;
  final ScheduleZoomController? zoomController;
  final bool showInWeekView;
  final bool showInDayView;

  const _CurrentTimeIndicator({
    required this.top,
    required this.currentTime,
    required this.pageIndex,
    required this.dayIndex,
    required this.zoomController,
    required this.showInWeekView,
    required this.showInDayView,
  });

  Widget _buildTimeLabel(ColorScheme scheme, Color primary, String timeText) {
    return Container(
      key: const Key('week-view-now-time-label'),
      padding: const EdgeInsets.symmetric(
        horizontal: 6,
        vertical: 1.5,
      ),
      decoration: BoxDecoration(
        color: primary,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        timeText,
        softWrap: false,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.15,
          fontWeight: FontWeight.w700,
          color: scheme.onPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!showInWeekView && !showInDayView) {
      return const SizedBox.shrink();
    }

    final scheme = Theme.of(context).colorScheme;
    final primary = scheme.primary;
    final timeText = currentTime != null ? formatClockHHmm(currentTime!) : null;
    final zoom = zoomController;

    final narrowDot = Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        color: primary,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: primary.withValues(alpha: 0.4),
            blurRadius: 4,
          ),
        ],
      ),
    );

    final line = Container(
      width: double.infinity,
      height: 1.6,
      decoration: BoxDecoration(
        color: primary.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(1),
      ),
    );

    // 独立挂载的周视图（无单日缩放控制器）仅受「课表页当前时刻线」控制。
    if (zoom == null) {
      if (!showInWeekView) return const SizedBox.shrink();
      return Positioned(
        key: const Key('week-view-now-indicator'),
        top: math.max(0, top - 3.5),
        left: -2,
        right: 1,
        child: IgnorePointer(
          child: Row(
            children: [
              narrowDot,
              Expanded(child: line),
            ],
          ),
        ),
      );
    }

    // 仅课表页开启：整周态显示，放大进入单日时随 narrowOpacity 平滑淡出并卸载。
    if (showInWeekView && !showInDayView) {
      return ValueListenableBuilder<bool>(
        valueListenable: zoom.mountNarrowNotifier,
        builder: (context, showNarrow, _) {
          if (!showNarrow) return const SizedBox.shrink();
          return Positioned(
            key: const Key('week-view-now-indicator'),
            top: math.max(0, top - 3.5),
            left: -2,
            right: 1,
            child: IgnorePointer(
              child: FadeTransition(
                opacity: zoom.narrowOpacityAnimation,
                child: Row(
                  children: [
                    narrowDot,
                    Expanded(child: line),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    // 仅今日页开启：整周态卸载隐藏，进入今天单日时随 wideOpacity 平滑淡入细线与时刻标签。
    if (!showInWeekView && showInDayView) {
      return ValueListenableBuilder<bool>(
        valueListenable: zoom.mountWideFor(pageIndex, dayIndex),
        builder: (context, showWide, _) {
          if (!showWide) return const SizedBox.shrink();
          return Positioned(
            key: const Key('week-view-now-indicator'),
            top: math.max(0, top - 9.0),
            left: -2,
            right: 1,
            height: 18,
            child: IgnorePointer(
              child: FadeTransition(
                opacity: zoom.wideOpacityAnimation,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    line,
                    if (timeText != null)
                      _buildTimeLabel(scheme, primary, timeText),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    // 两项均开启：细线全程连续，整周起点圆点与单日左侧时刻标签在缩放过渡期交叉淡换。
    return Positioned(
      key: const Key('week-view-now-indicator'),
      top: math.max(0, top - 9.0),
      left: -2,
      right: 1,
      height: 18,
      child: IgnorePointer(
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Row(
              children: [
                FadeTransition(
                  opacity: zoom.narrowOpacityAnimation,
                  child: narrowDot,
                ),
                Expanded(child: line),
              ],
            ),
            if (timeText != null)
              ValueListenableBuilder<bool>(
                valueListenable: zoom.mountWideFor(pageIndex, dayIndex),
                builder: (context, showWide, _) {
                  if (!showWide) return const SizedBox.shrink();
                  return FadeTransition(
                    opacity: zoom.wideOpacityAnimation,
                    child: _buildTimeLabel(scheme, primary, timeText),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}

/// 同一周页只解析一次主题和系统字号，所有课程卡片共享。
class CourseCardStyle {
  final Brightness brightness;
  final CoursePaletteStyle paletteStyle;
  final TextStyle name;
  final TextStyle? location;
  final double lineHeight;

  const CourseCardStyle._(this.brightness, this.paletteStyle, this.name,
      this.location, this.lineHeight);

  factory CourseCardStyle.of(
    BuildContext context, {
    CoursePaletteStyle paletteStyle = CoursePaletteStyle.classic,
  }) {
    final theme = Theme.of(context);
    final name = theme.textTheme.labelMedium!.copyWith(
      color: Colors.white,
      fontWeight: FontWeight.w600,
      height: 1.25,
    );
    final location = theme.textTheme.labelSmall?.copyWith(
      color: _cardLocationColor,
      fontWeight: FontWeight.w500,
    );
    final height =
        MediaQuery.textScalerOf(context).scale(name.fontSize!) * name.height!;
    return CourseCardStyle._(
        theme.brightness, paletteStyle, name, location, height);
  }
}

/// 网格课程卡片内部的窄文字排版（供网格卡片、详情变形淡出预览与页面生长落点共用，避免行高/行数漂移）。
class CourseCardNarrowContent extends StatelessWidget {
  final Course course;
  final double cardHeight;
  final CourseCardStyle style;
  final Key? textKey;

  const CourseCardNarrowContent({
    super.key,
    required this.course,
    required this.cardHeight,
    required this.style,
    this.textKey,
  });

  @override
  Widget build(BuildContext context) {
    final location = course.location?.trim() ?? '';
    final height = cardHeight - _cardPadding.vertical;
    return Padding(
      padding: _cardPadding,
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: course.name),
            if (location.isNotEmpty)
              TextSpan(text: '\n@$location', style: style.location),
          ],
        ),
        key: textKey,
        style: style.name,
        maxLines: math.max(1, (height / style.lineHeight).floor()),
        overflow: TextOverflow.clip,
      ),
    );
  }
}

/// 单日视图宽版卡片内容（规格 §4.3）：
/// - 课程名（16 sp 粗体，最多两行）；
/// - `08:00–09:40 · 第1-2节`（优先课程显式钟点、回退节次时间表，无钟点仅显示 `第1-2节`）；
/// - `D1318 · 教师`（仅教室或仅教师时优雅只显示存在项，不留孤立 `·`）；
/// - 今天的上课状态右上角标签：`进行中`、`未开始`、`已结束`。
class CourseCardWideContent extends StatelessWidget {
  final Course course;
  final double cardHeight;
  final Map<int, SectionTime> sectionTimes;
  final CourseStatus? status;

  const CourseCardWideContent({
    super.key,
    required this.course,
    required this.cardHeight,
    required this.sectionTimes,
    this.status,
  });

  @override
  Widget build(BuildContext context) {
    final compact = cardHeight < 84.0;
    final scheduleLine = formatWideCardScheduleLine(course, sectionTimes);
    final metaLine = formatWideCardMetaLine(course);
    final padding = compact
        ? const EdgeInsets.fromLTRB(14, 6, 12, 6)
        : const EdgeInsets.fromLTRB(16, 12, 14, 10);

    return ClipRect(
      child: MetaData(
        key: ValueKey('course-wide-${course.id}'),
        behavior: HitTestBehavior.opaque,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minHeight: 0.0,
          maxHeight: double.infinity,
          child: Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        course.name,
                        maxLines: compact ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if (status != null) ...[
                      const SizedBox(width: 8),
                      _WideCardStatusBadge(
                        courseId: course.id,
                        status: status!,
                      ),
                    ],
                  ],
                ),
                SizedBox(height: compact ? 2 : 5),
                Text(
                  scheduleLine,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.90),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (metaLine.isNotEmpty) ...[
                  SizedBox(height: compact ? 1 : 2),
                  Text(
                    metaLine,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: Colors.white.withValues(alpha: 0.86),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 单日宽版卡片右上角状态标签（仅当前周的今天显示）。
class _WideCardStatusBadge extends StatelessWidget {
  final String courseId;
  final CourseStatus status;

  const _WideCardStatusBadge({
    required this.courseId,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
    final label = courseStatusLabel(status);
    final (bg, fg, showDot) = switch (status) {
      CourseStatus.ongoing => (
          Colors.white.withValues(alpha: 0.94),
          Theme.of(context).colorScheme.primary,
          true,
        ),
      CourseStatus.upcoming => (
          Colors.white.withValues(alpha: 0.22),
          Colors.white,
          false,
        ),
      CourseStatus.done => (
          Colors.black.withValues(alpha: 0.18),
          Colors.white.withValues(alpha: 0.84),
          false,
        ),
    };

    return Container(
      key: ValueKey('course-status-$courseId'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(
                color: fg,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            softWrap: false,
            style: TextStyle(
              fontSize: 11,
              height: 1.2,
              fontWeight:
                  status == CourseStatus.ongoing ? FontWeight.w700 : FontWeight.w600,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

/// 全天行整周课色条内部文字排版（供全天行、详情变形淡出预览与页面生长落点共用）。
class FullWeekBarContent extends StatelessWidget {
  final FullWeekCourse course;

  const FullWeekBarContent({super.key, required this.course});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 24),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      alignment: Alignment.centerLeft,
      child: Text(
        '${course.name} · 整周',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// 课程卡片：课程色实色圆角色块；
/// 整周态显示窄版（课名 + `@教室`），单日态平滑交叉淡化为宽版（课名 + 时刻节次 + 地点教师 + 今日状态）。
///
/// 缩放与切天全程仅触发底层 RenderObject 重绘与离散槽位切换，绝不逐帧重建 [CourseCard]。
class CourseCard extends StatelessWidget {
  final Course course;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final double cardHeight;
  final CourseCardStyle style;
  final Map<int, SectionTime> sectionTimes;
  final CourseStatus? status;
  final bool isOngoing;
  final int pageIndex;
  final int dayIndex;
  final _GridMetrics? gridMetrics;
  final ScheduleZoomController? zoomController;

  const CourseCard({
    super.key,
    required this.course,
    required this.onTap,
    required this.onLongPress,
    required this.cardHeight,
    required this.style,
    this.sectionTimes = const {},
    this.status,
    this.isOngoing = false,
    this.pageIndex = 0,
    this.dayIndex = 0,
    this.gridMetrics,
    this.zoomController,
  });

  @override
  Widget build(BuildContext context) {
    final baseColor = courseCardColor(
      Color(course.colorValue),
      style.brightness,
      paletteStyle: style.paletteStyle,
    );
    final zoom = zoomController;
    final metrics = gridMetrics;

    Widget ongoingOverlay() => IgnorePointer(
          child: DecoratedBox(
            key: ValueKey('course-ongoing-${course.id}'),
            decoration: BoxDecoration(
              borderRadius: _cardBorderRadius,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.72),
                width: 1.4,
              ),
            ),
            child: const Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: EdgeInsets.all(4),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                  child: SizedBox(width: 5, height: 5),
                ),
              ),
            ),
          ),
        );

    final Widget narrowContent = CourseCardNarrowContent(
      course: course,
      cardHeight: cardHeight,
      style: style,
      textKey: const Key('course-card-text'),
    );

    if (zoom == null || metrics == null) {
      Widget body = DecoratedBox(
        decoration: BoxDecoration(
          color: baseColor,
          borderRadius: _cardBorderRadius,
        ),
        child: narrowContent,
      );
      if (isOngoing) {
        body = Stack(
          fit: StackFit.expand,
          children: [body, ongoingOverlay()],
        );
      }
      return Semantics(
        container: true,
        button: true,
        excludeSemantics: true,
        label: _semanticLabel,
        hint: '点击查看详情，长按展开快捷操作',
        onTap: onTap,
        onLongPress: onLongPress,
        child: body,
      );
    }

    final doneColor = status == CourseStatus.done
        ? desaturateCourseColor(baseColor, style.brightness)
        : null;

    // 指针事件由列统一命中；读屏操作仍然逐张卡片触发。
    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: _semanticLabel,
      hint: '点击查看详情，长按展开快捷操作',
      onTap: onTap,
      onLongPress: onLongPress,
      child: _AnimatedRRectCardBox(
        zoomListenable: zoom.zoomListenable,
        baseColor: baseColor,
        doneColor: doneColor,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. 窄版文字：固定按窄列宽度排版不换行，zoom 0 -> 0.35 淡出后卸载。
            ValueListenableBuilder<bool>(
              valueListenable: zoom.mountNarrowNotifier,
              builder: (context, showNarrow, _) {
                if (!showNarrow) return const SizedBox.shrink();
                return FadeTransition(
                  opacity: zoom.narrowOpacityAnimation,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _FixedWidthClipSlot(
                        metrics: metrics,
                        mode: _CardSlotMode.narrow,
                        child: narrowContent,
                      ),
                      if (isOngoing) ongoingOverlay(),
                    ],
                  ),
                );
              },
            ),
            // 2. 宽版文字：只为 |dayIndex - focus| < 1.5 的列挂载，固定按整列宽排版，zoom 0.45 -> 0.85 淡入。
            ValueListenableBuilder<bool>(
              valueListenable: zoom.mountWideFor(pageIndex, dayIndex),
              builder: (context, showWide, _) {
                if (!showWide) return const SizedBox.shrink();
                return FadeTransition(
                  opacity: zoom.wideOpacityAnimation,
                  child: _FixedWidthClipSlot(
                    metrics: metrics,
                    mode: _CardSlotMode.wide,
                    child: CourseCardWideContent(
                      course: course,
                      cardHeight: cardHeight,
                      sectionTimes: sectionTimes,
                      status: status,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  String get _semanticLabel {
    final details = <String>[
      course.name,
      '周${AppConstants.weekdayLabels[course.dayOfWeek - 1]}',
      '第${course.startSection}到${course.endSection}节',
      if (course.location != null && course.location!.trim().isNotEmpty)
        course.location!.trim(),
      if (course.teacher != null && course.teacher!.trim().isNotEmpty)
        course.teacher!.trim(),
      if (status != null) courseStatusLabel(status!),
    ];
    return details.join('，');
  }
}

/// 零重建圆角背景与裁切容器：直接监听 [zoomListenable] 在 `paint` 阶段插值圆角（`6 -> 18 dp`）
/// 与今天已结束课程的降饱和背景色，完全不触发任何 Widget 重建。
class _AnimatedRRectCardBox extends SingleChildRenderObjectWidget {
  final ValueListenable<double> zoomListenable;
  final Color baseColor;
  final Color? doneColor;

  const _AnimatedRRectCardBox({
    required this.zoomListenable,
    required this.baseColor,
    required this.doneColor,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderAnimatedRRectCardBox(
        zoomListenable: zoomListenable,
        baseColor: baseColor,
        doneColor: doneColor,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAnimatedRRectCardBox renderObject,
  ) {
    renderObject
      ..zoomListenable = zoomListenable
      ..baseColor = baseColor
      ..doneColor = doneColor;
  }
}

class _RenderAnimatedRRectCardBox extends RenderProxyBox {
  ValueListenable<double> _zoomListenable;
  Color _baseColor;
  Color? _doneColor;

  _RenderAnimatedRRectCardBox({
    required ValueListenable<double> zoomListenable,
    required Color baseColor,
    required Color? doneColor,
  })  : _zoomListenable = zoomListenable,
        _baseColor = baseColor,
        _doneColor = doneColor;

  set zoomListenable(ValueListenable<double> value) {
    if (identical(_zoomListenable, value)) return;
    if (attached) _zoomListenable.removeListener(markNeedsPaint);
    _zoomListenable = value;
    if (attached) _zoomListenable.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  set baseColor(Color value) {
    if (_baseColor == value) return;
    _baseColor = value;
    markNeedsPaint();
  }

  set doneColor(Color? value) {
    if (_doneColor == value) return;
    _doneColor = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _zoomListenable.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _zoomListenable.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) {
      layer = null;
      return;
    }
    final z = _zoomListenable.value.clamp(0.0, 1.0);
    final radius = computeCardBorderRadius(z);
    final fillColor = _doneColor != null
        ? Color.lerp(_baseColor, _doneColor, z)!
        : _baseColor;
    final rect = offset & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    context.canvas.drawRRect(rrect, Paint()..color = fillColor);

    if (child != null) {
      layer = context.pushClipRRect(
        needsCompositing,
        offset,
        Offset.zero & size,
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
        super.paint,
        oldLayer: layer as ClipRRectLayer?,
      );
    } else {
      layer = null;
    }
  }
}

enum _CardSlotMode { narrow, wide }

/// 让窄版或宽版文字始终按固定目标宽度排版一次，不随卡片变形逐帧重新换行或缩放文字。
class _FixedWidthClipSlot extends SingleChildRenderObjectWidget {
  final _GridMetrics metrics;
  final _CardSlotMode mode;

  const _FixedWidthClipSlot({
    required this.metrics,
    required this.mode,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFixedWidthClipSlot(metrics: metrics, mode: mode);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFixedWidthClipSlot renderObject,
  ) {
    renderObject
      ..metrics = metrics
      ..mode = mode;
  }
}

class _RenderFixedWidthClipSlot extends RenderShiftedBox {
  _GridMetrics _metrics;
  _CardSlotMode _mode;

  _RenderFixedWidthClipSlot({
    required _GridMetrics metrics,
    required _CardSlotMode mode,
  })  : _metrics = metrics,
        _mode = mode,
        super(null);

  set metrics(_GridMetrics value) {
    if (identical(_metrics, value)) return;
    _metrics = value;
    markNeedsLayout();
  }

  set mode(_CardSlotMode value) {
    if (_mode == value) return;
    _mode = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    final c = child;
    if (c == null) return;
    final gridW = _metrics.gridWidth;
    final targetWidth = gridW > 0.0
        ? math.max(
            0.0,
            (_mode == _CardSlotMode.narrow ? gridW / 7.0 : gridW) -
                _cardInset * 2,
          )
        : size.width;
    c.layout(
      BoxConstraints.tightFor(width: targetWidth, height: size.height),
      parentUsesSize: false,
    );
    (c.parentData! as BoxParentData).offset = Offset.zero;
  }
}

/// 无课程时的友好空状态。区分"无任何课程"和"本周无课"。
class _EmptyWeekHint extends StatefulWidget {
  final bool hasAnyCourses;
  final VoidCallback? onImport;
  final VoidCallback? onWebViewImport;
  const _EmptyWeekHint({
    required this.hasAnyCourses,
    this.onImport,
    this.onWebViewImport,
  });

  @override
  State<_EmptyWeekHint> createState() => _EmptyWeekHintState();
}

class _EmptyWeekHintState extends State<_EmptyWeekHint> {
  final GlobalKey _importButtonKey = GlobalKey();

  PageMorphAnchor? _resolveImportButtonAnchor() {
    if (!mounted) return null;
    final rect = resolveVisibleGlobalRect(_importButtonKey, context);
    if (rect == null) return null;
    final scheme = Theme.of(context).colorScheme;
    return PageMorphAnchor(
      rect: rect,
      backgroundColor: scheme.surface,
      borderRadius: 12.0,
      centerContent: true,
      contentBuilder: (_) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.upload_file_outlined, size: 18, color: scheme.primary),
          const SizedBox(width: 8),
          Text(
            '导入课表',
            style: TextStyle(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  void _handleImportTap() {
    final anchor = _resolveImportButtonAnchor();
    if (anchor != null) {
      PageMorphCoordinator.stage(
        path: '/import',
        spec: PageMorphSpec(
          origin: anchor,
          resolveReturnTarget: _resolveImportButtonAnchor,
        ),
      );
    }
    widget.onImport?.call();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.event_available_outlined,
              size: 56, color: theme.hintColor),
          const SizedBox(height: 12),
          Text(
            widget.hasAnyCourses ? '本周暂无课程' : '尚未导入课程',
            style:
                theme.textTheme.titleMedium?.copyWith(color: theme.hintColor),
          ),
          const SizedBox(height: 4),
          Text(
            widget.hasAnyCourses ? '当前周次没有安排课程\n试试切换到其他周次' : '从教务系统导入或手动添加课程',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
            textAlign: TextAlign.center,
          ),
          if (!widget.hasAnyCourses &&
              (widget.onImport != null || widget.onWebViewImport != null)) ...[
            const SizedBox(height: 16),
            if (widget.onWebViewImport != null)
              TactilePress(
                pressedScale: 0.96,
                child: FilledButton.icon(
                  onPressed: widget.onWebViewImport,
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: const Text('从教务导入'),
                ),
              ),
            if (widget.onWebViewImport != null && widget.onImport != null)
              const SizedBox(height: 8),
            if (widget.onImport != null)
              TactilePress(
                pressedScale: 0.96,
                child: OutlinedButton.icon(
                  key: _importButtonKey,
                  onPressed: _handleImportTap,
                  icon: const Icon(Icons.upload_file_outlined, size: 18),
                  label: const Text('导入课表'),
                ),
              ),
          ],
        ],
      ),
    );
  }
}
