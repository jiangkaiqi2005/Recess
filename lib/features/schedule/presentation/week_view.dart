import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/core/widgets/load_failed_view.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';
import 'course_detail_sheet.dart';

/// 每节高度（px）。节次多到超出屏幕时网格区可纵向滚动。
const double _sectionHeight = 56.0;

/// 卡片与节格之间的留白。
const double _cardInset = 2.0;

/// 左侧时间轴宽度。
const double _timeAxisWidth = 36.0;

/// 表格底部在系统导航条之外额外留出的空白。
const double _bottomGap = 24.0;

const _cardBorderRadius = BorderRadius.all(Radius.circular(6));
const _cardPadding = EdgeInsets.fromLTRB(5, 5, 4, 4);
const double _cardVerticalPadding = 9.0;
final Color _cardLocationColor = Colors.white.withValues(alpha: 0.9);

/// 周视图课程表：左侧节次时间轴 + 右侧 7 天列，课程卡片按节次定位。
/// 点击课程卡片弹出详情，长按进入编辑。
class WeekView extends ConsumerWidget {
  final int selectedWeek;
  final VoidCallback? onImport;
  final VoidCallback? onWebViewImport;

  const WeekView({
    super.key,
    required this.selectedWeek,
    this.onImport,
    this.onWebViewImport,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final courseIndexAsync = ref.watch(courseWeekIndexProvider);
    final sectionTimes = ref.watch(sectionTimesProvider);
    final maxTimedSection = ref.watch(maxTimedSectionProvider);
    // 只取一次当前日期，避免多次 DateTime.now() 在午夜边界不一致。
    final now = DateTime.now();
    final todayWeekday = now.weekday; // 1..7

    final textScaler = MediaQuery.textScalerOf(context);
    // 节高随系统字号缩放（clamp 1.0–1.6）：大字号下自动加高避免挤压。
    final sectionHeight = _sectionHeight *
        (textScaler.scale(12) / 12).clamp(1.0, 1.6);

    // 学期开学日期，用于推算选中周每天的实际日期。
    final semesterAsync = ref.watch(activeSemesterProvider);
    final semester = semesterAsync.valueOrNull;
    final semesterStart = semester?.startDate;
    // 仅当查看的是当前周时，才在表头标示"今天"（避免查看历史/未来周时
    // 误标某一天的日期）。学期外没有可高亮的当前教学周。
    final currentWeek = semester != null ? teachingWeekOf(semester, now) : null;
    final isCurrentWeek = currentWeek != null && currentWeek == selectedWeek;

    final fullWeekIndex = ref.watch(fullWeekCourseIndexProvider);
    final weekFullWeek = fullWeekIndex.forWeek(selectedWeek);

    return Column(
      children: [
        _DayHeaderRow(
          todayWeekday: todayWeekday,
          semesterStart: semesterStart,
          selectedWeek: selectedWeek,
          isCurrentWeek: isCurrentWeek,
        ),
        if (weekFullWeek.isNotEmpty) _AllDayRow(courses: weekFullWeek),
        Expanded(
          // 当前学期（上游）失败时不能当作无课程：同样进入失败重试状态。
          child: semesterAsync.hasError && !semesterAsync.isLoading
              ? LoadFailedView(
                  title: '课表加载失败',
                  message: '课程数据没有读取出来，点击重试重新加载',
                  onRetry: () => _retryReload(ref),
                )
              : courseIndexAsync.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (e, _) => LoadFailedView(
                    title: '课表加载失败',
                    message: '课程数据没有读取出来，点击重试重新加载',
                    onRetry: () => _retryReload(ref),
                  ),
                  data: (courseIndex) {
                    final byDay = courseIndex.daysForWeek(selectedWeek);

                    if (byDay == null) {
                      // 只有整周课的周：全天行已经显示课程，这里不能再说“暂无课程”。
                      if (weekFullWeek.isNotEmpty) {
                        return const _NoSectionCoursesHint();
                      }
                      return _EmptyWeekHint(
                        hasAnyCourses: courseIndex.hasAnyCourses ||
                            fullWeekIndex.hasAnyCourses,
                        onImport: onImport,
                        onWebViewImport: onWebViewImport,
                      );
                    }

                    final sectionCount = math.max(
                      maxTimedSection,
                      courseIndex.maxCourseEndSection,
                    );
                    final totalHeight = sectionCount * sectionHeight;

                    // 整页共享文字样式与行高，避免 20-35 张卡片逐一查询 Theme/MediaQuery 与嵌套 LayoutBuilder。
                    final theme = Theme.of(context);
                    final brightness = theme.brightness;
                    final cardNameStyle = theme.textTheme.labelMedium!.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                    );
                    final cardLocationStyle = theme.textTheme.labelSmall?.copyWith(
                      color: _cardLocationColor,
                      fontWeight: FontWeight.w500,
                    );
                    final cardLineHeight =
                        textScaler.scale(cardNameStyle.fontSize!) *
                            cardNameStyle.height!;

                    void handleTapCourse(Course course) =>
                        showCourseDetailSheet(context, course, sectionTimes);
                    void handleLongPressCourse(Course course) => context.push(
                          '/course/edit',
                          extra: course.id,
                        );

                    return SingleChildScrollView(
                      key: const Key('week-view-vertical-scroll'),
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
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (var i = 0; i < 7; i++)
                                    Expanded(
                                      child: _DayColumn(
                                        sectionHeight: sectionHeight,
                                        courses: byDay[i],
                                        totalHeight: totalHeight,
                                        brightness: brightness,
                                        cardNameStyle: cardNameStyle,
                                        cardLocationStyle: cardLocationStyle,
                                        cardLineHeight: cardLineHeight,
                                        onTapCourse: handleTapCourse,
                                        onLongPressCourse: handleLongPressCourse,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// 重试重新加载真正失败的数据源：课程流与当前学期（上游）一起失效，
  /// 不把上游失败当成无课程。不会切换学期或重置查看周。
  void _retryReload(WidgetRef ref) {
    ref.invalidate(activeSemesterProvider);
    ref.invalidate(scheduleCoursesProvider);
    ref.invalidate(scheduleFullWeekCoursesProvider);
  }
}

/// 星期表头下方的全天行：本周的整周课各占一条横跨 7 列的色条。
class _AllDayRow extends StatelessWidget {
  final List<FullWeekCourse> courses;
  const _AllDayRow({required this.courses});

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
                  Padding(
                    padding: const EdgeInsets.all(_cardInset),
                    child: Semantics(
                      button: true,
                      excludeSemantics: true,
                      label: '${c.name}，整周',
                      hint: '点击查看详情',
                      child: Material(
                        color: courseCardColor(
                          Color(c.colorValue),
                          theme.brightness,
                        ),
                        borderRadius: BorderRadius.circular(6),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () =>
                              showFullWeekCourseDetailSheet(context, c),
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 24),
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${c.name} · 整周',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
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

/// 顶部星期表头：左上角显示月份，每列星期下方显示日期，今天加粗并着主题色。
class _DayHeaderRow extends StatelessWidget {
  final int todayWeekday;
  final DateTime? semesterStart;
  final int selectedWeek;
  final bool isCurrentWeek;
  const _DayHeaderRow({
    required this.todayWeekday,
    required this.semesterStart,
    required this.selectedWeek,
    required this.isCurrentWeek,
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
          ...List.generate(7, (i) {
            final day = i + 1;
            final isToday = isCurrentWeek && day == todayWeekday;
            final date = hasDates ? dates[i] : null;
            return Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '周${AppConstants.weekdayLabels[i]}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight:
                            isToday ? FontWeight.bold : FontWeight.normal,
                        color: isToday
                            ? theme.colorScheme.primary
                            : theme.hintColor,
                      ),
                    ),
                    if (date != null) ...[
                      const SizedBox(height: 1),
                      Text(
                        '${date.day}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight:
                              isToday ? FontWeight.bold : FontWeight.normal,
                          color: isToday
                              ? theme.colorScheme.primary
                              : theme.hintColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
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
    // 36 宽的时间轴放不下 11sp 的 "08:00"，起止时间是全页唯一降到 10sp 的文字。
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      fontSize: 10,
      letterSpacing: -0.2,
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.15,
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
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.1,
                  ),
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
/// 由单列统一承接点击与长按，避免每张卡片各自创建 GestureRecognizer。
class _DayColumn extends StatelessWidget {
  final List<Course> courses;
  final double sectionHeight;
  final double totalHeight;
  final Brightness brightness;
  final TextStyle cardNameStyle;
  final TextStyle? cardLocationStyle;
  final double cardLineHeight;
  final void Function(Course) onTapCourse;
  final void Function(Course) onLongPressCourse;

  const _DayColumn({
    required this.courses,
    required this.sectionHeight,
    required this.totalHeight,
    required this.brightness,
    required this.cardNameStyle,
    required this.cardLocationStyle,
    required this.cardLineHeight,
    required this.onTapCourse,
    required this.onLongPressCourse,
  });

  Course? _hitCourse(double dy) {
    // 逆序匹配与 Stack 绘制层级一致：后绘制（叠在上层）的课程优先命中。
    for (var i = courses.length - 1; i >= 0; i--) {
      final c = courses[i];
      final top = (c.startSection - 1) * sectionHeight + _cardInset;
      final bottom = (c.endSection) * sectionHeight - _cardInset;
      if (dy >= top && dy <= bottom) return c;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (courses.isEmpty) {
      return SizedBox(height: totalHeight);
    }
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTapUp: (details) {
        final hit = _hitCourse(details.localPosition.dy);
        if (hit != null) onTapCourse(hit);
      },
      onLongPressStart: (details) {
        final hit = _hitCourse(details.localPosition.dy);
        if (hit != null) onLongPressCourse(hit);
      },
      child: SizedBox(
        height: totalHeight,
        child: Stack(
          children: [
            for (final c in courses)
              () {
                final top = (c.startSection - 1) * sectionHeight + _cardInset;
                final height =
                    (c.endSection - c.startSection + 1) * sectionHeight -
                        _cardInset * 2;
                return Positioned(
                  key: ValueKey(c.id),
                  top: top,
                  left: _cardInset,
                  right: _cardInset,
                  height: height,
                  child: CourseCard(
                    key: ValueKey(c.id),
                    course: c,
                    cardHeight: height,
                    brightness: brightness,
                    nameStyle: cardNameStyle,
                    locationStyle: cardLocationStyle,
                    lineHeight: cardLineHeight,
                    handleGestures: false,
                    onTap: () => onTapCourse(c),
                    onLongPress: () => onLongPressCourse(c),
                  ),
                );
              }(),
          ],
        ),
      ),
    );
  }
}

/// 课程卡片：课程色实色圆角色块，白字只写课名和“@教室”。
///
/// 教师与课程平台不上卡片，只在详情面板里显示；语义标签仍包含教师。
class CourseCard extends StatelessWidget {
  final Course course;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final double? cardHeight;
  final Brightness? brightness;
  final TextStyle? nameStyle;
  final TextStyle? locationStyle;
  final double? lineHeight;
  final bool handleGestures;

  const CourseCard({
    super.key,
    required this.course,
    required this.onTap,
    required this.onLongPress,
    this.cardHeight,
    this.brightness,
    this.nameStyle,
    this.locationStyle,
    this.lineHeight,
    this.handleGestures = true,
  });

  @override
  Widget build(BuildContext context) {
    final resolvedBrightness = brightness ?? Theme.of(context).brightness;
    final background = courseCardColor(
      Color(course.colorValue),
      resolvedBrightness,
    );
    final location = course.location?.trim() ?? '';

    Widget buildText(double availableHeight) {
      final theme = nameStyle == null ? Theme.of(context) : null;
      final resolvedNameStyle = nameStyle ??
          theme!.textTheme.labelMedium!.copyWith(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            height: 1.25,
          );
      final resolvedLocationStyle = locationStyle ??
          theme?.textTheme.labelSmall?.copyWith(
            color: _cardLocationColor,
            fontWeight: FontWeight.w500,
          );
      // 按卡片可用高度能容纳的行数截断，字号跟随系统缩放。
      final resolvedLineHeight = lineHeight ??
          MediaQuery.textScalerOf(context).scale(resolvedNameStyle.fontSize!) *
              resolvedNameStyle.height!;
      final maxLines =
          math.max(1, (availableHeight / resolvedLineHeight).floor());
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: course.name),
            if (location.isNotEmpty)
              TextSpan(
                text: '\n@$location',
                style: resolvedLocationStyle,
              ),
          ],
        ),
        key: const Key('course-card-text'),
        style: resolvedNameStyle,
        maxLines: maxLines,
        overflow: TextOverflow.clip,
      );
    }

    final height = cardHeight;
    final content = height != null
        ? buildText(math.max(0.0, height - _cardVerticalPadding))
        : LayoutBuilder(
            builder: (context, constraints) => buildText(constraints.maxHeight),
          );

    Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        borderRadius: _cardBorderRadius,
      ),
      child: Padding(
        padding: _cardPadding,
        child: content,
      ),
    );
    if (handleGestures) {
      surface = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: surface,
      );
    }

    return Semantics(
      container: true,
      button: true,
      excludeSemantics: true,
      label: _semanticLabel,
      hint: '点击查看详情，长按编辑',
      onTap: handleGestures ? null : onTap,
      onLongPress: handleGestures ? null : onLongPress,
      child: surface,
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
    ];
    return details.join('，');
  }
}

final Map<int, Color> _customCourseColorCache = <int, Color>{};

/// 色板使用已确认的主题色值；自定义颜色保留原来的白字可读性处理并缓存结果。
Color courseCardColor(Color base, Brightness brightness) {
  final value = base.toARGB32();
  if (AppConstants.coursePaletteIndex(value) != null) {
    return Color(AppConstants.courseDisplayColor(
      value,
      dark: brightness == Brightness.dark,
    ));
  }
  final cacheKey = (value << 1) | (brightness == Brightness.dark ? 1 : 0);
  final cached = _customCourseColorCache[cacheKey];
  if (cached != null) return cached;

  var hsl = HSLColor.fromColor(base);
  var color = base;
  while (_contrastWithWhite(color) < 3.0 && hsl.lightness > 0) {
    hsl = hsl.withLightness(math.max(0, hsl.lightness - 0.01));
    color = hsl.toColor();
  }
  if (brightness == Brightness.dark) {
    color = hsl.withLightness(hsl.lightness * 0.82).toColor();
  }
  if (_customCourseColorCache.length >= 64) {
    _customCourseColorCache.clear();
  }
  _customCourseColorCache[cacheKey] = color;
  return color;
}

double _contrastWithWhite(Color background) =>
    1.05 / (background.computeLuminance() + 0.05);

/// 无课程时的友好空状态。区分"无任何课程"和"本周无课"。
class _EmptyWeekHint extends StatelessWidget {
  final bool hasAnyCourses;
  final VoidCallback? onImport;
  final VoidCallback? onWebViewImport;
  const _EmptyWeekHint({
    required this.hasAnyCourses,
    this.onImport,
    this.onWebViewImport,
  });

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
            hasAnyCourses ? '本周暂无课程' : '尚未导入课程',
            style:
                theme.textTheme.titleMedium?.copyWith(color: theme.hintColor),
          ),
          const SizedBox(height: 4),
          Text(
            hasAnyCourses ? '当前周次没有安排课程\n试试切换到其他周次' : '从教务系统导入或手动添加课程',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
            textAlign: TextAlign.center,
          ),
          if (!hasAnyCourses &&
              (onImport != null || onWebViewImport != null)) ...[
            const SizedBox(height: 16),
            if (onWebViewImport != null)
              FilledButton.icon(
                onPressed: onWebViewImport,
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: const Text('从教务导入'),
              ),
            if (onWebViewImport != null && onImport != null)
              const SizedBox(height: 8),
            if (onImport != null)
              OutlinedButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: const Text('导入课表'),
              ),
          ],
        ],
      ),
    );
  }
}
