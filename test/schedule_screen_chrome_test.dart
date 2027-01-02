import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/domain/week_ruler_math.dart';
import 'package:recess/features/schedule/presentation/schedule_bottom_bar.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;
  final haptics = <String>[];
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  // 让今天落在第 3 周。
  final semesterStart =
      today.subtract(Duration(days: today.weekday - 1 + 7 * 2));
  final todaySubtitle =
      '${today.month}月${today.day}日 周${AppConstants.weekdayLabels[today.weekday - 1]}';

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

  Future<void> pumpSchedule(
    WidgetTester tester, {
    DateTime? startDate,
    ValueNotifier<double>? indicatorProgress,
    bool withRouter = false,
    List<String>? pushedRoutes,
  }) async {
    AppHaptics.clock = tester.binding.clock.now;
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final repo = SemesterRepository(database);
    await tester.runAsync(() async {
      await repo.upsert(Semester(
        id: 'semester',
        name: '测试学期',
        startDate: startDate ?? semesterStart,
        totalWeeks: 18,
      ));
      await repo.setActive('semester');
    });
    const course = Course(
      id: 'course',
      semesterId: 'semester',
      name: '高等数学',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [3, 4],
    );

    final screen = ScheduleScreen(
      now: () => today,
      dockIndicatorProgress: indicatorProgress,
    );

    Widget app;
    if (withRouter) {
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, __) => screen),
          for (final route in [
            '/semester',
            '/settings',
            '/course/edit',
            '/import/webview',
            '/import',
          ])
            GoRoute(
              path: route,
              builder: (_, __) {
                pushedRoutes?.add(route);
                return Scaffold(body: Text('路由:$route'));
              },
            ),
        ],
      );
      addTearDown(router.dispose);
      app = MaterialApp.router(routerConfig: router);
    } else {
      app = MaterialApp(home: screen);
    }

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [course]),
          ),
        ],
        child: app,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapRulerWeek(
    WidgetTester tester,
    int week, {
    int totalWeeks = 18,
  }) async {
    final bar = find.byKey(const Key('week-ruler-bar'));
    expect(bar, findsOneWidget);
    final rect = tester.getRect(bar);
    final x = rect.left +
        rulerWeekToX(
          week: week.toDouble(),
          totalWeeks: totalWeeks,
          width: rect.width,
        );
    await tester.tapAt(Offset(x, rect.center.dy));
    await tester.pumpAndSettle();
  }

  Future<void> openTitleMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('schedule-week-menu')));
    await tester.pumpAndSettle();
  }

  testWidgets('新顶栏结构、44 dp 右侧胶囊与居中液态玻璃底栏布局完整且无旧入口、周视图零 BackdropFilter',
      (tester) async {
    final pushed = <String>[];
    await pumpSchedule(tester, withRouter: true, pushedRoutes: pushed);

    final appBar = tester.widget<AppBar>(find.byType(AppBar));
    expect(appBar.automaticallyImplyLeading, isFalse);
    expect(find.text('第 3 周'), findsOneWidget);
    expect(find.text(todaySubtitle), findsOneWidget);

    // 删除旧顶栏元素：+、⋮、日期下拉箭头、回第 N 周胶囊、FAB。
    expect(find.byIcon(Icons.more_vert), findsNothing);
    expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    expect(find.byKey(const Key('schedule-back-to-current-pill')), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.text('测试学期'), findsNothing);

    // 右侧 44 dp 液态玻璃胶囊包含搜索和设置两个图标，与底栏复用同一 capsule 档位。
    final capsule = find.byKey(const Key('schedule-top-actions-capsule'));
    expect(capsule, findsOneWidget);
    expect(tester.getSize(capsule).height, 44.0);
    final capsuleGlass = find.descendant(
      of: capsule,
      matching: find.byType(LiquidGlassSurface),
    );
    expect(capsuleGlass, findsOneWidget);
    expect(
      tester.widget<LiquidGlassSurface>(capsuleGlass).variant,
      LiquidGlassVariant.capsule,
    );
    final searchFinder = find.byTooltip('搜索课程');
    final settingsFinder = find.byTooltip('设置');
    expect(searchFinder, findsOneWidget);
    expect(settingsFinder, findsOneWidget);
    expect(
      tester.getCenter(searchFinder).dx,
      lessThan(tester.getCenter(settingsFinder).dx),
    );

    // 悬浮底栏仅保留居中的 192×56 液态玻璃双段胶囊，无加号按钮、无后方 88% 遮罩；周视图零 BackdropFilter。
    final dock = find.byKey(const Key('schedule-dock-capsule'));
    expect(dock, findsOneWidget);
    expect(find.byKey(const Key('schedule-dock-plus')), findsNothing);
    expect(find.byKey(const Key('schedule-dock-plus-floating')), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
    expect(tester.getSize(dock), const Size(192, 56));
    final barSlotWidth =
        tester.getSize(find.byKey(const Key('schedule-bottom-bar'))).width;
    expect(tester.getCenter(dock).dx, closeTo(barSlotWidth * 0.5, 0.5));
    final dockGlass = find.descendant(
      of: dock,
      matching: find.byType(LiquidGlassSurface),
    );
    expect(dockGlass, findsOneWidget);
    expect(
      tester.widget<LiquidGlassSurface>(dockGlass).variant,
      LiquidGlassVariant.capsule,
    );
    expect(
      find.descendant(
        of: find.byType(WeekView),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );

    // 两段宽度各 92 dp，显示「课表」与「今日」及带当天日期的自定义日历图标。
    expect(
      tester.getSize(find.byKey(const Key('schedule-dock-schedule'))).width,
      92.0,
    );
    expect(
      tester.getSize(find.byKey(const Key('schedule-dock-today'))).width,
      92.0,
    );
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('今日'), findsOneWidget);
    final calIcon = tester.widget<TodayCalendarIcon>(
      find.byType(TodayCalendarIcon),
    );
    expect(calIcon.day, today.day);
    expect(calIcon.filled, isFalse);

    // 玻璃态下选中段「课表」使用主色 primary，未选中段使用高可读前景与微弱光晕保持压在彩块上清晰。
    final scheme = Theme.of(tester.element(dock)).colorScheme;
    final scheduleLabel = tester.widget<Text>(find.text('课表'));
    final todayLabel = tester.widget<Text>(find.text('今日'));
    expect(scheduleLabel.style?.color, scheme.primary);
    expect(todayLabel.style?.color, scheme.onSurface.withValues(alpha: 0.86));
    expect(scheduleLabel.style?.shadows, isNotEmpty);
    expect(todayLabel.style?.shadows, isNotEmpty);
    expect(calIcon.onFilledColor, scheme.onPrimary);

    // 点击设置触发 press 震动并打开页面。
    haptics.clear();
    await tester.tap(settingsFinder);
    await tester.pumpAndSettle();
    expect(pushed, ['/settings']);
    expect(haptics, ['press']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('周菜单收纳添加与导入三项并保留原菜单项，胶囊 52 高 8 间距、标题零位移且静默',
      (tester) async {
    await pumpSchedule(tester, withRouter: true, pushedRoutes: []);

    expect(find.byKey(const Key('schedule-dock-plus')), findsNothing);
    expect(find.byKey(const Key('schedule-dock-plus-floating')), findsNothing);

    final titlePos = tester.getTopLeft(find.text('第 3 周'));
    haptics.clear();

    await tester.tap(find.byKey(const Key('schedule-week-menu')));
    await tester.pumpAndSettle();

    expect(haptics, isEmpty);
    expect(find.text('手动添加'), findsOneWidget);
    expect(find.text('教务系统导入'), findsOneWidget);
    expect(find.text('文件导入'), findsOneWidget);
    expect(find.text('跳到第几周'), findsOneWidget);
    expect(find.text('学期管理'), findsOneWidget);
    // 当前周不显示「把第 N 周设为当前周」，共 5 颗胶囊。
    expect(find.text('把第 3 周设为当前周'), findsNothing);
    // 浮层开关期间标题零位移、只有一份标题且不出现返回箭头或 ×。
    expect(find.text('第 3 周'), findsOneWidget);
    expect(tester.getTopLeft(find.text('第 3 周')), titlePos);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byIcon(Icons.close), findsNothing);

    // 标题菜单向下左对齐展开：5 颗胶囊高 52 dp、相邻间隔 8 dp、贴合内容长短不一。
    final anchorBottom =
        tester.getRect(find.byKey(const Key('schedule-week-menu'))).bottom;
    final rects = [
      for (var i = 0; i < 5; i++)
        tester.getRect(find.byKey(ValueKey('glass-pill-item-$i'))),
    ];
    expect(rects.first.top, greaterThanOrEqualTo(anchorBottom));
    for (var i = 0; i < rects.length; i++) {
      expect(rects[i].height, closeTo(52.0, 0.5));
      if (i > 0) {
        expect(rects[i].top - rects[i - 1].bottom, closeTo(8.0, 0.5));
        expect(rects[i].left, closeTo(rects[0].left, 0.5));
      }
    }
    expect(rects[1].width, greaterThan(rects[0].width + 10.0)); // 「教务系统导入」宽于「手动添加」

    // 点空白遮罩静默关闭菜单，标题位置不变且无震动。
    await tester.tapAt(const Offset(320, 700));
    await tester.pumpAndSettle();
    expect(find.text('手动添加'), findsNothing);
    expect(tester.getTopLeft(find.text('第 3 周')), titlePos);
    expect(haptics, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('周菜单点手动添加、文件导入与教务系统导入分别进入对应路由',
      (tester) async {
    final pushed = <String>[];
    await pumpSchedule(tester, withRouter: true, pushedRoutes: pushed);

    // 1. 手动添加 -> /course/edit
    await openTitleMenu(tester);
    await tester.tap(find.text('手动添加'));
    await tester.pumpAndSettle();
    expect(pushed, ['/course/edit']);
    expect(find.text('路由:/course/edit'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('第 3 周'), findsOneWidget);

    // 2. 文件导入 -> /import
    await openTitleMenu(tester);
    await tester.tap(find.text('文件导入'));
    await tester.pumpAndSettle();
    expect(pushed, ['/course/edit', '/import']);
    expect(find.text('路由:/import'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('第 3 周'), findsOneWidget);

    // 3. 教务系统导入 -> /import/webview（含 WebView，保持平台默认转场）
    await openTitleMenu(tester);
    haptics.clear();
    await tester.tap(find.text('教务系统导入'));
    await tester.pumpAndSettle();
    expect(pushed, ['/course/edit', '/import', '/import/webview']);
    expect(find.text('路由:/import/webview'), findsOneWidget);
    expect(haptics, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('回本周原位切换且左右箭头方向正确、段宽不变无新增元素，回本周全程零 tick',
      (tester) async {
    await pumpSchedule(tester);

    final dockWidthBefore =
        tester.getSize(find.byKey(const Key('schedule-dock-capsule'))).width;
    final segWidthBefore =
        tester.getSize(find.byKey(const Key('schedule-dock-schedule'))).width;

    // 1. 手指向后翻到第 4 周（查看周 4 > 当前周 3）：触发恰好 1 次 tick，底栏原位变「回本周」+ 朝左箭头。
    haptics.clear();
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1400);
    await tester.pumpAndSettle();

    expect(find.text('第 4 周'), findsOneWidget);
    expect(haptics.where((h) => h == 'tick').length, 1);
    expect(find.text('回本周'), findsOneWidget);
    expect(find.text('课表'), findsNothing);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
    expect(
      tester.getSize(find.byKey(const Key('schedule-dock-capsule'))).width,
      dockWidthBefore,
    );
    expect(
      tester.getSize(find.byKey(const Key('schedule-dock-schedule'))).width,
      segWidthBefore,
    );

    // 点击「回本周」：触发 press，返回第 3 周，全程零 tick！
    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pumpAndSettle();
    expect(find.text('第 3 周'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('回本周'), findsNothing);
    expect(haptics, ['press']);

    // 2. 手指向前翻到第 2 周（查看周 2 < 当前周 3）：「回本周」+ 朝右箭头。
    haptics.clear();
    await tester.fling(find.byType(PageView), const Offset(300, 0), 1400);
    await tester.pumpAndSettle();
    expect(find.text('第 2 周'), findsOneWidget);
    expect(haptics.where((h) => h == 'tick').length, 1);
    expect(find.text('回本周'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);

    // 点击「回本周」回到第 3 周（零 tick）。
    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pumpAndSettle();
    expect(find.text('第 3 周'), findsOneWidget);
    expect(haptics, ['press']);

    // 3. 已在当前周再次点「课表」：触发 press 并施加平滑负向脉冲回弹（无硬置位跳变）。
    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    // 回弹过程中可平滑微缩且不跳周。
    await tester.pumpAndSettle();
    expect(find.text('第 3 周'), findsOneWidget);
    expect(haptics, ['press']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('「课表」与「回本周」切换时图标和文字整体居中滚入，途中零横向跳动',
      (tester) async {
    await pumpSchedule(tester);
    final segRect =
        tester.getRect(find.byKey(const Key('schedule-dock-schedule')));
    final normalCenterXBefore =
        tester.getCenter(find.byKey(const Key('schedule-segment-normal-row'))).dx;
    expect(normalCenterXBefore, closeTo(segRect.center.dx, 0.5));

    // 翻到第 4 周触发「课表」→「回本周」滚动过渡。
    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1200);
    await tester.pump(const Duration(milliseconds: 120));

    // 滚动中途同时存在两套整行，各自水平中心严格固定在段中线（零横向跳动）。
    var sawBothRows = false;
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final normalFinder = find.byKey(const Key('schedule-segment-normal-row'));
      final returnFinder = find.byKey(const Key('schedule-segment-return-row'));
      if (normalFinder.evaluate().isNotEmpty &&
          returnFinder.evaluate().isNotEmpty) {
        sawBothRows = true;
        expect(
          tester.getCenter(normalFinder).dx,
          closeTo(segRect.center.dx, 0.5),
        );
        expect(
          tester.getCenter(returnFinder).dx,
          closeTo(segRect.center.dx, 0.5),
        );
      }
    }
    expect(sawBothRows, isTrue);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.byKey(const Key('schedule-segment-return-row'))).dx,
      closeTo(segRect.center.dx, 0.5),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('远距离回本周（第 17 周 -> 第 3 周）零 tick 且不构建中间页（第 6–16 周）',
      (tester) async {
    await pumpSchedule(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ScheduleScreen)),
    );
    container.read(selectedWeekProvider.notifier).goTo(17, totalWeeks: 18);
    await tester.pumpAndSettle();
    expect(find.text('第 17 周'), findsOneWidget);
    expect(find.text('回本周'), findsOneWidget);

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
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pumpAndSettle();

    expect(find.text('第 3 周'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    // 只有底栏点击的 press，全程零 tick！
    expect(haptics.where((h) => h == 'tick'), isEmpty);
    expect(haptics, ['press']);
    // 中间页（第 6–15 周）完全未构建。
    for (var w = 6; w <= 15; w++) {
      expect(builtWeeks, isNot(contains(w)), reason: '第 $w 周不应在远距离跳周中被构建');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('标题数字随 PageController.page 连续同步滚动，任意帧误差 < 2%',
      (tester) async {
    await pumpSchedule(tester);
    final pageView = tester.widget<PageView>(find.byType(PageView));

    // 手指拖出半页（先越过 touch slop，再拖 180 dp = 0.5 页）。
    final gesture = await tester.startGesture(const Offset(300, 400));
    await gesture.moveBy(const Offset(-24, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-180, 0));
    await tester.pump();

    final page = pageView.controller!.page!;
    final expectedFraction = page - page.floor();
    expect(expectedFraction, inExclusiveRange(0.2, 0.8));

    final lower = tester.widget<FractionalTranslation>(
      find.byKey(const Key('schedule-week-digit-lower')),
    );
    final upper = tester.widget<FractionalTranslation>(
      find.byKey(const Key('schedule-week-digit-upper')),
    );
    expect((-lower.translation.dy - expectedFraction).abs(), lessThan(0.02));
    expect((1.0 - upper.translation.dy - expectedFraction).abs(), lessThan(0.02));

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('底栏左右拖动跨段与甩动切到新段各震一次 press，未跨段不震也不重复震',
      (tester) async {
    await pumpSchedule(tester);
    expect(haptics, isEmpty);

    // 1. 首次 moveBy(20) 越过触摸阈值触发 dragStart，第二次 moveBy(20) 有效位移 20 dp（zoom ≈ 0.22）留在课表侧：不震。
    var gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-schedule'))),
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);

    // 2. 跨过半段进入今日侧：跨中点震一次，松手落点同段不再重复震。
    gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-schedule'))),
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0)); // zoom = 60/92 ≈ 0.65 > 0.5
    await tester.pump();
    expect(haptics, ['press']);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);

    // 3. 从今日侧拖回课表侧：跨回中点再震一次 press，松手不重复。
    haptics.clear();
    gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-capsule'))),
    );
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-60, 0)); // zoom ≈ 0.35 < 0.5
    await tester.pump();
    expect(haptics, ['press']);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);

    // 4. 手指标段内位移未过中点（累计 delta 15 dp，zoom ≈ 0.16），但 60 ms 内快速移动并松手：
    // 速度投影落今日侧，仅松手震一次 press，拖动中不震。
    haptics.clear();
    gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-capsule'))),
    );
    await gesture.moveBy(
      const Offset(20, 0),
      timeStamp: const Duration(milliseconds: 40),
    );
    await tester.pump();
    await gesture.moveBy(
      const Offset(15, 0),
      timeStamp: const Duration(milliseconds: 60),
    );
    await tester.pump();
    expect(haptics, isEmpty);
    await gesture.up(timeStamp: const Duration(milliseconds: 70));
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无当前周（尚未开学）时底栏拖动指示器保持零震动且不进入单日',
      (tester) async {
    await pumpSchedule(
      tester,
      startDate: today.add(const Duration(days: 14)),
    );
    haptics.clear();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-schedule'))),
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(80, 0));
    await tester.pump();
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    expect(haptics, isEmpty);
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('底栏跨中点后再跨回松手不重复震，今日侧未过中点松手也不震',
      (tester) async {
    await pumpSchedule(tester);

    // 1. 课表侧跨到今日侧（震 1 次）再跨回课表侧（再震 1 次），松手与最后所在段一致不再震。
    var gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-schedule'))),
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(haptics, ['press']);
    await gesture.moveBy(const Offset(-70, 0)); // zoom 回到 0.0 < 0.5
    await tester.pump();
    expect(haptics, ['press', 'press']);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics, ['press', 'press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);

    // 2. 今日侧小幅左拖未过中点（zoom ≈ 0.67 > 0.5）松手留在原段：全程不震。
    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    haptics.clear();

    gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-capsule'))),
    );
    await gesture.moveBy(const Offset(-20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(-30, 0)); // zoom = 1 - 30/92 ≈ 0.67 > 0.5
    await tester.pump();
    expect(haptics, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('从今日侧未过中点向左甩动松手投影落到课表侧时仅松手震一次 press',
      (tester) async {
    await pumpSchedule(tester);
    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    haptics.clear();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-capsule'))),
    );
    // 有效位移 20 dp：zoom = 1 - 20/92 ≈ 0.78 未过中点，但左甩投影落到课表侧。
    await gesture.moveBy(
      const Offset(-20, 0),
      timeStamp: const Duration(milliseconds: 40),
    );
    await tester.pump();
    await gesture.moveBy(
      const Offset(-20, 0),
      timeStamp: const Duration(milliseconds: 60),
    );
    await tester.pump();
    expect(haptics, isEmpty);
    await gesture.up(timeStamp: const Duration(milliseconds: 70));
    await tester.pumpAndSettle();

    expect(haptics, ['press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击底栏「课表」「今日」在当前周与单日各态均触发 press 且零 tick',
      (tester) async {
    await pumpSchedule(tester);

    // 已在当前周再点「课表」（按压回弹提示长按）：同样触发 press。
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pumpAndSettle();
    expect(haptics, ['press']);

    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);

    // 已在今日态再点「今日」：仍触发 press。
    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(haptics, ['press']);

    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('非当前周拖底栏跨段进入今日仅一次 press 且全程零 tick',
      (tester) async {
    await pumpSchedule(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ScheduleScreen)),
    );
    container.read(selectedWeekProvider.notifier).goTo(5, totalWeeks: 18);
    await tester.pumpAndSettle();
    expect(find.text('第 5 周'), findsOneWidget);
    haptics.clear();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('schedule-dock-capsule'))),
    );
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();
    expect(haptics, ['press']);
    await gesture.up();
    await tester.pumpAndSettle();

    expect(haptics, ['press']);
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('底栏指示器跟手 1:1 拖动、过半切换实心日历图标，点击今日放大单日视图再点课表缩回',
      (tester) async {
    final progress = ValueNotifier<double>(0.0);
    addTearDown(progress.dispose);
    await pumpSchedule(tester, indicatorProgress: progress);

    final dockCenter =
        tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
    final gesture = await tester.startGesture(dockCenter);
    // 先越过 touch slop，再拖动 60 dp（> 半段 46 dp），检查指示器同步与实心切换。
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    await gesture.moveBy(const Offset(60, 0));
    await tester.pump();

    expect(progress.value, greaterThan(0.5));
    final indicatorLeft =
        tester.getTopLeft(find.byKey(const Key('schedule-dock-indicator'))).dx;
    final dockLeft =
        tester.getTopLeft(find.byKey(const Key('schedule-dock-capsule'))).dx;
    // 指示器视觉位置与 progress（同一 zoom 源）一致（含 4 dp 内边距）。
    final actualFraction = (indicatorLeft - dockLeft - 4.0) / 92.0;
    expect((actualFraction - progress.value).abs(), lessThan(0.02));

    final calIconDragged = tester.widget<TodayCalendarIcon>(
      find.byType(TodayCalendarIcon),
    );
    expect(calIconDragged.filled, isTrue);
    final scheme = Theme.of(
      tester.element(find.byKey(const Key('schedule-dock-capsule'))),
    ).colorScheme;
    expect(calIconDragged.color, scheme.primary);
    expect(tester.widget<Text>(find.text('今日')).style?.color, scheme.primary);

    // 继续向右拖超边界时，指示器与 progress 同步钳制在 [0, 1]，不越过 4 dp 内边距切平圆角。
    await gesture.moveBy(const Offset(120, 0));
    await tester.pump();
    expect(progress.value, closeTo(1.0, 0.001));
    final clampedLeft =
        tester.getTopLeft(find.byKey(const Key('schedule-dock-indicator'))).dx;
    expect(clampedLeft, closeTo(dockLeft + 96.0, 0.5));

    // 拖回左侧并松手，保持在整周视图。
    await gesture.moveBy(const Offset(-180, 0));
    await tester.pump();
    expect(progress.value, closeTo(0.0, 0.001));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
    expect(progress.value, closeTo(0.0, 0.01));

    // 点击「今日」触发 press 并放大到今天单日视图，点击「课表」缩回整周视图。
    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(progress.value, closeTo(1.0, 0.01));
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    expect(find.text('今天'), findsOneWidget);
    expect(
      find.text('${today.month}月${today.day}日 · 第 3 周'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
    expect(find.text('第 3 周'), findsOneWidget);
    expect(progress.value, closeTo(0.0, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按底栏「课表」(280 ms) 触发 open 并原地伸展周标尺跳周', (tester) async {
    await pumpSchedule(tester);
    haptics.clear();

    final scheduleCenter =
        tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
    final gesture = await tester.startGesture(scheduleCenter);
    await tester.pump(
      AppMotion.longPressDuration + const Duration(milliseconds: 20),
    );
    await gesture.up();
    await tester.pumpAndSettle();

    expect(haptics, ['open']);
    expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
    expect(find.byKey(const Key('week-ruler-absorbed-plus')), findsNothing);
    expect(find.byKey(const ValueKey('week-ruler-plus-slot')), findsNothing);
    await tapRulerWeek(tester, 5);

    expect(find.text('第 5 周'), findsOneWidget);
    expect(find.text('回本周'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('标题菜单项按当前周状态显隐，支持「把第 N 周设为当前周」及失败回滚与零标题位移',
      (tester) async {
    final pushed = <String>[];
    await pumpSchedule(tester, withRouter: true, pushedRoutes: pushed);

    final titlePosBefore = tester.getTopLeft(find.text('第 3 周'));

    // 查看当前周（第 3 周）：不出现「把第 3 周设为当前周」。
    await openTitleMenu(tester);
    expect(tester.getTopLeft(find.text('第 3 周')), titlePosBefore);
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('跳到第几周'), findsOneWidget);
    expect(find.text('把第 3 周设为当前周'), findsNothing);
    expect(find.text('学期管理'), findsOneWidget);

    // 点「跳到第几周」展开周标尺并跳到第 7 周。
    await tester.tap(find.text('跳到第几周'));
    await tester.pumpAndSettle();
    await tapRulerWeek(tester, 7);
    expect(find.text('第 7 周'), findsOneWidget);
    expect(find.text('回本周'), findsOneWidget);

    // 保存失败场景：先注入触发器再点「把第 7 周设为当前周」。
    await tester.runAsync(() => database.customStatement('''
      CREATE TRIGGER fail_week_save BEFORE UPDATE ON semesters
      BEGIN SELECT RAISE(ABORT, 'forced week save failure'); END;
    '''));
    haptics.clear();
    await openTitleMenu(tester);
    expect(find.text('把第 7 周设为当前周'), findsOneWidget);
    await tester.tap(find.text('把第 7 周设为当前周'));
    await tester.pumpAndSettle();

    expect(haptics, contains('error'));
    expect(find.textContaining('保存失败'), findsOneWidget);
    expect(find.text('当前周已改为第 7 周'), findsNothing);
    final failedSaved = await tester.runAsync(
      () => SemesterRepository(database).getActiveSemester(),
    );
    expect(failedSaved?.currentWeekOverride, isNull);

    // 移除失败触发器后再次点「把第 7 周设为当前周」保存成功。
    await tester.runAsync(
      () => database.customStatement('DROP TRIGGER fail_week_save;'),
    );
    haptics.clear();
    await openTitleMenu(tester);
    await tester.tap(find.text('把第 7 周设为当前周'));
    await tester.pumpAndSettle();

    final saved = await tester.runAsync(
      () => SemesterRepository(database).getActiveSemester(),
    );
    expect(saved?.currentWeekOverride, 7);
    expect(haptics, contains('success'));
    expect(find.text('当前周已改为第 7 周'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('回本周'), findsNothing);

    // 再次打开标题菜单：现在第 7 周就是当前周，该项消失；点「学期管理」进入对应路由。
    await openTitleMenu(tester);
    expect(find.text('把第 7 周设为当前周'), findsNothing);
    await tester.tap(find.text('学期管理'));
    await tester.pumpAndSettle();
    expect(pushed, ['/semester']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('翻页只更新周标题，不重建 PageView', (tester) async {
    await pumpSchedule(tester);
    final pageView = tester.widget<PageView>(find.byType(PageView));

    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();

    expect(tester.widget<PageView>(find.byType(PageView)), same(pageView));
    expect(find.text('第 4 周'), findsOneWidget);
    expect(find.text('回本周'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('正常力度（800–1600 dp/s）甩动翻周过冲克制在 1%–2% 页宽再落位', (tester) async {
    await pumpSchedule(tester);
    final pageView = tester.widget<PageView>(find.byType(PageView));

    await tester.fling(find.byType(PageView), const Offset(-100, 0), 1200);
    var maxPage = 2.0;
    for (var i = 0; i < 45; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final p = pageView.controller!.page!;
      maxPage = math.max(maxPage, p);
    }
    await tester.pumpAndSettle();

    // 目标是 page 3.0，1200 dp/s 正常力度甩动后过冲落在 1%–2% 页宽（3.01–3.02）。
    final overshootPct = maxPage - 3.0;
    expect(overshootPct, inInclusiveRange(0.01, 0.02));
    expect(pageView.controller!.page, closeTo(3.0, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('普通翻周停稳只保留一页，翻回时恢复各周的纵向位置', (tester) async {
    await pumpSchedule(tester);
    await tester.binding.setSurfaceSize(const Size(360, 500));
    await tester.pumpAndSettle();
    final weeks = find.byType(WeekView, skipOffstage: false);
    final vertical = find.byKey(const Key('week-view-vertical-scroll'));
    final scrollable = find.descendant(
      of: vertical,
      matching: find.byType(Scrollable),
    );
    double offset() => tester.state<ScrollableState>(scrollable).position.pixels;

    expect(weeks, findsOneWidget);
    await tester.drag(vertical, const Offset(0, -120));
    await tester.pumpAndSettle();
    final original = offset();
    expect(original, greaterThan(0));

    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(weeks, findsOneWidget);
    expect(tester.widget<WeekView>(weeks).selectedWeek, 4);
    expect(offset(), 0);

    await tester.fling(find.byType(PageView), const Offset(300, 0), 1000);
    await tester.pumpAndSettle();
    expect(weeks, findsOneWidget);
    expect(tester.widget<WeekView>(weeks).selectedWeek, 3);
    expect(offset(), closeTo(original, 0.001));
  });

  testWidgets('开启辅助导航后仍可将焦点移到相邻周', (tester) async {
    await pumpSchedule(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.allowImplicitScrolling, isTrue);
    final weeks = tester.widgetList<WeekView>(
      find.byType(WeekView, skipOffstage: false),
    );
    expect(weeks.map((w) => w.selectedWeek), [2, 3, 4]);
  });

  testWidgets('横向轻拖回弹保留周视图元素和纵向滚动位置', (tester) async {
    await pumpSchedule(tester);
    await tester.binding.setSurfaceSize(const Size(360, 500));
    await tester.pumpAndSettle();
    final currentWeek = find.byKey(const ValueKey(3));
    final verticalScroll = find.descendant(
      of: currentWeek,
      matching: find.byKey(const Key('week-view-vertical-scroll')),
    );
    final scrollable = find.descendant(
      of: verticalScroll,
      matching: find.byType(Scrollable),
    );

    await tester.drag(verticalScroll, const Offset(0, -100));
    await tester.pumpAndSettle();
    final element = tester.element(currentWeek);
    final offset = tester.state<ScrollableState>(scrollable).position.pixels;
    expect(offset, greaterThan(0));

    await tester.drag(find.byType(PageView), const Offset(-60, 0));
    await tester.pumpAndSettle();

    expect(tester.widget<PageView>(find.byType(PageView)).controller!.page, 2);
    expect(tester.element(currentWeek), same(element));
    expect(
      tester.state<ScrollableState>(scrollable).position.pixels,
      closeTo(offset, 0.000001),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('翻页用背景色遮罩淡化且不缩放重绘字形，静止页不加效果', (tester) async {
    await pumpSchedule(tester);
    final background = Theme.of(tester.element(find.byType(PageView)))
        .scaffoldBackgroundColor;
    final pageView = tester.widget<PageView>(find.byType(PageView));
    final currentWeek = find.byKey(const ValueKey(3));
    final page = find.ancestor(
      of: currentWeek,
      matching: find.byType(CustomPaint),
    ).first;
    final painter = tester.widget<CustomPaint>(page).foregroundPainter!;
    final size = tester.getSize(page);
    void paintMask(Canvas canvas) => painter.paint(canvas, size);
    expect(paintMask, paintsNothing);

    await tester.drag(find.byType(PageView), const Offset(-120, 0));
    await tester.pump(const Duration(milliseconds: 16));

    expect(currentWeek, findsOneWidget);
    final distance = (pageView.controller!.page! - 2).abs();
    expect(distance, inExclusiveRange(0, 1));
    final transforms = find.descendant(
      of: find.byType(PageView),
      matching: find.ancestor(
        of: currentWeek,
        matching: find.byType(Transform),
      ),
    );
    for (final t in tester.widgetList<Transform>(transforms)) {
      expect(t.transform.isIdentity(), isTrue);
    }
    expect(tester.widget<CustomPaint>(page).foregroundPainter, same(painter));
    expect(
      paintMask,
      paints..rect(
        rect: Offset.zero & size,
        color: background.withValues(alpha: distance * 0.08),
      ),
    );
    expect(painter.hitTest(size.center(Offset.zero)), isNot(isTrue));
    expect(find.byType(WeekView), findsWidgets);
    expect(
      find.ancestor(of: find.byType(WeekView), matching: find.byType(Opacity)),
      findsNothing,
    );
    await tester.pumpAndSettle();
    expect(currentWeek, findsOneWidget);
    expect(paintMask, paintsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首屏异步定位和外部查看周变化都同步到对应页', (tester) async {
    await pumpSchedule(tester);
    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.controller!.initialPage, 2);
    expect(pageView.controller!.page, 2);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ScheduleScreen)),
    );

    container.read(selectedWeekProvider.notifier).goTo(6, totalWeeks: 18);
    await tester.pumpAndSettle();

    expect(tester.widget<PageView>(find.byType(PageView)), same(pageView));
    expect(pageView.controller!.page, 5);
    expect(find.text('第 6 周'), findsOneWidget);
    expect(find.text('回本周'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换当前学期更新总周数并定位到新学期当前周', (tester) async {
    await pumpSchedule(tester);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ScheduleScreen)),
    );
    await tester.runAsync(() async {
      await container.read(semesterRepositoryProvider).upsert(
        Semester(
          id: 'new-semester',
          name: '新学期',
          startDate: semesterStart.subtract(const Duration(days: 14)),
          totalWeeks: 8,
        ),
        activate: true,
      );
    });
    for (var i = 0;
        i < 40 &&
            container.read(activeSemesterProvider).valueOrNull?.id !=
                'new-semester';
        i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();

    final pageView = tester.widget<PageView>(find.byType(PageView));
    expect(pageView.childrenDelegate.estimatedChildCount, 8);
    expect(pageView.controller!.page, 4);
    expect(find.text('第 5 周'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('开学前没有当前周：底栏始终显示「课表」不切换「回本周」，今日显示尚未开学',
      (tester) async {
    await pumpSchedule(
      tester,
      startDate: today.add(Duration(days: 8 - today.weekday + 14)),
    );

    expect(find.text('第 1 周'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('回本周'), findsNothing);

    await tester.fling(find.byType(PageView), const Offset(-300, 0), 1000);
    await tester.pumpAndSettle();
    expect(find.text('第 2 周'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('回本周'), findsNothing);

    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(find.text('尚未开学'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('学期已结束时同样始终显示「课表」，今日显示学期已结束', (tester) async {
    await pumpSchedule(
      tester,
      startDate: today.subtract(const Duration(days: 7 * 30)),
    );

    expect(find.text('课表'), findsOneWidget);
    expect(find.text('回本周'), findsNothing);

    await tester.tap(find.byKey(const Key('schedule-dock-today')));
    await tester.pumpAndSettle();
    expect(find.text('学期已结束'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按标题周菜单 (280 ms) 触发 open 并支持扫选「教务系统导入」执行', (tester) async {
    final pushed = <String>[];
    await pumpSchedule(tester, withRouter: true, pushedRoutes: pushed);
    haptics.clear();

    expect(find.byKey(const Key('schedule-dock-plus')), findsNothing);
    final menuCenter =
        tester.getCenter(find.byKey(const Key('schedule-week-menu')));
    final gesture = await tester.startGesture(menuCenter);
    await tester.pump(
      AppMotion.longPressDuration + const Duration(milliseconds: 20),
    );
    await tester.pumpAndSettle();

    expect(haptics, ['open']);
    expect(find.text('教务系统导入'), findsOneWidget);

    await gesture.moveTo(tester.getCenter(find.text('教务系统导入')));
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(haptics, ['open', 'tick']);
    expect(pushed, ['/import/webview']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('2 倍系统字号下新顶栏与悬浮底栏无溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpSchedule(tester);

    expect(find.text('第 3 周'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('今日'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('读屏 Semantics 操作覆盖底栏课表长按周标尺、回本周与今日单日视图', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await pumpSchedule(tester);

      // 读屏长按「课表」打开周标尺滑块，增减两周到第 5 周后点空白关闭。
      tester.semantics.longPress(find.semantics.byLabel('课表'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
      tester.semantics.increase(find.semantics.byLabel('周标尺'));
      await tester.pumpAndSettle();
      tester.semantics.increase(find.semantics.byLabel('周标尺'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('week-ruler-backdrop')));
      await tester.pumpAndSettle();
      expect(find.text('第 5 周'), findsOneWidget);

      // 读屏点击「回本周」返回第 3 周。
      tester.semantics.tap(find.semantics.byLabel('回本周'));
      await tester.pumpAndSettle();
      expect(find.text('第 3 周'), findsOneWidget);

      // 读屏点击「今日」放大进入今日单日视图。
      tester.semantics.tap(find.semantics.byLabel('今日'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
      expect(find.text('今天'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('底栏指示器向左甩动过冲时外侧边贴住 4 dp 内边距不动，内侧边弹性压缩 <= 6 dp 再弹回',
      (tester) async {
    await pumpSchedule(tester);
    final dockLeft =
        tester.getTopLeft(find.byKey(const Key('schedule-dock-capsule'))).dx;

    // 先向右拖出约半段，再快速向左甩出产生过冲。
    final dockCenter =
        tester.getCenter(find.byKey(const Key('schedule-dock-capsule')));
    await tester.flingFrom(dockCenter, const Offset(-80, 0), 1800);

    var sawSquish = false;
    var minWidth = 92.0;
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final rect =
          tester.getRect(find.byKey(const Key('schedule-dock-indicator')));
      // 外侧左边始终贴住 4 dp 内边距，不被切平。
      expect(rect.left, greaterThanOrEqualTo(dockLeft + 3.9));
      if (rect.width < 91.5) {
        sawSquish = true;
        minWidth = math.min(minWidth, rect.width);
        expect(rect.left, closeTo(dockLeft + 4.0, 0.2));
        expect(rect.width, greaterThanOrEqualTo(86.0 - 0.1));
      }
    }
    expect(sawSquish, isTrue);
    expect(minWidth, lessThan(91.5));

    await tester.pumpAndSettle();
    final settled =
        tester.getRect(find.byKey(const Key('schedule-dock-indicator')));
    expect(settled.left, closeTo(dockLeft + 4.0, 0.2));
    expect(settled.width, closeTo(92.0, 0.2));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '规格 §7.1 & §7.9 端到端对账：四类浮层开关全帧标题零位移无返回箭头，返回键逐层关闭菜单/标尺/详情/单日最后才退出应用',
      (tester) async {
    var systemPopCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') {
        systemPopCalls++;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await pumpSchedule(tester);
    final titleOrigin =
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));

    void expectTitleFixed(String stage) {
      expect(
        find.byType(BackButton),
        findsNothing,
        reason: '$stage：不得出现返回箭头',
      );
      expect(
        find.byIcon(Icons.arrow_back),
        findsNothing,
        reason: '$stage：不得出现返回箭头图标',
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
        titleOrigin,
        reason: '$stage：标题位置必须保持不变',
      );
    }

    // 1. 进入单日视图（先放大周一以选中含「高等数学」的周日/周一列）
    await tester.tap(find.byKey(const ValueKey('week-day-header-1')));
    for (var i = 0; i < 16; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('单日放大第 $i 帧');
    }
    await tester.pumpAndSettle();
    expectTitleFixed('单日停稳');

    // 2. 在单日态点击课程卡片打开课程详情 -> 按返回键第 1 层先关详情（留在单日，不退出应用）。
    await tester.tap(find.byKey(const ValueKey('course-wide-course')));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('详情展开第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-detail-card')), findsOneWidget);

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('详情收起第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-detail-card')), findsNothing);
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    expect(systemPopCalls, 0);

    // 3. 在单日态长按课程卡片打开胶囊菜单 -> 按返回键先关菜单（仍留在单日，不退出应用）。
    await tester.longPress(find.byKey(const ValueKey('course-wide-course')));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('卡片菜单展开第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.text('编辑课程'), findsOneWidget);

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('卡片菜单收起第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.text('编辑课程'), findsNothing);
    expect(find.byKey(const Key('schedule-day-title-text')), findsOneWidget);
    expect(systemPopCalls, 0);

    // 4. 按返回键退出单日视图回到整周（不退出应用）。
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('单日退出第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
    expect(find.text('第 3 周'), findsOneWidget);
    expect(systemPopCalls, 0);

    // 5. 长按底栏「课表」打开周标尺 -> 按返回键先关标尺（不退出应用）。
    final scheduleCenter =
        tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
    final gesture = await tester.startGesture(scheduleCenter);
    await tester.pump(
      AppMotion.longPressDuration + const Duration(milliseconds: 20),
    );
    await gesture.up();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('标尺展开第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);

    await tester.binding.handlePopRoute();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expectTitleFixed('标尺收起第 $i 帧');
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
    expect(systemPopCalls, 0);

    // 6. 点开标题菜单 -> 按返回键关菜单（不退出应用）。
    await openTitleMenu(tester);
    expectTitleFixed('标题菜单展开');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('学期管理'), findsNothing);
    expectTitleFixed('标题菜单收起');
    expect(systemPopCalls, 0);

    // 7. 全部浮层已关闭：再次按返回键才退出应用（触发 SystemNavigator.pop）。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(systemPopCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('规格 §7.4 & §7.5：翻周逐帧标题数字与页码差 < 2%，点击回本周过冲 < 1%',
      (tester) async {
    await pumpSchedule(tester);
    final pageView = tester.widget<PageView>(find.byType(PageView));

    // 1. 甩动翻周逐 16 ms 帧校验标题滚字与 PageController.page 差 < 2%。
    await tester.fling(find.byType(PageView), const Offset(-200, 0), 1200);
    var checkedRollingFrames = 0;
    for (var i = 0; i < 35; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final page = pageView.controller!.page!;
      final clamped = page.clamp(0.0, 17.0);
      final frac = clamped - clamped.floor();
      if (frac > 0.02 && frac < 0.98) {
        final lowerFinder = find.byKey(const Key('schedule-week-digit-lower'));
        if (lowerFinder.evaluate().isNotEmpty) {
          checkedRollingFrames++;
          final lower = tester.widget<FractionalTranslation>(lowerFinder);
          expect((-lower.translation.dy - frac).abs(), lessThan(0.02));
        }
      }
    }
    await tester.pumpAndSettle();
    expect(checkedRollingFrames, greaterThan(3));
    expect(find.text('第 4 周'), findsOneWidget);

    // 2. 点击「回本周」从第 4 周（page=3）回到第 3 周（page=2）：全程过冲 < 1% 且零 tick。
    haptics.clear();
    await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
    var minPage = 3.0;
    for (var i = 0; i < 35; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      minPage = math.min(minPage, pageView.controller!.page!);
    }
    await tester.pumpAndSettle();
    expect(2.0 - minPage, lessThan(0.01), reason: '点击回本周过冲必须 < 1%');
    expect(haptics, ['press']);
    expect(tester.takeException(), isNull);
  });
}
