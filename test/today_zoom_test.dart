import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/domain/today_zoom_math.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';
import 'package:recess/features/settings/domain/section_time.dart';

import 'support/provider_wait.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('today_zoom_math 纯函数单测', () {
    test('resolveDockDragWantsToday 中点与速度投影阈值与控制器规则一致', () {
      expect(
        resolveDockDragWantsToday(zoom: 0.49, velocityPerSegment: 0),
        isFalse,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.5, velocityPerSegment: 0),
        isTrue,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.2, velocityPerSegment: 2.0),
        isFalse,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.2, velocityPerSegment: 2.5),
        isTrue,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.0, velocityPerSegment: 2.3),
        isTrue,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.9, velocityPerSegment: -10),
        isFalse,
      );
      // 严格 > 2.2 阈值边界：2.2 本身需靠投影 >= 0.5 才落今日侧。
      expect(
        resolveDockDragWantsToday(zoom: 0.2, velocityPerSegment: 2.2),
        isFalse,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.24, velocityPerSegment: 2.2),
        isTrue,
      );
      // 今日侧左甩由投影公式回落课表侧。
      expect(
        resolveDockDragWantsToday(zoom: 0.5, velocityPerSegment: -2.0),
        isFalse,
      );
      expect(
        resolveDockDragWantsToday(zoom: 0.8, velocityPerSegment: -2.0),
        isTrue,
      );
    });

    test('computeDayColumnGeometry 在 zoom = 0 / 0.5 / 1 下精确满足插值公式', () {
      const w = 350.0;
      // zoom = 0: 7 等分
      for (var i = 0; i < 7; i++) {
        final g = computeDayColumnGeometry(
          index: i,
          focus: 4.0,
          zoom: 0.0,
          totalWidth: w,
        );
        expect(g.left, closeTo(i * w / 7, 1e-6));
        expect(g.width, closeTo(w / 7, 1e-6));
      }

      // zoom = 1: focus 列占满 [0, w]，左右列按整列宽排列
      final focused = computeDayColumnGeometry(
        index: 4,
        focus: 4.0,
        zoom: 1.0,
        totalWidth: w,
      );
      expect(focused.left, closeTo(0.0, 1e-6));
      expect(focused.width, closeTo(w, 1e-6));

      final prev = computeDayColumnGeometry(
        index: 3,
        focus: 4.0,
        zoom: 1.0,
        totalWidth: w,
      );
      expect(prev.left, closeTo(-w, 1e-6));
      expect(prev.width, closeTo(w, 1e-6));

      // zoom = 0.5: 精确中点
      final mid = computeDayColumnGeometry(
        index: 4,
        focus: 4.0,
        zoom: 0.5,
        totalWidth: w,
      );
      expect(mid.left, closeTo((4 * w / 7 + 0.0) * 0.5, 1e-6));
      expect(mid.width, closeTo((w / 7 + w) * 0.5, 1e-6));
    });

    test('连续天数 day -> focusOf(w) 与 page（含周日跨下周一与首尾橡皮筋）', () {
      // 第 1 周周日 day = 6.0 -> page = 0, focusOf(0) = 6
      expect(computeContinuousDayPage(day: 6.0, totalWeeks: 18), 0.0);
      expect(
        computeFocusForPage(day: 6.0, pageIndex: 0, totalWeeks: 18),
        6.0,
      );

      // 跨周中途 day = 6.5 -> page = 0.5, 第 0 页停在周日(6), 第 1 页停在周一(0)
      expect(
        computeContinuousDayPage(day: 6.5, totalWeeks: 18),
        closeTo(0.5, 1e-6),
      );
      expect(
        computeFocusForPage(day: 6.5, pageIndex: 0, totalWeeks: 18),
        6.0,
      );
      expect(
        computeFocusForPage(day: 6.5, pageIndex: 1, totalWeeks: 18),
        0.0,
      );

      // 进入第 2 周周一 day = 7.0 -> page = 1.0, focusOf(1) = 0
      expect(computeContinuousDayPage(day: 7.0, totalWeeks: 18), 1.0);
      expect(
        computeFocusForPage(day: 7.0, pageIndex: 1, totalWeeks: 18),
        0.0,
      );

      // 首周周一橡皮筋（day < 0）
      final rubberStart = applyDayRubberBand(rawDay: -1.0, totalWeeks: 18);
      expect(rubberStart, lessThan(0.0));
      expect(rubberStart, greaterThan(-0.45));
      expect(computeContinuousDayPage(day: rubberStart, totalWeeks: 18), 0.0);
      expect(
        computeFocusForPage(day: rubberStart, pageIndex: 0, totalWeeks: 18),
        closeTo(rubberStart, 1e-6),
      );

      // 末周周日橡皮筋（day > maxDay）
      final maxDay = maxContinuousDayIndex(18).toDouble();
      final rubberEnd = applyDayRubberBand(
        rawDay: maxDay + 1.0,
        totalWeeks: 18,
      );
      expect(rubberEnd, greaterThan(maxDay));
      expect(rubberEnd, lessThan(maxDay + 0.45));
      expect(computeContinuousDayPage(day: rubberEnd, totalWeeks: 18), 17.0);
      expect(
        computeFocusForPage(day: rubberEnd, pageIndex: 17, totalWeeks: 18),
        greaterThan(6.0),
      );
    });

    test('computeProjectedTargetDay 正确投影慢拖回弹、甩动翻天与首尾边界', () {
      expect(
        computeProjectedTargetDay(
          currentDay: 14.3,
          velocityDaysPerSec: 0.0,
          totalWeeks: 18,
        ),
        14,
      );
      expect(
        computeProjectedTargetDay(
          currentDay: 14.2,
          velocityDaysPerSec: 2.0,
          totalWeeks: 18,
        ),
        15,
      );
      expect(
        computeProjectedTargetDay(
          currentDay: -0.2,
          velocityDaysPerSec: -1.5,
          totalWeeks: 18,
        ),
        0,
      );
      expect(
        computeProjectedTargetDay(
          currentDay: 125.2,
          velocityDaysPerSec: 2.0,
          totalWeeks: 18,
        ),
        125,
      );
    });

    test('卡片缩放纯函数：圆角 6->18、窄版 0->0.35 淡出、宽版 0.45->0.85 淡入且仅邻近列构建',
        () {
      expect(computeCardBorderRadius(0.0), 6.0);
      expect(computeNarrowCardOpacity(0.0), 1.0);
      expect(computeWideCardOpacity(0.0), 0.0);
      expect(shouldMountNarrowCard(0.0), isTrue);
      expect(
        shouldMountWideCard(zoom: 0.0, columnIndex: 4, focus: 4.0),
        isFalse,
      );

      expect(computeNarrowCardOpacity(0.175), closeTo(0.5, 0.01));
      expect(computeWideCardOpacity(0.175), 0.0);

      expect(computeNarrowCardOpacity(0.40), 0.0);
      expect(computeWideCardOpacity(0.40), 0.0);
      expect(shouldMountNarrowCard(0.40), isFalse);

      expect(computeWideCardOpacity(0.65), closeTo(0.5, 0.01));
      expect(
        shouldMountWideCard(zoom: 0.65, columnIndex: 4, focus: 4.0),
        isTrue,
      );

      expect(computeCardBorderRadius(1.0), 18.0);
      // |2 - 4| = 2 >= 1.5 -> 不挂载宽版；|3 - 4| = 1 < 1.5 -> 挂载宽版
      expect(
        shouldMountWideCard(zoom: 1.0, columnIndex: 2, focus: 4.0),
        isFalse,
      );
      expect(
        shouldMountWideCard(zoom: 1.0, columnIndex: 3, focus: 4.0),
        isTrue,
      );
    });

    test('宽版卡片格式化、降饱和颜色与时间滚轴上三分之一偏移', () {
      const times = {
        1: SectionTime('08:00', 45),
        2: SectionTime('08:55', 45),
      };
      const explicitCourse = Course(
        id: 'c1',
        semesterId: 's',
        name: '高数',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1],
        startTime: '08:15',
        endTime: '09:30',
        useExplicitTimes: true,
        location: 'D1318',
        teacher: '张老师',
      );
      expect(
        formatWideCardScheduleLine(explicitCourse, times),
        '08:15–09:30 · 第1-2节',
      );
      expect(formatWideCardMetaLine(explicitCourse), 'D1318 · 张老师');

      const fallbackCourse = Course(
        id: 'c2',
        semesterId: 's',
        name: '英语',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1],
        location: 'A201',
      );
      expect(
        formatWideCardScheduleLine(fallbackCourse, times),
        '08:00–09:40 · 第1-2节',
      );
      expect(formatWideCardMetaLine(fallbackCourse), 'A201');

      const noTimeCourse = Course(
        id: 'c3',
        semesterId: 's',
        name: '实验',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1],
        teacher: '李老师',
      );
      expect(formatWideCardScheduleLine(noTimeCourse, const {}), '第1-2节');
      expect(formatWideCardMetaLine(noTimeCourse), '李老师');
      expect(
        formatWideCardMetaLine(
          const Course(
            id: 'c4',
            semesterId: 's',
            name: '自习',
            dayOfWeek: 1,
            startSection: 1,
            endSection: 2,
            weeks: [1],
          ),
        ),
        '',
      );

      const base = Color(0xFF3568D4);
      final muted = desaturateCourseColor(base, Brightness.light);
      expect(
        HSLColor.fromColor(muted).saturation,
        lessThan(HSLColor.fromColor(base).saturation * 0.5),
      );

      expect(
        computeScrollOffsetForTime(
          timeOffsetY: 400,
          viewportHeight: 600,
          maxScrollExtent: 500,
        ),
        closeTo(200.0, 0.01),
      );
      expect(
        computeScrollOffsetForTime(
          timeOffsetY: 50,
          viewportHeight: 600,
          maxScrollExtent: 500,
        ),
        0.0,
      );
    });
  });

  group('整周放大到单日集成测试', () {
    late db.AppDatabase database;
    final haptics = <String>[];
    // 固定 2026-09-23（周三）10:20，开学日 2026-09-07（周一）-> 今天是第 3 周周三！
    final fixedNow = DateTime(2026, 9, 23, 10, 20);
    final semesterStart = DateTime(2026, 9, 7);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      database = db.AppDatabase(NativeDatabase.memory());
      haptics.clear();
      AppHaptics.resetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, (call) async {
        haptics.add((call.arguments as Map)['type'] as String);
        return true;
      });
    });

    tearDown(() async {
      AppHaptics.resetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, null);
      await database.close();
    });

    Future<ProviderContainer> pumpSchedule(
      WidgetTester tester, {
      required List<Course> courses,
      List<FullWeekCourse> fullWeekCourses = const [],
      DateTime? now,
      DateTime? startDate,
      int totalWeeks = 18,
      ValueNotifier<double>? indicatorProgress,
      bool disableAnimations = false,
      Size surfaceSize = const Size(360, 720),
    }) async {
      AppHaptics.clock = tester.binding.clock.now;
      await tester.binding.setSurfaceSize(surfaceSize);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = SemesterRepository(database);
      await tester.runAsync(() async {
        await repo.upsert(
          Semester(
            id: 'sem',
            name: '测试学期',
            startDate: startDate ?? semesterStart,
            totalWeeks: totalWeeks,
          ),
        );
        await repo.setActive('sem');
      });

      final effectiveNow = now ?? fixedNow;
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          selectedWeekProvider.overrideWith(
            (ref) => SelectedWeekNotifier(ref, now: () => effectiveNow),
          ),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(courses),
          ),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(fullWeekCourses),
          ),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => ScheduleScreen(
              now: () => effectiveNow,
              dockIndicatorProgress: indicatorProgress,
            ),
          ),
          GoRoute(
            path: '/course/edit',
            builder: (_, __) => const Scaffold(body: Text('编辑页')),
          ),
        ],
      );
      addTearDown(router.dispose);

      Widget app = UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      );
      if (disableAnimations) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      }

      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('宽版卡片内容、今天三态标签（已结束降饱和）、默认隐藏当前时刻线、点击长成详情与长按浮起菜单',
        (tester) async {
      // 固定时刻 10:20（第 3 节 10:00-10:45 进行中）：
      // c_done: 第 1-2 节 (08:00-09:40) 已结束
      // c_now:  第 3-4 节 (10:00-11:40) 进行中
      // c_next: 第 5-6 节 (14:00-15:40) 未开始（仅教室）
      // c_other: 周四（非今天）不应显示状态标签
      const courses = [
        Course(
          id: 'c_done',
          semesterId: 'sem',
          name: '高等数学',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
          location: 'D1318',
          teacher: '王老师',
          colorValue: 0xFF5B8DEF,
        ),
        Course(
          id: 'c_now',
          semesterId: 'sem',
          name: '计算机网络',
          dayOfWeek: 3,
          startSection: 3,
          endSection: 4,
          weeks: [3],
          startTime: '10:05',
          endTime: '11:35',
          useExplicitTimes: true,
          location: 'DS3304',
          teacher: '唐老师',
          colorValue: 0xFF1F9D76,
        ),
        Course(
          id: 'c_next',
          semesterId: 'sem',
          name: '大学物理',
          dayOfWeek: 3,
          startSection: 5,
          endSection: 6,
          weeks: [3],
          location: 'B201',
          colorValue: 0xFFD97706,
        ),
        Course(
          id: 'c_other',
          semesterId: 'sem',
          name: '软件工程',
          dayOfWeek: 4,
          startSection: 1,
          endSection: 2,
          weeks: [3],
          teacher: '李老师',
        ),
      ];
      await pumpSchedule(tester, courses: courses);

      // 点底栏「今日」进入今天单日视图。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();

      // 标题过渡为「今天」，副标题变为「9月23日 · 第 3 周」。
      expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('9月23日 · 第 3 周'), findsOneWidget);

      // 宽版内容验证：显式钟点、回退节次表、教室·教师、单项无孤立 ·。
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('course-wide-c_done')),
          matching: find.text('08:00–09:40 · 第1-2节'),
        ),
        findsOneWidget,
      );
      expect(find.text('D1318 · 王老师'), findsOneWidget);
      expect(find.text('10:05–11:35 · 第3-4节'), findsOneWidget);
      expect(find.text('DS3304 · 唐老师'), findsOneWidget);
      expect(find.text('14:00–15:40 · 第5-6节'), findsOneWidget);
      expect(find.text('B201'), findsOneWidget);
      expect(find.textContaining('B201 ·'), findsNothing);

      // 今天三态标签完整存在。
      expect(find.byKey(const ValueKey('course-status-c_done')), findsOneWidget);
      expect(find.text('已结束'), findsOneWidget);
      expect(find.byKey(const ValueKey('course-status-c_now')), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);
      expect(find.byKey(const ValueKey('course-status-c_next')), findsOneWidget);
      expect(find.text('未开始'), findsOneWidget);
      // 非今天列（周四）不显示状态标签。
      expect(find.byKey(const ValueKey('course-status-c_other')), findsNothing);

      // 默认关闭当前时刻细线，单日视图不渲染细线和时刻标签。
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);
      expect(find.text('10:20'), findsNothing);

      // 点击宽卡片照常长成课程详情。
      await tester.tap(find.byKey(const ValueKey('course-wide-c_now')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsOneWidget);
      expect(find.text('周三 第3-4节 (10:05-11:35)'), findsOneWidget);
      Navigator.of(
        tester.element(find.byKey(const Key('course-detail-card'))),
      ).pop();
      await tester.pumpAndSettle();

      // 长按宽卡片 280 ms 触发 grab 并弹出胶囊菜单。
      haptics.clear();
      await tester.longPress(find.byKey(const ValueKey('course-wide-c_done')));
      await tester.pumpAndSettle();
      expect(haptics, ['grab']);
      expect(find.text('编辑课程'), findsOneWidget);
      expect(find.text('复制课程'), findsOneWidget);
      expect(find.text('删除课程'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('进入今天时把当前时刻自动滚到可视区上三分之一处', (tester) async {
      // 19:20 落在第 9 节（19:00-19:45），y 约在 470 dp，矮屏视口会向下自动滚动。
      final evening = DateTime(2026, 9, 23, 19, 20);
      const courses = [
        Course(
          id: 'c_eve',
          semesterId: 'sem',
          name: '夜课选修',
          dayOfWeek: 3,
          startSection: 9,
          endSection: 10,
          weeks: [3],
        ),
      ];
      await pumpSchedule(
        tester,
        courses: courses,
        now: evening,
        surfaceSize: const Size(360, 520),
      );

      final scrollFinder = find.byKey(const Key('week-view-vertical-scroll'));
      final scrollable = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      expect(tester.state<ScrollableState>(scrollable).position.pixels, 0.0);

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();

      final pos = tester.state<ScrollableState>(scrollable).position;
      expect(pos.pixels, greaterThan(150.0));
      // 默认关闭当前时刻线时，自动滚动照常工作且不渲染当前时刻细线与时刻标签。
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);
      expect(find.text('19:20'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('空日显示「今天没有课」与「这天没有课」，整周课在单日态继续保留可见并可点开详情',
        (tester) async {
      const fullWeek = [
        FullWeekCourse(
          id: 'fw1',
          semesterId: 'sem',
          name: '操作系统课程设计',
          weeks: [3],
        ),
      ];
      await pumpSchedule(
        tester,
        courses: const [],
        fullWeekCourses: fullWeek,
      );

      // 点「今日」进入没有普通课但有整周课的今天：居中显示「今天没有课」，全天行保留可点击。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      expect(find.text('今天没有课'), findsOneWidget);
      expect(find.byKey(const Key('week-view-all-day-row')), findsOneWidget);
      expect(find.text('操作系统课程设计 · 整周'), findsOneWidget);

      // 点整周课色条长成详情。
      await tester.tap(find.text('操作系统课程设计 · 整周'));
      await tester.pumpAndSettle();
      expect(find.text('整周，教务系统没有给出具体星期和节次'), findsOneWidget);
      Navigator.of(
        tester.element(find.byKey(const Key('course-detail-card'))),
      ).pop();
      await tester.pumpAndSettle();

      // 点星期条切到周五（非今天无课）：聚焦列（index=4）显示「这天没有课」。
      await tester.tap(find.byKey(const ValueKey('week-day-header-5')));
      await tester.pumpAndSettle();
      expect(find.text('周五'), findsWidgets);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('empty-day-hint-4')),
          matching: find.text('这天没有课'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('非当前周（第 17 周）点「今日」先跳相邻页再滑入当前周今天，中间页不构建且零 tick',
        (tester) async {
      const courses = [
        Course(
          id: 'c3',
          semesterId: 'sem',
          name: '周三主课',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
        ),
      ];
      final container = await pumpSchedule(tester, courses: courses);
      container.read(selectedWeekProvider.notifier).goTo(17, totalWeeks: 18);
      await tester.pumpAndSettle();
      expect(find.text('第 17 周'), findsOneWidget);

      final builtWeeks = <int>{};
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is WeekView) {
          builtWeeks.add((element.widget as WeekView).selectedWeek);
        }
        prevHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      haptics.clear();
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();

      expect(find.text('今天'), findsOneWidget);
      expect(find.text('9月23日 · 第 3 周'), findsOneWidget);
      expect(find.byKey(const ValueKey('course-wide-c3')), findsOneWidget);
      expect(haptics, ['press']); // 只有点击底栏的 press，零 tick！
      for (var w = 6; w <= 15; w++) {
        expect(builtWeeks, isNot(contains(w)), reason: '第 $w 周不应在跳入今天时构建');
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('单日左右拖动跨周（周日 -> 下周一）保持纵向滚动偏移不跳动，手指翻天恰好 1 次 tick，且首尾橡皮筋回弹',
        (tester) async {
      const courses = [
        Course(
          id: 'sun3',
          semesterId: 'sem',
          name: '周日课程',
          dayOfWeek: 7,
          startSection: 5,
          endSection: 6,
          weeks: [3],
        ),
        Course(
          id: 'mon4',
          semesterId: 'sem',
          name: '下周一课程',
          dayOfWeek: 1,
          startSection: 5,
          endSection: 6,
          weeks: [4],
        ),
      ];
      final container = await pumpSchedule(
        tester,
        courses: courses,
        surfaceSize: const Size(360, 500),
      );

      // 点星期条放大第 3 周周日。
      await tester.tap(find.byKey(const ValueKey('week-day-header-7')));
      await tester.pumpAndSettle();
      expect(find.text('9月27日 · 第 3 周'), findsOneWidget);

      // 向下滚动 140 dp。
      final scrollFinder = find.byKey(const Key('week-view-vertical-scroll'));
      await tester.drag(scrollFinder, const Offset(0, -140));
      await tester.pumpAndSettle();
      final scrollableBefore = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      final offsetBefore =
          tester.state<ScrollableState>(scrollableBefore).position.pixels;
      expect(offsetBefore, greaterThan(100.0));

      // 单日向左拖动跨周滑进第 4 周周一：恰好 1 次 tick，纵向滚动偏移保持一致不跳动！
      haptics.clear();
      await tester.fling(find.byType(PageView), const Offset(-260, 0), 1200);
      await tester.pumpAndSettle();

      expect(find.text('9月28日 · 第 4 周'), findsOneWidget);
      expect(find.byKey(const ValueKey('course-wide-mon4')), findsOneWidget);
      expect(haptics.where((h) => h == 'tick').length, 1);

      final scrollableAfter = find.descendant(
        of: find.byKey(const Key('week-view-vertical-scroll')),
        matching: find.byType(Scrollable),
      );
      final offsetAfter =
          tester.state<ScrollableState>(scrollableAfter).position.pixels;
      expect(offsetAfter, closeTo(offsetBefore, 1.0));

      // 底栏在单日态查看第 4 周周一时：右侧显示「周一」，左侧仍显示「课表」而非「回本周」。
      expect(find.text('课表'), findsOneWidget);
      expect(find.text('回本周'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const Key('schedule-dock-today')),
          matching: find.text('周一'),
        ),
        findsOneWidget,
      );

      // 点击「课表」缩回第 4 周；缩回停稳后因第 4 周 != 第 3 周，「课表」原位滚变为「回本周」。
      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pumpAndSettle();
      expect(find.text('第 4 周'), findsOneWidget);
      expect(find.text('回本周'), findsOneWidget);

      // 切到第 1 周并放大周一，向右拖触发首周周一橡皮筋阻力后弹回第 1 周周一。
      container.read(selectedWeekProvider.notifier).goTo(1, totalWeeks: 18);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('week-day-header-1')));
      await tester.pumpAndSettle();
      expect(find.text('9月7日 · 第 1 周'), findsOneWidget);

      final gesture = await tester.startGesture(const Offset(100, 300));
      await gesture.moveBy(const Offset(24, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(180, 0));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('9月7日 · 第 1 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('单日态查看非今天时点底栏「周X」平滑回到今天（零 tick）', (tester) async {
      const courses = [
        Course(
          id: 'wed',
          semesterId: 'sem',
          name: '周三课',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
        ),
      ];
      await pumpSchedule(tester, courses: courses);

      // 点星期条放大周一。
      await tester.tap(find.byKey(const ValueKey('week-day-header-1')));
      await tester.pumpAndSettle();
      expect(find.text('9月21日 · 第 3 周'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('schedule-dock-today')),
          matching: find.text('周一'),
        ),
        findsOneWidget,
      );

      // 点底栏「周一」回到今天（周三），仅触发 press，零 tick。
      haptics.clear();
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('9月23日 · 第 3 周'), findsOneWidget);
      expect(haptics, ['press']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('无当前周（未开学/已结束）拖底栏指示器也不进单日并弹出 SnackBar 提示',
        (tester) async {
      final progress = ValueNotifier<double>(0.0);
      addTearDown(progress.dispose);
      await pumpSchedule(
        tester,
        courses: const [],
        startDate: fixedNow.add(const Duration(days: 20)),
        indicatorProgress: progress,
      );

      final dockCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      await tester.dragFrom(dockCenter, const Offset(80, 0));
      await tester.pumpAndSettle();

      expect(progress.value, closeTo(0.0, 0.01));
      expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      expect(
        find.descendant(of: find.byType(SnackBar), matching: find.text('尚未开学')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('缩放中途打断反向无跳变；返回键先关菜单、再关单日，且标题零位移无返回箭头',
        (tester) async {
      final progress = ValueNotifier<double>(0.0);
      addTearDown(progress.dispose);
      const courses = [
        Course(
          id: 'c_wed',
          semesterId: 'sem',
          name: '离散数学',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
        ),
      ];
      await pumpSchedule(
        tester,
        courses: courses,
        indicatorProgress: progress,
      );

      final titleTopLeftBefore =
          tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));

      // 点「今日」开始放大，在约 80 ms 中途打断并点「课表」缩回，验证进度平滑反向无瞬跳。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 64));
      final midZoom = progress.value;
      expect(midZoom, inExclusiveRange(0.1, 0.95));

      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pump(const Duration(milliseconds: 16));
      // 反向首帧与打断时刻连续衔接，无瞬间归零跳变。
      expect((progress.value - midZoom).abs(), lessThan(0.25));
      await tester.pumpAndSettle();
      expect(progress.value, closeTo(0.0, 0.01));

      // 重新进入单日态并长按宽卡片打开胶囊菜单 -> 按返回键先关菜单（留在单日态），再按返回键退出单日态！
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const ValueKey('course-wide-c_wed')));
      await tester.pumpAndSettle();
      expect(find.text('编辑课程'), findsOneWidget);

      // 第一次返回：只关胶囊菜单，仍停在单日态。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('编辑课程'), findsNothing);
      expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
        titleTopLeftBefore,
      );

      // 第二次返回：退出单日态回到第 3 周，标题零位移、无返回箭头。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      expect(find.text('第 3 周'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
        titleTopLeftBefore,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '性能红线：30 门课缩放与切天全程 CourseCard 与 WeekView 重建次数为 0，仅邻近列构建宽版，WeekView 零 LayoutBuilder',
        (tester) async {
      // 构造 30 门分布在周一到周日的课程（第 3 周）。
      final courses = <Course>[];
      var id = 0;
      for (var day = 1; day <= 7; day++) {
        final countForDay = day <= 2 ? 5 : 4;
        for (var slot = 0; slot < countForDay; slot++) {
          id++;
          final start = slot * 2 + 1;
          courses.add(
            Course(
              id: 'c$id',
              semesterId: 'sem',
              name: '课程$id',
              dayOfWeek: day,
              startSection: start,
              endSection: start + 1,
              weeks: const [3],
              location: '教$day-$slot',
              teacher: '师$id',
            ),
          );
        }
      }
      expect(courses.length, 30);

      await pumpSchedule(tester, courses: courses);

      // 红线检查：WeekView 内部绝不含 LayoutBuilder，也不被 Opacity 包裹。
      expect(
        find.descendant(
          of: find.byType(WeekView),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );
      expect(
        find.ancestor(
          of: find.byType(WeekView),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );

      // 统计整个缩放（整周 -> 今天周三）与单日切天（周三 -> 周四）过程中的 Widget 重建次数。
      var weekViewRebuilds = 0;
      var courseCardRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is WeekView) weekViewRebuilds++;
        if (element.widget is CourseCard) courseCardRebuilds++;
        prevHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // 1. 放大到今天（周三，columnIndex = 2）
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();

      expect(weekViewRebuilds, 0, reason: '缩放全程不得重建 WeekView');
      expect(courseCardRebuilds, 0, reason: '缩放全程不得逐帧重建 30 张 CourseCard');

      // 仅 |index - 2| < 1.5 的列（周二 index=1、周三 index=2、周四 index=3）构建宽版；
      // 远端列（周一 index=0、周五 index=4、周六 index=5、周日 index=6）绝不构建宽版！
      expect(
        find.byKey(const ValueKey('course-wide-c1'), skipOffstage: false),
        findsNothing,
      ); // 周一（index=0）
      expect(
        find.byKey(const ValueKey('course-wide-c11'), skipOffstage: false),
        findsOneWidget,
      ); // 周三（index=2）
      expect(
        find.byKey(const ValueKey('course-wide-c30'), skipOffstage: false),
        findsNothing,
      ); // 周日（index=6）

      // 2. 单日态手势向左拖切到周四（index = 3）
      await tester.fling(find.byType(PageView), const Offset(-240, 0), 1200);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();

      expect(weekViewRebuilds, 0, reason: '单日切天全程不得重建 WeekView');
      expect(courseCardRebuilds, 0, reason: '单日切天全程不得重建 30 张 CourseCard');
      expect(tester.takeException(), isNull);
    });

    testWidgets('系统开启移除动画（reduceMotion）时直接落到终值且静止零活动 Ticker',
        (tester) async {
      final progress = ValueNotifier<double>(0.0);
      addTearDown(progress.dispose);
      const courses = [
        Course(
          id: 'c1',
          semesterId: 'sem',
          name: '线性代数',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
        ),
      ];
      await pumpSchedule(
        tester,
        courses: courses,
        indicatorProgress: progress,
        disableAnimations: true,
      );

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pump();
      expect(progress.value, 1.0);
      expect(find.text('今天'), findsOneWidget);

      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pump();
      expect(progress.value, 0.0);
      expect(find.text('第 3 周'), findsOneWidget);
      // 验证静止后零活动 Ticker（若残留活动 Ticker，pumpAndSettle 会直接超时失败）。
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归 S-1：同周切换当前学期后放大单日，宽版课程卡片文字与状态正常显示',
        (tester) async {
      AppHaptics.clock = tester.binding.clock.now;
      await tester.binding.setSurfaceSize(const Size(360, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final semRepo = SemesterRepository(database);
      final courseRepo = CourseRepository(database);
      final sem1 = Semester(
        id: 'sem1',
        name: '旧学期',
        startDate: semesterStart,
        totalWeeks: 18,
      );
      final sem2 = Semester(
        id: 'sem2',
        name: '新学期',
        startDate: semesterStart,
        totalWeeks: 18,
      );
      await tester.runAsync(() async {
        await semRepo.upsert(sem1);
        await semRepo.upsert(sem2);
        await semRepo.setActive('sem1');
        await courseRepo.upsert(
          const Course(
            id: 'c_sem1',
            semesterId: 'sem1',
            name: '旧学期高数',
            dayOfWeek: 3,
            startSection: 3,
            endSection: 4,
            weeks: [3],
            location: 'A101',
          ),
        );
        await courseRepo.upsert(
          const Course(
            id: 'c_sem2',
            semesterId: 'sem2',
            name: '新学期物理',
            dayOfWeek: 3,
            startSection: 3,
            endSection: 4,
            weeks: [3],
            location: 'B202',
            teacher: '赵老师',
          ),
        );
      });

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          selectedWeekProvider.overrideWith(
            (ref) => SelectedWeekNotifier(ref, now: () => fixedNow),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() async {
        container.listen(activeSemesterProvider, (_, __) {});
        await container.read(activeSemesterProvider.future);
        container.listen(scheduleCoursesProvider, (_, __) {});
        await container.read(scheduleCoursesProvider.future);
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: ScheduleScreen(now: () => fixedNow)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('第 3 周'), findsOneWidget);
      expect(find.textContaining('旧学期高数'), findsOneWidget);

      // 切换到新学期（与旧学期同处第 3 周 / 同页索引 pageIndex = 2）。
      await tester.runAsync(() async {
        await container
            .read(semesterRepositoryProvider)
            .upsert(sem2, activate: true);
        await waitForAsyncData(
          container,
          activeSemesterProvider,
          (s) => s?.id == sem2.id,
        );
        await waitForAsyncData(
          container,
          scheduleCoursesProvider,
          (list) => list.any((c) => c.id == 'c_sem2'),
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('第 3 周'), findsOneWidget);
      expect(find.textContaining('新学期物理'), findsOneWidget);

      // 放大今天单日视图：宽版通知器引用计数未因旧 WeekView.dispose 被提前销毁。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('course-wide-c_sem2')), findsOneWidget);
      expect(find.text('新学期物理'), findsWidgets);
      expect(find.text('B202 · 赵老师'), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归 S-2：单日态查看第 16 周时将学期总周数缩短为 8 不崩溃且安全夹紧',
        (tester) async {
      final container = await pumpSchedule(
        tester,
        courses: const [],
        totalWeeks: 18,
      );
      container.read(selectedWeekProvider.notifier).goTo(16, totalWeeks: 18);
      await tester.pumpAndSettle();
      expect(find.text('第 16 周'), findsOneWidget);

      // 进入第 16 周周三单日态。
      await tester.tap(find.byKey(const ValueKey('week-day-header-3')));
      await tester.pumpAndSettle();
      expect(find.textContaining('第 16 周'), findsOneWidget);

      // 在单日态期间经生产路径将当前学期总周数缩短为 8 周。
      await tester.runAsync(() async {
        await container.read(semesterRepositoryProvider).upsert(
              Semester(
                id: 'sem',
                name: '测试学期',
                startDate: semesterStart,
                totalWeeks: 8,
              ),
            );
      });
      for (var i = 0;
          i < 40 &&
              container.read(activeSemesterProvider).valueOrNull?.totalWeeks !=
                  8;
          i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump();
      }
      await tester.pump();
      await tester.pumpAndSettle();

      // 绝不抛出构建期修改 Provider/PopEntry 异常，页码安全夹紧在 8 周以内。
      expect(tester.takeException(), isNull);
      final page =
          tester.widget<PageView>(find.byType(PageView)).controller!.page!;
      expect(page, lessThanOrEqualTo(7.01));
      expect(find.textContaining('第 16 周'), findsNothing);
    });

    testWidgets('回归 S-3：未开学向右高速甩动底栏 zoom 恒 <= 0.005 且弹提示；整周态向左高速甩动不误触发 isZoomed',
        (tester) async {
      // 1. 未开学向右高速甩动底栏：逐帧 zoom 绝不冲高，松手弹出「尚未开学」。
      final blockedProgress = ValueNotifier<double>(0.0);
      addTearDown(blockedProgress.dispose);
      await pumpSchedule(
        tester,
        courses: const [],
        startDate: fixedNow.add(const Duration(days: 20)),
        indicatorProgress: blockedProgress,
      );

      await tester.fling(
        find.byKey(const Key('schedule-dock-schedule')),
        const Offset(140, 0),
        1800,
      );
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          blockedProgress.value,
          lessThanOrEqualTo(0.005),
          reason: '未开学向右甩动第 $i 帧 zoom 不得冲高进入单日态',
        );
        expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(SnackBar), matching: find.text('尚未开学')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // 2. 正常整周态向左高速甩动底栏（纯负侧挤压回弹）：绝不正向过冲误翻 isZoomed 锁死 PageView。
      final normalProgress = ValueNotifier<double>(0.0);
      addTearDown(normalProgress.dispose);
      await pumpSchedule(
        tester,
        courses: const [],
        indicatorProgress: normalProgress,
      );
      await tester.fling(
        find.byKey(const Key('schedule-dock-schedule')),
        const Offset(-80, 0),
        2000,
      );
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          normalProgress.value,
          lessThanOrEqualTo(0.005),
          reason: '整周态向左挤压回弹第 $i 帧不得正向过冲进入单日态',
        );
        expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
        final pageView = tester.widget<PageView>(find.byType(PageView));
        expect(
          pageView.physics,
          isNot(isA<NeverScrollableScrollPhysics>()),
          reason: '整周态向左挤压回弹不得误锁 PageView',
        );
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归 S-4 & 规格 #1：非当前周（第 17 周）晚间点「今日」自动滚到可视区上三分之一处',
        (tester) async {
      final evening = DateTime(2026, 9, 23, 19, 20);
      const courses = [
        Course(
          id: 'c_eve',
          semesterId: 'sem',
          name: '晚间专业选修',
          dayOfWeek: 3,
          startSection: 9,
          endSection: 10,
          weeks: [3],
        ),
      ];
      final container = await pumpSchedule(
        tester,
        courses: courses,
        now: evening,
        surfaceSize: const Size(360, 520),
      );
      container.read(selectedWeekProvider.notifier).goTo(17, totalWeeks: 18);
      await tester.pumpAndSettle();
      expect(find.text('第 17 周'), findsOneWidget);

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();

      expect(find.text('今天'), findsOneWidget);
      expect(find.text('9月23日 · 第 3 周'), findsOneWidget);
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.text('19:20'), findsNothing);

      final scrollFinder = find.byKey(const Key('week-view-vertical-scroll'));
      final scrollable = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(150.0),
        reason: '从非当前周晚间点今日必须成功把当前时刻滚到可视区上三分之一处',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归规格 #2：跨周点「今日」中途打断与单日跨周甩动中途按返回，PageView 精确落到整数页且打断首帧零大跳变',
        (tester) async {
      const courses = [
        Course(
          id: 'c_w4_mon',
          semesterId: 'sem',
          name: '第四周周一课',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: [4],
        ),
        Course(
          id: 'c_w3_wed',
          semesterId: 'sem',
          name: '第三周周三课',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
        ),
      ];
      final container = await pumpSchedule(tester, courses: courses);
      container.read(selectedWeekProvider.notifier).goTo(17, totalWeeks: 18);
      await tester.pumpAndSettle();

      // 1. 从第 17 周点「今日」（先跳相邻第 4 周再向左滑入第 3 周）：
      //    在跨周滑入过半前（48 ms，page > 2.5）点「课表」打断退出，验证打断前后相邻 1 帧
      //    可见卡片水平位置与宽度连续衔接（绝不因强改 _dayController 产生单帧大跳变）。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 32));
      final controller1 =
          tester.widget<PageView>(find.byType(PageView)).controller!;
      expect(controller1.page!, greaterThan(2.5));
      final w4CardFinder = find.byWidgetPredicate(
        (w) => w is CourseCard && w.course.id == 'c_w4_mon',
      );
      expect(w4CardFinder, findsOneWidget);
      final rectBeforeInterrupt = tester.getRect(w4CardFinder);

      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pump(const Duration(milliseconds: 16));
      final rectAfterInterrupt1Frame = tester.getRect(w4CardFinder);
      expect(
        (rectAfterInterrupt1Frame.left - rectBeforeInterrupt.left).abs(),
        lessThan(45.0),
        reason: '跨周滑入过半前被打断的相邻 1 帧内，卡片水平位置不得出现单帧大跳变',
      );
      expect(
        (rectAfterInterrupt1Frame.width - rectBeforeInterrupt.width).abs(),
        lessThan(45.0),
        reason: '跨周滑入过半前被打断的相邻 1 帧内，卡片宽度不得出现单帧大跳变',
      );

      await tester.pumpAndSettle();
      final settledPage1 = controller1.page!;
      expect(
        (settledPage1 - settledPage1.round()).abs(),
        lessThan(0.01),
        reason: '跨周点今日中途打断退出后 PageView 不得停在小数页',
      );
      expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      expect(find.text('第 ${settledPage1.round() + 1} 周'), findsOneWidget);

      // 2. 单日态第 3 周周日向左甩向第 4 周周一，跨周中途（48 ms）按返回键退出。
      container.read(selectedWeekProvider.notifier).goTo(3, totalWeeks: 18);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('week-day-header-7')));
      await tester.pumpAndSettle();
      expect(find.text('9月27日 · 第 3 周'), findsOneWidget);

      await tester.fling(find.byType(PageView), const Offset(-200, 0), 900);
      await tester.pump(const Duration(milliseconds: 48));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      final settledPage2 = controller1.page!;
      expect(
        (settledPage2 - settledPage2.round()).abs(),
        lessThan(0.01),
        reason: '单日跨周甩动中途按返回退出后 PageView 不得停在小数页',
      );
      expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      expect(find.text('第 ${settledPage2.round() + 1} 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归规格 #3：非当前周（第 17 周）点「今日」滑入放大中途，顶栏与底栏绝不闪现无关星期与日期',
        (tester) async {
      final progress = ValueNotifier<double>(0.0);
      addTearDown(progress.dispose);
      final container = await pumpSchedule(
        tester,
        courses: const [],
        indicatorProgress: progress,
      );
      container.read(selectedWeekProvider.notifier).goTo(17, totalWeeks: 18);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      var sampledMidFrame = false;
      for (var i = 0; i < 32; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final z = progress.value;
        if (z >= 0.50 && z <= 0.90) {
          sampledMidFrame = true;
        }
        final dayTitleFinder = find.byKey(const Key('schedule-day-title-text'));
        if (dayTitleFinder.evaluate().isNotEmpty) {
          expect(
            tester.widget<Text>(dayTitleFinder).data,
            '今天',
            reason: '第 $i 帧（zoom=$z）顶栏日标题不得闪现无关星期',
          );
        }
        expect(
          find.descendant(
            of: find.byKey(const Key('schedule-dock-today')),
            matching: find.text('今日'),
          ),
          findsOneWidget,
          reason: '第 $i 帧（zoom=$z）底栏右侧段不得闪现周五/周四等无关星期',
        );
      }
      await tester.pumpAndSettle();
      expect(sampledMidFrame, isTrue, reason: '必须覆盖 zoom ∈ [0.50, 0.90] 中间帧');
      expect(find.text('今天'), findsOneWidget);
      expect(find.text('9月23日 · 第 3 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归 S-6：晚间空日点「今日」自动滚动后，「今天没有课」依然在可视视口内',
        (tester) async {
      final evening = DateTime(2026, 9, 23, 19, 20);
      await pumpSchedule(
        tester,
        courses: const [],
        now: evening,
        surfaceSize: const Size(360, 520),
      );

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();

      final scrollFinder = find.byKey(const Key('week-view-vertical-scroll'));
      final scrollable = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(150.0),
      );

      final viewportRect = tester.getRect(scrollFinder);
      final promptRect = tester.getRect(find.text('今天没有课'));
      expect(promptRect.top, greaterThanOrEqualTo(viewportRect.top));
      expect(promptRect.bottom, lessThanOrEqualTo(viewportRect.bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归规格 #6：单日态点开课程详情后，连续两次返回严格逐层关闭（先关详情再退单日）且标题零位移',
        (tester) async {
      const courses = [
        Course(
          id: 'c_wed',
          semesterId: 'sem',
          name: '离散数学',
          dayOfWeek: 3,
          startSection: 1,
          endSection: 2,
          weeks: [3],
        ),
      ];
      await pumpSchedule(tester, courses: courses);
      final titlePosBefore =
          tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('course-wide-c_wed')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsOneWidget);

      // 第一次返回：仅关闭课程详情，留在单日视图。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
        titlePosBefore,
      );

      // 第二次返回：退出单日视图回到第 3 周，标题全程零位移。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      expect(find.text('第 3 周'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
        titlePosBefore,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('当前时刻细线按整周与单日视图独立开关显隐，且关闭时保留正在上课标记与紧凑星期条',
        (tester) async {
      const courses = [
        Course(
          id: 'c_now',
          semesterId: 'sem',
          name: '计算机网络',
          dayOfWeek: 3,
          startSection: 3,
          endSection: 4,
          weeks: [3],
          location: 'DS3304',
        ),
      ];
      final progress = ValueNotifier<double>(0.0);
      addTearDown(progress.dispose);
      final container = await pumpSchedule(
        tester,
        courses: courses,
        indicatorProgress: progress,
      );
      final notifier = container.read(appPreferencesProvider.notifier);

      // 1. 默认 (false, false)：整周与单日均不显示当前时刻细线，但正在上课标记与紧凑星期条完整保留。
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);
      expect(find.byKey(const ValueKey('course-ongoing-c_now')), findsOneWidget);

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);
      expect(find.byKey(const ValueKey('course-status-c_now')), findsOneWidget);
      expect(find.text('进行中'), findsOneWidget);
      // 单日星期条继续沿用原有 CustomPaint 紧凑指示条，未改放放大底色胶囊。
      final headerIndicator = find.byKey(
        const Key('week-view-day-header-indicator'),
      );
      expect(headerIndicator, findsOneWidget);
      expect(tester.widget<CustomPaint>(headerIndicator).painter, isNotNull);

      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pumpAndSettle();

      // 2. 仅开启课表页 (true, false)：整周显示，放大到单日平滑淡出并卸载。
      await notifier.setShowWeekCurrentTimeLine(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      var sampledWeekFadeOut = false;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (progress.value > 0.02 && progress.value < 0.34) {
          final fade = tester.widget<FadeTransition>(
            find.descendant(
              of: find.byKey(const Key('week-view-now-indicator')),
              matching: find.byType(FadeTransition),
            ),
          );
          expect(fade.opacity.value, inExclusiveRange(0.0, 1.0));
          sampledWeekFadeOut = true;
          break;
        }
      }
      expect(sampledWeekFadeOut, isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);

      // 3. 仅开启今日页 (false, true)：整周隐藏，放大到今日平滑淡入横贯细线与 10:20 时刻标签，切非今天隐藏。
      await notifier.setShowWeekCurrentTimeLine(false);
      await notifier.setShowDayCurrentTimeLine(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      var sampledDayFadeIn = false;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (progress.value > 0.46 && progress.value < 0.84) {
          final fade = tester.widget<FadeTransition>(
            find.descendant(
              of: find.byKey(const Key('week-view-now-indicator')),
              matching: find.byType(FadeTransition),
            ),
          );
          expect(fade.opacity.value, inExclusiveRange(0.0, 1.0));
          sampledDayFadeIn = true;
          break;
        }
      }
      expect(sampledDayFadeIn, isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      expect(find.byKey(const Key('week-view-now-time-label')), findsOneWidget);
      expect(find.text('10:20'), findsOneWidget);
      // 验证横贯全列的细线真实有宽度（避免在 Stack 宽松约束下坍缩为 0 宽）。
      final lineBoxes = find.descendant(
        of: find.byKey(const Key('week-view-now-indicator')),
        matching: find.byType(DecoratedBox),
      );
      final hasVisibleHorizontalLine = lineBoxes.evaluate().any((element) {
        final size = element.size ?? Size.zero;
        return size.width > 150.0 && size.height > 0.5 && size.height < 4.0;
      });
      expect(hasVisibleHorizontalLine, isTrue);

      // 切到本周周五（非今天且与周三距离 >= 2 列）：不显示当前时刻标签。
      await tester.tap(find.byKey(const ValueKey('week-day-header-5')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      // 缩回整周视图：再次完全隐藏。
      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      // 4. 两项同时开启 (true, true)：整周、缩放中途与今日单日均连续呈现。
      await notifier.setShowWeekCurrentTimeLine(true);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pump(const Duration(milliseconds: 64));
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      expect(find.byKey(const Key('week-view-now-time-label')), findsOneWidget);
      expect(find.text('10:20'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
