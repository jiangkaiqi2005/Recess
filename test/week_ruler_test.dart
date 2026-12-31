import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/domain/week_ruler_math.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('week_ruler_math 纯函数单测', () {
    test('computeWeekCourseCounts 统计普通课与整周课并对重复周次去重', () {
      const courses = [
        Course(
          id: 'c1',
          semesterId: 's',
          name: '高数',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: [1, 1, 2, 17],
        ),
        Course(
          id: 'c2',
          semesterId: 's',
          name: '线代',
          dayOfWeek: 2,
          startSection: 1,
          endSection: 2,
          weeks: [2, 3, 25], // 越界周忽略
        ),
      ];
      const fullWeeks = [
        FullWeekCourse(
          id: 'fw1',
          semesterId: 's',
          name: '实习',
          weeks: [17, 17],
        ),
      ];

      final counts = computeWeekCourseCounts(
        courses: courses,
        fullWeekCourses: fullWeeks,
        totalWeeks: 18,
      );
      expect(counts.length, 18);
      expect(counts[0], 1); // 第 1 周
      expect(counts[1], 2); // 第 2 周
      expect(counts[2], 1); // 第 3 周
      expect(counts[16], 2); // 第 17 周（1 普通 + 1 整周）
      expect(counts[17], 0);
    });

    test('computeRulerBarBaseHeight 满足 5 + 22 * (count/max)^1.6 且 0 课兜底为 5', () {
      expect(
        computeRulerBarBaseHeight(courseCount: 0, maxCourseCount: 0),
        5.0,
      );
      expect(
        computeRulerBarBaseHeight(courseCount: 0, maxCourseCount: 10),
        5.0,
      );
      expect(
        computeRulerBarBaseHeight(courseCount: 10, maxCourseCount: 10),
        closeTo(27.0, 1e-6),
      );
      expect(
        computeRulerBarBaseHeight(courseCount: 5, maxCourseCount: 10),
        closeTo(5.0 + 22.0 * math.pow(0.5, 1.6), 1e-6),
      );
    });

    test('computeRulerBarGeometry 鱼眼宽 5->7.5、高 +24*exp(-(dx/1.6)^2)，长学期末根亦长满',
        () {
      final peak = computeRulerBarGeometry(
        week: 10,
        totalWeeks: 20,
        originWeek: 10,
        courseCount: 10,
        maxCourseCount: 10,
        expandProgress: 1.0,
        focusWeek: 10.0,
        lensStrength: 1.0,
        rulerWidth: 328.0,
      );
      expect(peak.bump, closeTo(1.0, 1e-6));
      expect(peak.width, closeTo(7.5, 1e-6));
      expect(peak.height, closeTo(27.0 + 24.0, 1e-6));

      final neighbor = computeRulerBarGeometry(
        week: 12,
        totalWeeks: 20,
        originWeek: 10,
        courseCount: 10,
        maxCourseCount: 10,
        expandProgress: 1.0,
        focusWeek: 10.0,
        lensStrength: 1.0,
        rulerWidth: 328.0,
      );
      final expectedBump = math.exp(-math.pow(2.0 / 1.6, 2));
      expect(neighbor.bump, closeTo(expectedBump, 1e-6));
      expect(neighbor.width, closeTo(5.0 + 2.5 * expectedBump, 1e-6));
      expect(neighbor.height, closeTo(27.0 + 24.0 * expectedBump, 1e-6));

      // 极端 30 周且 originWeek = 1 时，expandProgress = 1.0 末根必须长满（grow == 1.0）。
      final farEnd = computeRulerBarGeometry(
        week: 30,
        totalWeeks: 30,
        originWeek: 1,
        courseCount: 5,
        maxCourseCount: 10,
        expandProgress: 1.0,
        focusWeek: 1.0,
        lensStrength: 0.0,
        rulerWidth: 328.0,
      );
      expect(farEnd.grow, closeTo(1.0, 1e-6));
      expect(farEnd.width, closeTo(5.0, 1e-6));
    });

    test('shouldShowRulerTickLabel 仅标 1/5/10/15/20 与当前周，且紧挨当前周刻度让位', () {
      // currentWeek = 16 -> 15 紧挨 16 让位不画；1/5/10/16/20 正常画。
      final shown = [
        for (var w = 1; w <= 20; w++)
          if (shouldShowRulerTickLabel(week: w, totalWeeks: 20, currentWeek: 16))
            w,
      ];
      expect(shown, [1, 5, 10, 16, 20]);

      // currentWeek = 2 -> 1 紧挨 2 让位不画。
      final shownNear1 = [
        for (var w = 1; w <= 18; w++)
          if (shouldShowRulerTickLabel(week: w, totalWeeks: 18, currentWeek: 2))
            w,
      ];
      expect(shownNear1, [2, 5, 10, 15]);

      // 无当前周：只标 1, 5, 10, 15, 20, 25。
      final shownNoCurrent = [
        for (var w = 1; w <= 25; w++)
          if (shouldShowRulerTickLabel(
            week: w,
            totalWeeks: 25,
            currentWeek: null,
          ))
            w,
      ];
      expect(shownNoCurrent, [1, 5, 10, 15, 20, 25]);
    });

    test('rulerWeekToX / rulerXToWeek 互逆映射与单周 totalWeeks == 1 不除零居中边界', () {
      // 单周居中不除零
      expect(rulerWeekToX(week: 1, totalWeeks: 1, width: 328), 164.0);
      expect(rulerXToWeek(dx: 50, totalWeeks: 1, width: 328), 1.0);
      expect(rulerXToWeek(dx: 300, totalWeeks: 1, width: 328), 1.0);

      // 20 周互逆精确
      for (var w = 1; w <= 20; w++) {
        final x = rulerWeekToX(week: w.toDouble(), totalWeeks: 20, width: 328);
        final back = rulerXToWeek(dx: x, totalWeeks: 20, width: 328);
        expect(back, closeTo(w.toDouble(), 1e-6));
      }

      // 上移 140 dp 取消阈值判定
      expect(
        shouldCancelRulerDrag(fingerGlobalY: 560, rulerTopGlobalY: 700),
        isFalse,
      );
      expect(
        shouldCancelRulerDrag(fingerGlobalY: 559, rulerTopGlobalY: 700),
        isTrue,
      );

      // 气泡日期范围格式化
      expect(formatWeekDateRange(DateTime(2026, 8, 31), 1), '8/31–9/6');
      expect(formatWeekDateRange(null, 1), isNull);
    });

    test('回归规格 #6：展开中间进度 expandProgress = 0.30 时竖条从查看周向两侧错峰依次长出', () {
      RulerBarGeometry barAt(int week) => computeRulerBarGeometry(
            week: week,
            totalWeeks: 20,
            originWeek: 10,
            courseCount: 6,
            maxCourseCount: 10,
            expandProgress: 0.30,
            focusWeek: 10.0,
            lensStrength: 0.0,
            rulerWidth: 328.0,
          );

      final origin = barAt(10);
      final plus1 = barAt(11);
      final plus4 = barAt(14);
      final plus9 = barAt(19);
      final minus1 = barAt(9);
      final minus4 = barAt(6);
      final minus9 = barAt(1);

      expect(origin.grow, greaterThan(0.5));
      expect(origin.grow, greaterThan(plus1.grow));
      expect(plus1.grow, greaterThan(plus4.grow));
      expect(plus4.grow, greaterThan(plus9.grow));
      expect(origin.grow, greaterThan(minus1.grow));
      expect(minus1.grow, greaterThan(minus4.grow));
      expect(minus4.grow, greaterThan(minus9.grow));
      expect(plus1.grow, closeTo(minus1.grow, 1e-6));
      expect(plus4.grow, closeTo(minus4.grow, 1e-6));
      expect(origin.height, greaterThan(plus4.height));
    });
  });

  group('周标尺交互与验收集成测试', () {
    late db.AppDatabase database;
    final haptics = <String>[];
    final semesterStart = DateTime(2026, 8, 31); // 周一
    // 第 17 周：2026-12-21..12-27，今天设在 2026-12-23（第 17 周周三）
    final fixedNow = DateTime(2026, 12, 23, 10, 0);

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
      int totalWeeks = 20,
      bool disableAnimations = false,
      ThemeData? theme,
      LiquidGlassCapability? capability,
      bool highContrast = false,
    }) async {
      AppHaptics.clock = tester.binding.clock.now;
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final repo = SemesterRepository(database);
      await tester.runAsync(() async {
        await repo.upsert(
          Semester(
            id: 'sem',
            name: '测试学期',
            startDate: semesterStart,
            totalWeeks: totalWeeks,
          ),
        );
        await repo.setActive('sem');
      });

      final courses = <Course>[
        for (var i = 1; i <= 3; i++)
          Course(
            id: 'c$i',
            semesterId: 'sem',
            name: '专业课$i',
            dayOfWeek: i,
            startSection: 1,
            endSection: 2,
            weeks: [for (var w = 1; w <= totalWeeks; w++) w],
          ),
      ];
      const fullWeeks = [
        FullWeekCourse(
          id: 'fw1',
          semesterId: 'sem',
          name: '课程设计',
          weeks: [17],
        ),
      ];

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          selectedWeekProvider.overrideWith(
            (ref) => SelectedWeekNotifier(ref, now: () => fixedNow),
          ),
          scheduleCoursesProvider.overrideWith((ref) => Stream.value(courses)),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(fullWeeks),
          ),
        ],
      );
      addTearDown(container.dispose);

      Widget materialApp = MaterialApp(
        theme: theme,
        home: ScheduleScreen(now: () => fixedNow),
      );
      if (capability != null) {
        materialApp = LiquidGlassCapabilityScope(
          capability: capability,
          child: materialApp,
        );
      }
      Widget app = UncontrolledProviderScope(
        container: container,
        child: materialApp,
      );
      if (disableAnimations || highContrast) {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            FakeAccessibilityFeatures(
          disableAnimations: disableAnimations,
          highContrast: highContrast,
        );
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
      } else {
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
      }
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      return container;
    }

    double globalXForWeek(WidgetTester tester, int week, int totalWeeks) {
      final rect = tester.getRect(find.byKey(const Key('week-ruler-bar')));
      return rect.left +
          rulerWeekToX(
            week: week.toDouble(),
            totalWeeks: totalWeeks,
            width: rect.width,
          );
    }

    testWidgets(
        '长按「课表」280 ms 触发 open 原地伸展（底栏占位高度不变），刚展开停在第 17 周不跳周，微移 <= 8 dp 不换周',
        (tester) async {
      await pumpSchedule(tester);
      expect(find.text('第 17 周'), findsOneWidget);

      final barHeightBefore =
          tester.getSize(find.byKey(const Key('schedule-bottom-bar'))).height;
      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      // 手指在左侧「课表」段（对应约第 5 周），查看周在右侧第 17 周。
      haptics.clear();

      final gesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      await tester.pumpAndSettle();

      expect(haptics, ['open']);
      // 占位高度严格保持不变；周标尺升级为 .regularRuler 液态玻璃且移除后方 92% 渐变遮罩，
      // 网格保持零 BackdropFilter，隐藏后的底栏同步暂停实时采样。
      expect(
        tester.getSize(find.byKey(const Key('schedule-bottom-bar'))).height,
        barHeightBefore,
      );
      expect(
        find.byKey(const ValueKey('week-ruler-gradient-slot')),
        findsNothing,
      );
      final barGlassFinder = find.descendant(
        of: find.byKey(const Key('week-ruler-bar')),
        matching: find.byType(LiquidGlassSurface),
      );
      expect(barGlassFinder, findsOneWidget);
      final barGlass = tester.widget<LiquidGlassSurface>(barGlassFinder);
      expect(barGlass.variant, LiquidGlassVariant.regularRuler);
      expect(barGlass.grouped, isTrue);
      final barBackdropFinder = find.descendant(
        of: find.byKey(const Key('week-ruler-bar')),
        matching: find.byType(BackdropFilter),
      );
      expect(barBackdropFinder, findsOneWidget);
      expect(tester.widget<BackdropFilter>(barBackdropFinder).enabled, isTrue);
      expect(
        find.descendant(
          of: find.byType(WeekView),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      for (final bf in tester.widgetList<BackdropFilter>(
        find.descendant(
          of: find.byKey(const Key('schedule-bottom-bar')),
          matching: find.byType(BackdropFilter),
        ),
      )) {
        expect(bf.enabled, isFalse);
      }

      // 标尺展开为 (360 - 32) × 96，且刚展开停留在第 17 周不跳周！
      final rulerSize =
          tester.getSize(find.byKey(const Key('week-ruler-bar')));
      expect(rulerSize.width, closeTo(328.0, 1.0));
      expect(rulerSize.height, closeTo(96.0, 1.0));
      expect(find.text('第 17 周'), findsWidgets);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('week-ruler-bubble-subtitle')))
            .data,
        '12/21–12/27 · 4 门课',
      );

      // 手指横向微移 6 dp（<= 8 dp）：绝不跳周，也没有多余 tick！
      await gesture.moveBy(const Offset(6, 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        closeTo(16.0, 0.01),
      );
      expect(haptics, ['open']);

      // 未移动超 8 dp 就松手 -> 保持展开态，气泡收起，点空白处关闭。
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
      expect(find.byKey(const Key('week-ruler-bubble')), findsNothing);

      await tester.tap(find.byKey(const Key('week-ruler-backdrop')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 17 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('从第 17 周用标尺一次滑到第 3 周：课表逐周 jumpToPage 翻动且 tick 次数与跨周数一致',
        (tester) async {
      await pumpSchedule(tester);
      expect(find.text('第 17 周'), findsOneWidget);

      // 从标题菜单「跳到第几周」打开同一把标尺（保持展开态），然后从第 17 周处按住逐周滑到第 3 周。
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跳到第几周'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      final pageController =
          tester.widget<PageView>(find.byType(PageView)).controller!;
      final visitedWeeks = <int>[];
      void recordPage() {
        final w = (pageController.page ?? 16.0).round() + 1;
        if (visitedWeeks.isEmpty || visitedWeeks.last != w) {
          visitedWeeks.add(w);
        }
      }

      pageController.addListener(recordPage);
      addTearDown(() => pageController.removeListener(recordPage));

      haptics.clear();
      final startX = globalXForWeek(tester, 17, 20);
      final gesture = await tester.startGesture(
        Offset(startX, rulerRect.center.dy),
      );
      // 先小幅纵向越过 touch slop 在第 17 周激活拖选，再从第 16 周逐周匀速滑到第 3 周。
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 50));

      // 每周间隔足够大于 40 ms 节流窗口，验证 16..3 逐周翻页与 14 次 tick 精确一致。
      for (var w = 16; w >= 3; w--) {
        final x = globalXForWeek(tester, w, 20);
        await gesture.moveTo(Offset(x, rulerRect.center.dy));
        for (var f = 0; f < 8; f++) {
          await tester.pump(const Duration(milliseconds: 24));
        }
      }

      // 气泡显示第 3 周与日期门数。
      expect(find.byKey(const Key('week-ruler-bubble')), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('week-ruler-bubble-subtitle')))
            .data,
        '9/14–9/20 · 3 门课',
      );

      await gesture.up();
      await tester.pumpAndSettle();

      // 课表已停在第 3 周，标尺收回，且中途逐周经过 16..3。
      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 3 周'), findsOneWidget);
      expect(find.text('回本周'), findsOneWidget);
      expect(visitedWeeks.first, 16);
      expect(visitedWeeks.last, 3);
      expect(visitedWeeks.length, 14);
      // 跨过 14 周，tick 次数严格等于 14 次（无多余翻页重复 tick）。
      expect(haptics.where((h) => h == 'tick').length, 14);
      expect(tester.takeException(), isNull);
    });

    testWidgets('手指上移超过标尺顶部 140 dp 切换「松手回到第 17 周」并翻回原周；移回继续选，松手取消',
        (tester) async {
      await pumpSchedule(tester);
      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      final gesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      await tester.pumpAndSettle();

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      // 横向移动超 8 dp 到第 8 周。
      final x8 = globalXForWeek(tester, 8, 20);
      await gesture.moveTo(Offset(x8, rulerRect.center.dy));
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('第 8 周'), findsWidgets);

      // 1. 上移超过标尺顶部 140 dp -> 气泡变「松手回到第 17 周」，课表立即翻回第 17 周。
      await gesture.moveTo(Offset(x8, rulerRect.top - 160));
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('松手回到第 17 周'), findsOneWidget);
      expect(
        tester.widget<PageView>(find.byType(PageView)).controller!.page,
        closeTo(16.0, 0.01),
      );

      // 2. 移回 140 dp 以内到第 10 周 -> 取消态解除，恢复跟手选周。
      final x10 = globalXForWeek(tester, 10, 20);
      await gesture.moveTo(Offset(x10, rulerRect.center.dy));
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('松手回到第 17 周'), findsNothing);
      expect(find.text('第 10 周'), findsWidgets);

      // 3. 再次上移超 140 dp 并松手 -> 取消并停在第 17 周，标尺收回。
      await gesture.moveTo(Offset(x10, rulerRect.top - 165));
      await tester.pump(const Duration(milliseconds: 40));
      expect(find.text('松手回到第 17 周'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 17 周'), findsOneWidget);
      expect(find.text('课表'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('单日态打开标尺同步退出单日；返回键关闭标尺且标题零位移；展开中途打断收起零跳变',
        (tester) async {
      await pumpSchedule(tester);
      final titlePos =
          tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));

      // 先进入单日视图，再从标题菜单点「跳到第几周」-> 单日视图退出，标尺展开。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      expect(find.text('今天'), findsOneWidget);

      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跳到第几周'));
      // 等待标题胶囊菜单收起并触发标尺展开，再在标尺展开中途打断反向收起。
      for (var i = 0;
          i < 30 && find.byKey(const Key('week-ruler-bar')).evaluate().isEmpty;
          i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 64));
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
      final midWidth =
          tester.getSize(find.byKey(const Key('week-ruler-bar'))).width;
      expect(midWidth, greaterThan(192.0));

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
      expect(find.text('第 17 周'), findsOneWidget);
      expect(find.byType(BackButton), findsNothing);
      expect(
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
        titlePos,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('无障碍 Semantics 滑块逐周增减与 reduceMotion 静止零残留 Ticker',
        (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await pumpSchedule(tester, disableAnimations: true);

        tester.semantics.longPress(find.semantics.byLabel('课表'));
        await tester.pump();
        expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

        tester.semantics.decrease(find.semantics.byLabel('周标尺'));
        await tester.pump();
        expect(find.text('第 16 周'), findsOneWidget);

        tester.semantics.increase(find.semantics.byLabel('周标尺'));
        await tester.pump();
        expect(find.text('第 17 周'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pump();
        expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
        // 若有残留 Ticker，pumpAndSettle 将超时报错。
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('回归规格 #4：上移越过 140 dp 进入取消区首帧气泡位置经 track 弹簧连续过渡而非瞬移',
        (tester) async {
      await pumpSchedule(tester);
      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      final gesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      await tester.pumpAndSettle();

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      // 滑到第 8 周（距起按点 > 8 dp 解锁跟手）并让 lensWeek 停稳。
      final x8 = globalXForWeek(tester, 8, 20);
      await gesture.moveTo(Offset(x8, rulerRect.center.dy));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.text('第 8 周'), findsWidgets);
      final bubbleXBeforeCancel =
          tester.getCenter(find.byKey(const Key('week-ruler-bubble'))).dx;

      // 瞬间上移越过 140 dp 进入取消区，仅推 1 帧（16 ms）：
      // 文本切为「松手回到第 17 周」，但气泡横坐标尚未瞬移到第 17 周，而是从第 8 周平滑起步。
      await gesture.moveTo(Offset(x8, rulerRect.top - 165));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.text('松手回到第 17 周'), findsOneWidget);
      final bubbleXFirstFrame =
          tester.getCenter(find.byKey(const Key('week-ruler-bubble'))).dx;
      final x17 = globalXForWeek(tester, 17, 20);
      expect(
        (bubbleXFirstFrame - bubbleXBeforeCancel).abs(),
        lessThan((x17 - bubbleXBeforeCancel).abs() * 0.45),
        reason: '进入取消区首帧气泡不得绕过 track 弹簧直接瞬移到原周坐标',
      );

      // 推进弹簧收敛后，气泡平滑滑回右侧原第 17 周位置。
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      final bubbleXSettled =
          tester.getCenter(find.byKey(const Key('week-ruler-bubble'))).dx;
      expect(bubbleXSettled, greaterThan(bubbleXFirstFrame + 40.0));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归 S-5：标尺保持展开态下，上方空白区横滑翻周、纵向滚动与长按课程卡片均被 backdrop 拦截不穿透',
        (tester) async {
      await pumpSchedule(tester);
      expect(find.text('第 17 周'), findsOneWidget);

      // 通过标题菜单打开保持展开态标尺。
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跳到第几周'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

      final pageController =
          tester.widget<PageView>(find.byType(PageView)).controller!;
      final scrollFinder = find.byKey(const Key('week-view-vertical-scroll'));
      final scrollable = find.descendant(
        of: scrollFinder,
        matching: find.byType(Scrollable),
      );
      final scrollBefore =
          tester.state<ScrollableState>(scrollable).position.pixels;

      // 1. 在网格中部横向甩动：不得翻周，标尺仍打开。
      await tester.flingFrom(
        const Offset(180, 320),
        const Offset(-200, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(pageController.page, closeTo(16.0, 0.01));
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

      // 2. 在网格中部纵向拖动：不得滚动课表，标尺仍打开。
      await tester.dragFrom(const Offset(180, 360), const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        closeTo(scrollBefore, 0.5),
      );
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

      // 3. 在底层课程卡片位置长按：不得穿透弹出课程胶囊菜单。
      final cardCenter = tester.getCenter(find.text('专业课1'));
      await tester.longPressAt(cardCenter);
      await tester.pumpAndSettle();
      expect(find.text('编辑课程'), findsNothing);
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

      // 轻点空白区域仍可正常关闭标尺。
      await tester.tapAt(const Offset(180, 320));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归规格 #5 & S-10.4：单日态非当前周非今天长按「课表」展开标尺，残影保持右侧指示器与「课表」「周一」不闪「回本周」',
        (tester) async {
      final container = await pumpSchedule(tester);
      // 切到第 10 周（非当前周第 17 周），再点周一进入单日态（底栏应为右侧选中「周一」，左侧仍为「课表」）。
      container.read(selectedWeekProvider.notifier).goTo(10, totalWeeks: 20);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('week-day-header-1')));
      await tester.pumpAndSettle();
      expect(find.textContaining('第 10 周'), findsOneWidget);

      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      final gesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 16),
      );
      // 推 1 帧进入展开前 30% 淡出窗口，核对 _MorphingDockGhost 快照。
      await tester.pump(const Duration(milliseconds: 16));

      final ghostFinder = find.byKey(const Key('week-ruler-dock-ghost'));
      expect(ghostFinder, findsOneWidget);
      expect(
        find.descendant(of: ghostFinder, matching: find.text('课表')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ghostFinder, matching: find.text('回本周')),
        findsNothing,
      );
      expect(
        find.descendant(of: ghostFinder, matching: find.text('周一')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: ghostFinder, matching: find.text('今日')),
        findsNothing,
      );

      final ghostRect = tester.getRect(ghostFinder);
      final indicatorRect = tester.getRect(
        find.byKey(const Key('week-ruler-dock-ghost-indicator')),
      );
      expect(
        indicatorRect.left - ghostRect.left,
        greaterThan(80.0),
        reason: '单日态长按拉起标尺前 30% 残影指示器必须停在右侧段，不得瞬跳回左侧',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归：长按「课表」后按 16 ms 逐帧连续拖动标尺，放大镜追上手指后严格 1:1 紧贴不滞后',
        (tester) async {
      await pumpSchedule(tester);
      expect(find.text('第 17 周'), findsOneWidget);

      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      final gesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      final startX = scheduleCenter.dx;
      final midTargetX = globalXForWeek(tester, 10, 20);
      final targetX = globalXForWeek(tester, 4, 20);

      // 阶段 1：模拟 60 Hz 逐帧连续向右滑向第 10 周（屏幕中部，不受气泡左右边缘夹紧影响），
      // 经过 > 160 ms 相对偏置弹簧收敛后，气泡中心必须几乎 0 滞后贴住手指！
      for (var i = 1; i <= 18; i++) {
        final x = startX + (midTargetX - startX) * (i / 18);
        await gesture.moveTo(Offset(x, rulerRect.center.dy));
        await tester.pump(const Duration(milliseconds: 16));
      }
      final midBubbleX =
          tester.getCenter(find.byKey(const Key('week-ruler-bubble'))).dx;
      expect(
        (midBubbleX - midTargetX).abs(),
        lessThan(4.0),
        reason: '越过 8 dp 追上手指后，持续拖动期间气泡必须 1:1 紧贴指尖无拖尾',
      );

      // 阶段 2：继续不间断按 16 ms/帧左滑到第 4 周，松手前课表必须已经精准落到第 4 周。
      for (var i = 1; i <= 16; i++) {
        final x = midTargetX + (targetX - midTargetX) * (i / 16);
        await gesture.moveTo(Offset(x, rulerRect.center.dy));
        await tester.pump(const Duration(milliseconds: 16));
      }

      final pageController =
          tester.widget<PageView>(find.byType(PageView)).controller!;
      final currentWeekDuringDrag = (pageController.page ?? 16.0).round() + 1;
      expect(
        currentWeekDuringDrag,
        4,
        reason: '持续逐帧拖动到达第 4 周时课表必须已实时同步到第 4 周，不得滞后或卡死',
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 4 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归：保持展开态标尺按下即刻跟手零死区，仅拖动 1–2 周（< 36 dp）也能丝滑切换并落位',
        (tester) async {
      await pumpSchedule(tester);
      expect(find.text('第 17 周'), findsOneWidget);

      // 长按「课表」不移动松手 -> 进入保持展开态。
      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      final openGesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      await tester.pumpAndSettle();
      await openGesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
      expect(find.byKey(const Key('week-ruler-bubble')), findsNothing);

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      final x17 = globalXForWeek(tester, 17, 20);
      final x15 = globalXForWeek(tester, 15, 20);
      // 17 -> 15 仅约 28–30 dp，小于 Flutter 默认 kPanSlop (36 dp)。
      expect((x17 - x15).abs(), lessThan(36.0));

      haptics.clear();
      final dragGesture =
          await tester.startGesture(Offset(x17, rulerRect.center.dy));
      // 推两帧（2 × 16 ms）让气泡展开弹簧起步：无需拖过 36 dp 死区，按下即刻浮现气泡。
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byKey(const Key('week-ruler-bubble')), findsOneWidget);

      // 逐帧拖动仅 2 周的距离（约 29 dp < kPanSlop）。
      for (var i = 1; i <= 10; i++) {
        final x = x17 + (x15 - x17) * (i / 10);
        await dragGesture.moveTo(Offset(x, rulerRect.center.dy));
        await tester.pump(const Duration(milliseconds: 16));
      }

      final pageController =
          tester.widget<PageView>(find.byType(PageView)).controller!;
      expect(
        (pageController.page ?? 16.0).round() + 1,
        15,
        reason: '保持展开态拖动 2 周（< 36 dp）必须立刻响应并切到第 15 周',
      );
      expect(haptics.where((h) => h == 'tick').length, 2);

      await dragGesture.up();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 15 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归：保持展开态标尺直接轻点某一周可单次 tick 跳转并收起', (tester) async {
      await pumpSchedule(tester);
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跳到第几周'));
      await tester.pumpAndSettle();

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      final x10 = globalXForWeek(tester, 10, 20);
      haptics.clear();

      await tester.tapAt(Offset(x10, rulerRect.center.dy));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 10 周'), findsOneWidget);
      expect(haptics.where((h) => h == 'tick').length, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('回归：保持展开态按下标尺被系统手势 PointerCancelEvent 打断时回退原周且不误关标尺',
        (tester) async {
      await pumpSchedule(tester);
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('跳到第几周'));
      await tester.pumpAndSettle();

      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      final x10 = globalXForWeek(tester, 10, 20);

      // 按下第 10 周后由系统底边手势接管触发 PointerCancelEvent。
      final gesture = await tester.startGesture(Offset(x10, rulerRect.center.dy));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.cancel();
      await tester.pumpAndSettle();

      // 必须回退到原第 17 周并保持展开态，不能把被取消的误触永久切到第 10 周。
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
      expect(find.byKey(const Key('week-ruler-bubble')), findsNothing);
      expect(find.text('第 17 周'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '悬浮气泡挂载 .regularRuler 液态玻璃、与标尺共享 BackdropKey、无外层 Opacity 隔离并在浅深主题保持高对比文案',
        (tester) async {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        await pumpSchedule(tester, theme: theme);
        final isDark = theme.brightness == Brightness.dark;
        final scheme = theme.colorScheme;

        final scheduleCenter =
            tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
        final gesture = await tester.startGesture(scheduleCenter);
        await tester.pump(
          AppMotion.longPressDuration + const Duration(milliseconds: 20),
        );
        await tester.pumpAndSettle();

        final barFinder = find.byKey(const Key('week-ruler-bar'));
        final bubbleSlotFinder =
            find.byKey(const ValueKey('week-ruler-bubble-slot'));
        final bubbleFinder = find.byKey(const Key('week-ruler-bubble'));
        expect(barFinder, findsOneWidget);
        expect(bubbleSlotFinder, findsOneWidget);
        expect(bubbleFinder, findsOneWidget);

        // 气泡挂载统一 LiquidGlassSurface(regularRuler, grouped: true) 且无外层 Opacity 隔离 BackdropFilter。
        final bubbleGlassFinder = find.descendant(
          of: bubbleFinder,
          matching: find.byType(LiquidGlassSurface),
        );
        expect(bubbleGlassFinder, findsOneWidget);
        final bubbleGlass =
            tester.widget<LiquidGlassSurface>(bubbleGlassFinder);
        expect(bubbleGlass.variant, LiquidGlassVariant.regularRuler);
        expect(bubbleGlass.grouped, isTrue);
        expect(bubbleGlass.intensity, closeTo(1.0, 1e-6));

        final outerOpacity = find.descendant(
          of: bubbleSlotFinder,
          matching: find.ancestor(
            of: bubbleGlassFinder,
            matching: find.byType(Opacity),
          ),
        );
        expect(
          outerOpacity,
          findsNothing,
          reason: '不得在 BackdropFilter 外层包裹 Opacity saveLayer 隔离背景采样',
        );

        // 标尺主体与悬浮气泡在 BackdropGroup 下共享同一非空 BackdropKey。
        final barBackdrop = tester.renderObject<RenderBackdropFilter>(
          find.descendant(
            of: barFinder,
            matching: find.byType(BackdropFilter),
          ),
        );
        final bubbleBackdrop = tester.renderObject<RenderBackdropFilter>(
          find.descendant(
            of: bubbleFinder,
            matching: find.byType(BackdropFilter),
          ),
        );
        expect(barBackdrop.backdropKey, isNotNull);
        expect(bubbleBackdrop.backdropKey, same(barBackdrop.backdropKey));

        // 浅深主题气泡前景对齐 .regularRuler 衬底高对比文本色与微光晕。
        final titleText = tester.widget<Text>(
          find.byKey(const Key('week-ruler-bubble-title')),
        );
        final subtitleText = tester.widget<Text>(
          find.byKey(const Key('week-ruler-bubble-subtitle')),
        );
        expect(titleText.style?.color, scheme.onSurface);
        expect(titleText.style?.shadows, isNotEmpty);
        expect(
          subtitleText.style?.color,
          isDark ? const Color(0xFFC6D4EC) : const Color(0xFF2E3B52),
        );
        expect(subtitleText.style?.fontWeight, FontWeight.w600);

        // 上移超 140 dp 进入取消区，取消提示同样清晰可读。
        final rulerRect = tester.getRect(barFinder);
        await gesture.moveTo(Offset(scheduleCenter.dx, rulerRect.top - 160));
        await tester.pump(const Duration(milliseconds: 40));
        final cancelText = tester.widget<Text>(
          find.byKey(const Key('week-ruler-cancel-text')),
        );
        expect(cancelText.data, '松手回到第 17 周');
        expect(cancelText.style?.color, scheme.onSurface);
        expect(cancelText.style?.shadows, isNotEmpty);

        await gesture.up();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets(
        '通过能力接缝在浅深主题覆盖周标尺与气泡的 liquidShader / frostedFallback / accessibilitySolid 三档并保持周视图零模糊零 Ticker',
        (tester) async {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        final dpr = tester.view.devicePixelRatio;

        // 1. liquidShader 档：标尺主体与悬浮气泡均进入 .regularRuler 着色器折射并共享 BackdropKey。
        final shaderFrames = <LiquidGlassShaderFrame>[];
        await pumpSchedule(
          tester,
          theme: theme,
          capability: LiquidGlassCapability(
            supportsShaderFilter: true,
            shaderReady: true,
            shaderFilterBuilder: (frame) {
              shaderFrames.add(frame);
              return ui.ImageFilter.blur(
                sigmaX: frame.physicalBlurPx,
                sigmaY: frame.physicalBlurPx,
              );
            },
          ),
        );

        final scheduleCenter =
            tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
        var gesture = await tester.startGesture(scheduleCenter);
        await tester.pump(
          AppMotion.longPressDuration + const Duration(milliseconds: 20),
        );
        await tester.pumpAndSettle();

        final barGlassFinder = find.descendant(
          of: find.byKey(const Key('week-ruler-bar')),
          matching: find.byType(LiquidGlassSurface),
        );
        final bubbleGlassFinder = find.descendant(
          of: find.byKey(const Key('week-ruler-bubble')),
          matching: find.byType(LiquidGlassSurface),
        );
        expect(
          LiquidGlassSurface.resolveModeOf(
            tester.element(barGlassFinder),
            variant: LiquidGlassVariant.regularRuler,
          ),
          LiquidGlassRenderMode.liquidShader,
        );
        expect(
          LiquidGlassSurface.resolveModeOf(
            tester.element(bubbleGlassFinder),
            variant: LiquidGlassVariant.regularRuler,
          ),
          LiquidGlassRenderMode.liquidShader,
        );

        final regularFrames = shaderFrames
            .where((f) => f.variant == LiquidGlassVariant.regularRuler)
            .toList();
        expect(
          regularFrames.any(
            (f) =>
                (f.globalPhysicalRect.width - 328.0 * dpr).abs() < 4.0 &&
                (f.globalPhysicalRect.height - 96.0 * dpr).abs() < 4.0 &&
                f.physicalLensScale > 0.0 &&
                (f.saturation - 1.70).abs() < 0.01 &&
                f.brightness == theme.brightness,
          ),
          isTrue,
          reason: '周标尺主体应以 .regularRuler 物理尺寸与折射参数调用着色器',
        );
        expect(
          regularFrames.any(
            (f) =>
                (f.globalPhysicalRect.width - 156.0 * dpr).abs() < 4.0 &&
                (f.globalPhysicalRect.height - 60.0 * dpr).abs() < 4.0 &&
                f.physicalLensScale > 0.0 &&
                f.brightness == theme.brightness,
          ),
          isTrue,
          reason: '悬浮气泡应以 .regularRuler 物理尺寸与折射参数调用着色器',
        );

        // 验证层树中标尺主体与悬浮气泡的 BackdropFilterLayer 共享同一非空 BackdropKey。
        final backdropLayers = <BackdropFilterLayer>[];
        void collectLayers(Layer? node) {
          if (node == null) return;
          if (node is BackdropFilterLayer) backdropLayers.add(node);
          if (node is ContainerLayer) {
            var child = node.firstChild;
            while (child != null) {
              collectLayers(child);
              child = child.nextSibling;
            }
          }
        }

        collectLayers(tester.binding.renderViews.first.debugLayer);
        final rulerLayers =
            backdropLayers.where((l) => l.backdropKey != null).toList();
        expect(rulerLayers, hasLength(2));
        expect(rulerLayers[0].backdropKey, same(rulerLayers[1].backdropKey));
        expect(
          find.descendant(
            of: find.byType(WeekView),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);

        await gesture.up();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('week-ruler-backdrop')));
        await tester.pumpAndSettle();
        expect(tester.binding.hasScheduledFrame, isFalse);

        // 2. frostedFallback 档
        await pumpSchedule(
          tester,
          theme: theme,
          capability: const LiquidGlassCapability(
            supportsShaderFilter: false,
            shaderReady: false,
          ),
        );
        gesture = await tester.startGesture(scheduleCenter);
        await tester.pump(
          AppMotion.longPressDuration + const Duration(milliseconds: 20),
        );
        await tester.pumpAndSettle();
        expect(
          LiquidGlassSurface.resolveModeOf(
            tester.element(barGlassFinder),
            variant: LiquidGlassVariant.regularRuler,
          ),
          LiquidGlassRenderMode.frostedFallback,
        );
        expect(
          LiquidGlassSurface.resolveModeOf(
            tester.element(bubbleGlassFinder),
            variant: LiquidGlassVariant.regularRuler,
          ),
          LiquidGlassRenderMode.frostedFallback,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('week-ruler-bar')),
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('week-ruler-bubble')),
            matching: find.byType(BackdropFilter),
          ),
          findsOneWidget,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        await gesture.up();
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('week-ruler-backdrop')));
        await tester.pumpAndSettle();

        // 3. accessibilitySolid 档（减弱透明度与系统高对比度）
        for (final useHighContrast in [false, true]) {
          await pumpSchedule(
            tester,
            theme: theme,
            highContrast: useHighContrast,
            capability: useHighContrast
                ? null
                : const LiquidGlassCapability(
                    supportsShaderFilter: true,
                    shaderReady: true,
                    reduceTransparency: true,
                  ),
          );
          gesture = await tester.startGesture(scheduleCenter);
          await tester.pump(
            AppMotion.longPressDuration + const Duration(milliseconds: 20),
          );
          await tester.pumpAndSettle();

          expect(
            LiquidGlassSurface.resolveModeOf(
              tester.element(barGlassFinder),
              variant: LiquidGlassVariant.regularRuler,
            ),
            LiquidGlassRenderMode.accessibilitySolid,
          );
          expect(
            LiquidGlassSurface.resolveModeOf(
              tester.element(bubbleGlassFinder),
              variant: LiquidGlassVariant.regularRuler,
            ),
            LiquidGlassRenderMode.accessibilitySolid,
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('week-ruler-bar')),
              matching: find.byType(BackdropFilter),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byKey(const Key('week-ruler-bubble')),
              matching: find.byType(BackdropFilter),
            ),
            findsNothing,
          );
          final solidSubtitle = tester.widget<Text>(
            find.byKey(const Key('week-ruler-bubble-subtitle')),
          );
          expect(solidSubtitle.style?.color, theme.colorScheme.onSurfaceVariant);
          expect(solidSubtitle.style?.shadows, isNull);
          expect(tester.binding.hasScheduledFrame, isFalse);

          await gesture.up();
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('week-ruler-backdrop')));
          await tester.pumpAndSettle();
          expect(tester.binding.hasScheduledFrame, isFalse);
        }

        expect(tester.takeException(), isNull);
      }
    });
  });
}
