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
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';
import 'package:recess/features/import/application/import_provider.dart';
import 'package:recess/features/import/domain/import_course.dart';
import 'package:recess/features/import/presentation/import_screen.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/domain/week_ruler_math.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CourseWeekIndex & FullWeekCourseIndex', () {
    test('按周与星期预索引并对重复周次去重', () {
      const c1 = Course(
        id: 'c1',
        semesterId: 's1',
        name: '高数',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1, 2, 1],
      );
      const c2 = Course(
        id: 'c2',
        semesterId: 's1',
        name: '晚课',
        dayOfWeek: 7,
        startSection: 11,
        endSection: 14,
        weeks: [2],
      );

      final index = CourseWeekIndex.fromCourses(const [c1, c2]);
      expect(index.hasAnyCourses, isTrue);
      expect(index.maxCourseEndSection, 14);
      expect(index.daysForWeek(1)?[0], [c1]);
      expect(index.daysForWeek(2)?[0], [c1]);
      expect(index.daysForWeek(2)?[6], [c2]);
      expect(index.daysForWeek(3), isNull);

      const fw = FullWeekCourse(
        id: 'fw1',
        semesterId: 's1',
        name: '实训',
        weeks: [5, 5, 6],
      );
      final fwIndex = FullWeekCourseIndex.fromCourses(const [fw]);
      expect(fwIndex.hasAnyCourses, isTrue);
      expect(fwIndex.forWeek(5), [fw]);
      expect(fwIndex.forWeek(6), [fw]);
      expect(fwIndex.forWeek(7), isEmpty);
    });
  });

  testWidgets('WeekView 单列手势代理支持点击详情与长按编辑，且不使用 LayoutBuilder', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final semester = Semester(
      id: 's1',
      name: '学期',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
    );
    const bottom = Course(
      id: 'bottom',
      semesterId: 's1',
      name: '底层课',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1],
    );
    const top = Course(
      id: 'top',
      semesterId: 's1',
      name: '顶层课',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1],
    );

    String? editedId;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => const Scaffold(body: WeekView(selectedWeek: 1)),
        ),
        GoRoute(
          path: '/course/edit',
          builder: (_, state) {
            editedId = state.extra as String?;
            return const Scaffold(body: Text('编辑页'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [bottom, top]),
          ),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // 周视图内的课程卡片直接使用已知高度，不再嵌套 LayoutBuilder。
    expect(
      find.descendant(
        of: find.byType(WeekView),
        matching: find.byType(LayoutBuilder),
      ),
      findsNothing,
    );

    // 重叠课程点击命中叠在顶层的课程，且点击卡片触发一次 press 震动。
    final haptics = <String>[];
    AppHaptics.resetForTest();
    AppHaptics.clock = tester.binding.clock.now;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
      haptics.add((call.arguments as Map)['type'] as String);
      return true;
    });
    addTearDown(() {
      AppHaptics.resetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, null);
    });

    await tester.tap(find.byKey(const ValueKey('top')).first);
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(find.text('顶层课'), findsWidgets);
    expect(find.text('编辑课程'), findsOneWidget);
    haptics.clear();

    // 关闭弹层后长按触发 grab 并弹出悬浮胶囊快捷菜单，点「编辑课程」进入该课程编辑页。
    Navigator.of(tester.element(find.text('编辑课程'))).pop();
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('top')).first);
    await tester.pumpAndSettle();
    expect(haptics, ['grab']);
    expect(find.text('编辑课程'), findsOneWidget);
    expect(find.text('复制课程'), findsOneWidget);
    expect(find.text('删除课程'), findsOneWidget);

    await tester.tap(find.text('编辑课程'));
    await tester.pumpAndSettle();
    expect(editedId, 'top');
    expect(find.text('编辑页'), findsOneWidget);
  });

  testWidgets('长按课程卡片支持 280 ms 不松手扫选复制、删除确认零震动且确认删除触发 success', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await tester.runAsync(() async {
      await SemesterRepository(database).upsert(
        Semester(
          id: 's1',
          name: '学期',
          startDate: DateTime(2026, 9, 7),
          totalWeeks: 18,
        ),
        activate: true,
      );
      await CourseRepository(database).upsert(
        const Course(
          id: 'c1',
          semesterId: 's1',
          name: '数据结构',
          dayOfWeek: 2,
          startSection: 5,
          endSection: 6,
          weeks: [1],
        ),
      );
    });

    final haptics = <String>[];
    AppHaptics.resetForTest();
    AppHaptics.clock = tester.binding.clock.now;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
      haptics.add((call.arguments as Map)['type'] as String);
      return true;
    });
    addTearDown(() {
      AppHaptics.resetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, null);
    });

    String? routeExtra;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => const Scaffold(body: WeekView(selectedWeek: 1)),
        ),
        GoRoute(
          path: '/course/edit',
          builder: (_, state) {
            routeExtra = state.extra as String?;
            return const Scaffold(body: Text('编辑页'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      container.listen(activeSemesterProvider, (_, __) {});
      await container.read(activeSemesterProvider.future);
      container.listen(scheduleCoursesProvider, (_, __) {});
      await container.read(scheduleCoursesProvider.future);
      container.listen(scheduleFullWeekCoursesProvider, (_, __) {});
      await container.read(scheduleFullWeekCoursesProvider.future);
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    final cardFinder = find.byKey(const ValueKey('c1')).first;
    final cardRectBefore = tester.getRect(cardFinder);

    // 1. 280 ms 长按触发 grab，卡片以未缩放原矩形在遮罩上浮起且不松手扫选「复制课程」。
    final gesture = await tester.startGesture(cardRectBefore.center);
    await tester.pump(AppMotion.longPressDuration + const Duration(milliseconds: 20));
    await tester.pumpAndSettle();
    expect(haptics, ['grab']);
    // 网格原位隐藏，仅保留浮起的一张 CourseCard。
    expect(find.byType(CourseCard), findsOneWidget);
    final liftedRect = tester.getRect(find.byType(CourseCard));
    expect(
      (liftedRect.center - cardRectBefore.center).distance,
      lessThan(1.5),
    );
    expect(liftedRect.width / cardRectBefore.width, closeTo(1.03, 0.01));

    await gesture.moveTo(tester.getCenter(find.text('复制课程')));
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics, ['grab', 'tick']);
    expect(routeExtra, 'copy:c1');
    expect(find.text('编辑页'), findsOneWidget);

    // 返回课表页，长按点「删除课程」：弹确认框零震动，取消不删，确认后删除并触发 success。
    router.pop();
    await tester.pumpAndSettle();
    haptics.clear();

    await tester.longPress(find.byKey(const ValueKey('c1')).first);
    await tester.pumpAndSettle();
    haptics.clear();
    await tester.tap(find.text('删除课程'));
    await tester.pumpAndSettle();
    // 弹删除确认框不震动。
    expect(find.text('确定删除「数据结构」吗？此操作不可撤销。'), findsOneWidget);
    expect(haptics, isEmpty);

    // 取消保留课程。
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      (await tester.runAsync(() => CourseRepository(database).getCourses('s1')))!
          .length,
      1,
    );

    // 再次长按确认删除 -> 数据删除 + success 震动。
    await tester.longPress(find.byKey(const ValueKey('c1')).first);
    await tester.pumpAndSettle();
    haptics.clear();
    await tester.tap(find.text('删除课程'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pumpAndSettle();

    expect(haptics, ['success']);
    expect(
      (await tester.runAsync(() => CourseRepository(database).getCourses('s1')))!,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('TactilePress 滑动超过 kTouchSlop 自动释放按压缩放，禁用时复位不卡缩',
      (tester) async {
    var enabled = true;
    late StateSetter setHostState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Center(
                child: TactilePress(
                  key: const Key('tactile-box'),
                  enabled: enabled,
                  pressedScale: 0.90,
                  child: const SizedBox(width: 100, height: 50),
                ),
              );
            },
          ),
        ),
      ),
    );

    // 按下后微缩，拖移超过 kTouchSlop 后自动释放回 1.0。
    final center = tester.getCenter(find.byKey(const Key('tactile-box')));
    final g1 = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      find.descendant(
        of: find.byKey(const Key('tactile-box')),
        matching: find.byType(Transform),
      ),
      findsOneWidget,
    );
    await g1.moveBy(const Offset(0, 30));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('tactile-box')),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    await g1.up();

    // 按住期间 enabled 切为 false 时立即复位。
    final g2 = await tester.startGesture(center);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(
      find.descendant(
        of: find.byKey(const Key('tactile-box')),
        matching: find.byType(Transform),
      ),
      findsOneWidget,
    );
    setHostState(() => enabled = false);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('tactile-box')),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    await g2.up();
    expect(tester.takeException(), isNull);
  });

  testWidgets('按住 TactilePress 期间移除组件，继续移动指针和抬手不抛异常',
      (tester) async {
    var mounted = true;
    late StateSetter setHostState;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Center(
                child: mounted
                    ? TactilePress(
                        key: const Key('tactile-disposable'),
                        pressedScale: 0.92,
                        onTap: () {},
                        child: const SizedBox(width: 120, height: 56),
                      )
                    : const Text('已销毁'),
              );
            },
          ),
        ),
      ),
    );

    final center =
        tester.getCenter(find.byKey(const Key('tactile-disposable')));
    final gesture = await tester.startGesture(center);
    await tester.pump(const Duration(milliseconds: 32));

    // 按住期间移除/销毁 TactilePress（模拟返回键或路由切换拆掉原页）。
    setHostState(() => mounted = false);
    await tester.pump();
    expect(find.text('已销毁'), findsOneWidget);

    // 指针仍沿原命中路径继续移动超过 touch slop 并抬起，不能触发 disposed State 的 setState。
    await gesture.moveBy(const Offset(0, 40));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('CourseEditScreen 输入教师/教室/备注不重建周次、颜色、节次与平台区块', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final database = db.AppDatabase(NativeDatabase.memory());
    addTearDown(database.close);
    await tester.runAsync(() async {
      await SemesterRepository(database).upsert(
        Semester(
          id: 's1',
          name: '学期',
          startDate: DateTime(2026, 9, 7),
          totalWeeks: 18,
        ),
        activate: true,
      );
      await CourseRepository(database).upsert(
        const Course(
          id: 'c1',
          semesterId: 's1',
          name: '操作系统',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: [1, 2],
        ),
      );
    });

    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: CourseEditScreen(courseId: 'c1')),
      ),
    );
    await tester.pumpAndSettle();

    var isolatedSectionRebuilds = 0;
    var miniTimetableRebuilds = 0;
    var saveButtonRebuilds = 0;
    const isolatedKeyValues = <String>{
      'course-edit-weeks-section',
      'course-edit-weeks-wrap',
      'course-edit-color-section',
      'course-edit-section-stepper',
      'course-edit-platform-section',
    };
    final prevHook = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      final key = element.widget.key;
      if (key is ValueKey<String>) {
        if (isolatedKeyValues.contains(key.value) ||
            key.value.startsWith('course-edit-week-')) {
          isolatedSectionRebuilds++;
        }
        if (key.value == 'course-edit-mini-timetable') {
          miniTimetableRebuilds++;
        }
        if (key.value == 'course-edit-save-button') {
          saveButtonRebuilds++;
        }
      }
      prevHook?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

    // 仅输入教师与备注时，迷你课表及四个独立区块均零重建；
    // 首次变脏时保存圆钮点亮（重建 1 次），已脏后继续输入不再重复重建保存钮。
    await tester.enterText(find.byType(TextField).at(1), '李教授');
    await tester.pump();
    expect(saveButtonRebuilds, 1);
    await tester.enterText(find.byType(TextField).at(3), '需要带实验手册');
    await tester.pump();
    expect(isolatedSectionRebuilds, 0);
    expect(miniTimetableRebuilds, 0);
    expect(saveButtonRebuilds, 1);

    // 输入教室会更新迷你课表 @教室 预览，但周次、颜色、节次、平台与已脏保存钮仍零重建。
    await tester.enterText(find.byType(TextField).at(2), '教二-301');
    await tester.pump();
    expect(isolatedSectionRebuilds, 0);
    expect(saveButtonRebuilds, 1);
  });

  testWidgets('退出 ImportScreen 时释放 importProvider 中暂存的课程状态', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const Scaffold(body: Text('首页'))),
        GoRoute(path: '/import', builder: (_, __) => const ImportScreen()),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    router.push('/import');
    await tester.pumpAndSettle();

    // 模拟已处于有暂存数据的非 idle 状态。
    container.read(importProvider.notifier).setMode(ImportMode.merge);
    expect(container.read(importProvider).mode, ImportMode.merge);

    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();

    expect(find.text('首页'), findsOneWidget);
    expect(container.read(importProvider).status, ImportStatus.idle);
    expect(container.read(importProvider).mode, ImportMode.replace);
    expect(container.read(importProvider).courses, isEmpty);
  });

  group('30 门课三处热路径性能回归（翻周、单日放大缩小、标尺滑动）', () {
    // 构造覆盖周一到周日共 30 门课（全学期 1..18 周均有课），对齐规格 §6 基准条件。
    List<Course> buildThirtyCourses(String semesterId) {
      final list = <Course>[];
      var id = 0;
      for (var day = 1; day <= 7; day++) {
        final countForDay = day <= 2 ? 5 : 4;
        for (var slot = 0; slot < countForDay; slot++) {
          id++;
          final start = slot * 2 + 1;
          list.add(
            Course(
              id: 'perf_c$id',
              semesterId: semesterId,
              name: '性能基准课$id',
              dayOfWeek: day,
              startSection: start,
              endSection: start + 1,
              weeks: const [
                1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18,
              ],
              location: '教$day-$slot',
              teacher: '师$id',
            ),
          );
        }
      }
      assert(list.length == 30);
      return list;
    }

    Future<void> pumpThirtyCourseSchedule(
      WidgetTester tester, {
      ValueNotifier<double>? indicatorProgress,
      LiquidGlassCapability? capability,
      bool highContrast = false,
    }) async {
      SharedPreferences.setMockInitialValues({});
      AppHaptics.resetForTest();
      AppHaptics.clock = tester.binding.clock.now;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, (_) async => true);
      addTearDown(() {
        AppHaptics.resetForTest();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(AppHaptics.channel, null);
      });

      await tester.binding.setSurfaceSize(const Size(360, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      // 2026-09-23 周三 10:20，开学 2026-09-07（周一）-> 第 3 周周三。
      final fixedNow = DateTime(2026, 9, 23, 10, 20);
      final semester = Semester(
        id: 'perf_sem',
        name: '性能基准学期',
        startDate: DateTime(2026, 9, 7),
        totalWeeks: 18,
      );

      final courses = buildThirtyCourses(semester.id);
      final container = ProviderContainer(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
          selectedWeekProvider.overrideWith(
            (ref) => SelectedWeekNotifier(ref, now: () => fixedNow),
          ),
          scheduleCoursesProvider.overrideWith((ref) => Stream.value(courses)),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          coursePlatformsProvider.overrideWith(
            (ref, key) => Stream.value(const []),
          ),
        ],
      );
      addTearDown(container.dispose);

      Widget app = MaterialApp(
        home: ScheduleScreen(
          now: () => fixedNow,
          dockIndicatorProgress: indicatorProgress,
        ),
      );
      if (highContrast) {
        app = MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 760),
            highContrast: true,
          ),
          child: app,
        );
      }
      if (capability != null) {
        app = LiquidGlassCapabilityScope(
          capability: capability,
          child: app,
        );
      }

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: app,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(CourseCard), findsNWidgets(30));
      expect(
        find.descendant(
          of: find.byType(WeekView),
          matching: find.byType(LayoutBuilder),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(WeekView),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
    }

    testWidgets('热路径 1（翻周）：30 门课拖动与甩动翻周全过程已挂载 WeekView 与 CourseCard 重建次数为 0 且不缩放整页',
        (tester) async {
      await pumpThirtyCourseSchedule(tester);

      var dirtyWeekViewRebuilds = 0;
      var dirtyCourseCardRebuilds = 0;
      var originWeek3CardBuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        final w = element.widget;
        if (w is WeekView && builtOnce) {
          dirtyWeekViewRebuilds++;
        } else if (w is CourseCard) {
          if (builtOnce) dirtyCourseCardRebuilds++;
          if (w.pageIndex == 2) originWeek3CardBuilds++;
        }
        prevHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // 1. 手指拖动半页检查：不缩放整页 WeekView、零 Opacity 包裹、零卡片重建。
      final drag = await tester.startGesture(const Offset(300, 360));
      await drag.moveBy(const Offset(-24, 0));
      await tester.pump();
      await drag.moveBy(const Offset(-120, 0));
      await tester.pump(const Duration(milliseconds: 16));
      final week3Finder = find.byKey(const ValueKey(3));
      expect(week3Finder, findsOneWidget);
      final ancestorTransforms = find.descendant(
        of: find.byType(PageView),
        matching: find.ancestor(
          of: week3Finder,
          matching: find.byType(Transform),
        ),
      );
      for (final t in tester.widgetList<Transform>(ancestorTransforms)) {
        expect(t.transform.isIdentity(), isTrue);
      }
      expect(
        find.ancestor(of: find.byType(WeekView), matching: find.byType(Opacity)),
        findsNothing,
      );
      await drag.up();
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(originWeek3CardBuilds, 0, reason: '轻拖回弹期间第 3 周 30 张卡片不得重建');

      // 2. 正常力度甩动从第 3 周翻到第 4 周，逐 16 ms 推进。
      await tester.fling(find.byType(PageView), const Offset(-220, 0), 1200);
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(find.text('第 4 周'), findsOneWidget);
      expect(
        originWeek3CardBuilds,
        0,
        reason: '第 3 周翻到第 4 周甩动与回弹过程中不得因微幅二次下冲重新挂载第 3 周 30 张卡片',
      );

      // 3. 甩动翻回第 3 周（此时第 3 周从卸载态首次挂载 30 张卡片，其余过程零重建）。
      await tester.fling(find.byType(PageView), const Offset(220, 0), 1200);
      for (var i = 0; i < 45; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(find.text('第 3 周'), findsOneWidget);

      expect(dirtyWeekViewRebuilds, 0, reason: '翻周全过程不得触发已挂载 WeekView 重建');
      expect(dirtyCourseCardRebuilds, 0, reason: '翻周全过程不得逐帧重建 30 张 CourseCard');
      expect(originWeek3CardBuilds, 30, reason: '仅在第 4 周翻回第 3 周首次挂载 30 张卡片，其余过程零重建');
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('热路径 2（单日放大缩小）：30 门课 0→1 放大、切天与 1→0 缩回全程重建为 0，仅邻近列挂载宽版',
        (tester) async {
      final zoomProgress = ValueNotifier<double>(0.0);
      addTearDown(zoomProgress.dispose);
      await pumpThirtyCourseSchedule(tester, indicatorProgress: zoomProgress);

      final dockLeft =
          tester.getTopLeft(find.byKey(const Key('schedule-dock-capsule'))).dx;

      var weekViewRebuilds = 0;
      var courseCardRebuilds = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is WeekView) weekViewRebuilds++;
        if (element.widget is CourseCard) courseCardRebuilds++;
        prevHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      // 1. 点击「今日」放大 0 -> 1：每帧核对指示器与 zoom 差 < 2% 且无过冲（<= 1.01）。
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      for (var i = 0; i < 36; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final indLeft = tester
            .getTopLeft(find.byKey(const Key('schedule-dock-indicator')))
            .dx;
        final indFraction = (indLeft - dockLeft - 4.0) / 92.0;
        expect(
          (indFraction - zoomProgress.value).abs(),
          lessThan(0.02),
          reason: '放大第 $i 帧指示器进度与 zoom 差必须 < 2%',
        );
        expect(zoomProgress.value, lessThanOrEqualTo(1.01));
      }
      await tester.pumpAndSettle();
      expect(find.text('今天'), findsOneWidget);

      // 聚焦周三（col=2）：仅 col=1,2,3 挂载宽版（5+4+4=13 张），其余 4 列（17 张）零挂载。
      expect(
        find.byType(CourseCardWideContent, skipOffstage: false),
        findsNWidgets(13),
      );
      expect(
        find.byKey(const ValueKey('course-wide-perf_c1'), skipOffstage: false),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('course-wide-perf_c11'), skipOffstage: false),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('course-wide-perf_c30'), skipOffstage: false),
        findsNothing,
      );

      // 2. 单日态横向甩动切到周四（col=3）：仅 col=2,3,4 挂载宽版（4+4+4=12 张）。
      await tester.fling(find.byType(PageView), const Offset(-240, 0), 1200);
      for (var i = 0; i < 36; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(find.text('9月24日 · 第 3 周'), findsOneWidget);
      expect(
        find.byType(CourseCardWideContent, skipOffstage: false),
        findsNWidgets(12),
      );

      // 3. 点击「课表」缩回 1 -> 0：每帧核对指示器与 zoom 差 < 2%。
      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final indLeft = tester
            .getTopLeft(find.byKey(const Key('schedule-dock-indicator')))
            .dx;
        final indFraction = (indLeft - dockLeft - 4.0) / 92.0;
        expect(
          (indFraction - zoomProgress.value).abs(),
          lessThan(0.02),
          reason: '缩回第 $i 帧指示器进度与 zoom 差必须 < 2%',
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('第 3 周'), findsOneWidget);
      expect(
        find.byType(CourseCardWideContent, skipOffstage: false),
        findsNothing,
      );

      expect(weekViewRebuilds, 0, reason: '单日放大、切天、缩回全程 WeekView 重建必须为 0');
      expect(courseCardRebuilds, 0, reason: '单日放大、切天、缩回全程 30 张 CourseCard 重建必须为 0');
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('热路径 3（标尺滑动）：30 门课标尺展开、鱼眼跨多周拖动与收起全程底栏/视口占高恒定，CourseCard 零逐帧重建',
        (tester) async {
      await pumpThirtyCourseSchedule(tester);

      final barHeightBefore =
          tester.getSize(find.byKey(const Key('schedule-bottom-bar'))).height;
      final viewportHeightBefore = tester
          .getSize(find.byKey(const Key('week-view-vertical-scroll')))
          .height;

      var dirtyWeekViewRebuilds = 0;
      var dirtyCourseCardRebuilds = 0;
      var totalCourseCardBuildsInPhase = 0;
      final prevHook = debugOnRebuildDirtyWidget;
      debugOnRebuildDirtyWidget = (element, builtOnce) {
        if (element.widget is WeekView && builtOnce) {
          dirtyWeekViewRebuilds++;
        } else if (element.widget is CourseCard) {
          totalCourseCardBuildsInPhase++;
          if (builtOnce) dirtyCourseCardRebuilds++;
        }
        prevHook?.call(element, builtOnce);
      };
      addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

      void expectViewportStable(String phase) {
        expect(
          tester.getSize(find.byKey(const Key('schedule-bottom-bar'))).height,
          barHeightBefore,
          reason: '$phase：底栏占位高度必须恒定不变',
        );
        expect(
          tester
              .getSize(find.byKey(const Key('week-view-vertical-scroll')))
              .height,
          viewportHeightBefore,
          reason: '$phase：课表网格视口高度不得因标尺展开/收起而重排',
        );
      }

      // 1. 长按底栏「课表」280 ms 展开标尺：展开动画全帧零卡片新建与重建。
      final scheduleCenter =
          tester.getCenter(find.byKey(const Key('schedule-dock-schedule')));
      final gesture = await tester.startGesture(scheduleCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expectViewportStable('标尺展开第 $i 帧');
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
      expect(
        totalCourseCardBuildsInPhase,
        0,
        reason: '标尺展开全过程不得触发当前可见周 30 张 CourseCard 重建',
      );

      // 2. 横向跨多周拖动（第 3 周 -> 第 8 周 -> 第 12 周，含鱼眼起伏）
      final rulerRect =
          tester.getRect(find.byKey(const Key('week-ruler-bar')));
      double xForWeek(int week) =>
          rulerRect.left +
          rulerWeekToX(
            week: week.toDouble(),
            totalWeeks: 18,
            width: rulerRect.width,
          );

      for (final targetWeek in const [6, 9, 12]) {
        await gesture.moveTo(Offset(xForWeek(targetWeek), rulerRect.center.dy));
        for (var f = 0; f < 10; f++) {
          await tester.pump(const Duration(milliseconds: 24));
          expectViewportStable('标尺跨周滑至第 $targetWeek 周第 $f 帧');
        }
      }
      expect(find.text('第 12 周'), findsWidgets);

      // 3. 在第 12 周内连续做微幅鱼眼起伏（不跨周）：0 卡片新建与重建。
      totalCourseCardBuildsInPhase = 0;
      final x12 = xForWeek(12);
      for (final dx in const [-2.0, 2.0, -1.5, 1.5, 0.0]) {
        await gesture.moveTo(Offset(x12 + dx, rulerRect.center.dy));
        for (var f = 0; f < 4; f++) {
          await tester.pump(const Duration(milliseconds: 16));
          expectViewportStable('标尺同周鱼眼帧');
        }
      }
      expect(
        totalCourseCardBuildsInPhase,
        0,
        reason: '标尺同周鱼眼起伏帧不得触发 30 张 CourseCard 重建',
      );

      // 4. 松手收起标尺：收起全帧零卡片新建与重建，占位高度恒定，停稳零 Ticker。
      totalCourseCardBuildsInPhase = 0;
      await gesture.up();
      for (var i = 0; i < 24; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expectViewportStable('标尺收起第 $i 帧');
      }
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
      expect(find.text('第 12 周'), findsOneWidget);
      expect(
        totalCourseCardBuildsInPhase,
        0,
        reason: '标尺收起全过程不得触发 30 张 CourseCard 重建',
      );
      expect(dirtyWeekViewRebuilds, 0, reason: '标尺全过程已挂载 WeekView 零重建');
      expect(dirtyCourseCardRebuilds, 0, reason: '标尺全过程已挂载 CourseCard 零重建');
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'ADR 0004 修订红线守护：30 门课 WeekView 零 BackdropFilter/LayoutBuilder、静止零 Ticker；五类悬浮面走统一 LiquidGlassSurface 且无障碍全屏零 BackdropFilter',
      (tester) async {
        // 1. 常态（frostedFallback）：30 门课 WeekView 严格零模糊/零 LayoutBuilder，
        //    五类悬浮面按档位挂载统一 LiquidGlassSurface，StaticBlurBackdrop 自身零 BackdropFilter，全部静止零 Ticker。
        await pumpThirtyCourseSchedule(tester);

        expect(
          tester
              .widget<LiquidGlassSurface>(
                find.descendant(
                  of: find.byKey(const Key('schedule-dock-capsule')),
                  matching: find.byType(LiquidGlassSurface),
                ),
              )
              .variant,
          LiquidGlassVariant.capsule,
        );
        expect(
          tester
              .widget<LiquidGlassSurface>(
                find.descendant(
                  of: find.byKey(const Key('schedule-top-actions-capsule')),
                  matching: find.byType(LiquidGlassSurface),
                ),
              )
              .variant,
          LiquidGlassVariant.capsule,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);

        // 标题胶囊菜单（capsule）+ 静态模糊零 BackdropFilter
        await tester.tap(find.byKey(const Key('schedule-week-menu')));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(StaticBlurBackdrop),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('glass-pill-menu-overlay')),
            matching: find.byType(LiquidGlassSurface),
          ),
          findsWidgets,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);

        // 跳到第几周 -> 周标尺与悬浮气泡（regularRuler）
        await tester.tap(find.text('跳到第几周'));
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<LiquidGlassSurface>(
                find.descendant(
                  of: find.byKey(const Key('week-ruler-bar')),
                  matching: find.byType(LiquidGlassSurface),
                ),
              )
              .variant,
          LiquidGlassVariant.regularRuler,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // 课程详情卡片（thickDetail）+ 静态模糊零 BackdropFilter
        await tester.tap(find.byType(CourseCard).first);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(StaticBlurBackdrop),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(
          tester
              .widget<LiquidGlassSurface>(
                find.descendant(
                  of: find.byKey(const Key('course-detail-card')),
                  matching: find.byType(LiquidGlassSurface),
                ),
              )
              .variant,
          LiquidGlassVariant.thickDetail,
        );
        expect(
          find.descendant(
            of: find.byType(WeekView),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // 2. 无障碍实色档（系统 highContrast 与 reduceTransparency）：
        //    全课表页（含底栏、顶栏胶囊、周标尺、标题胶囊菜单、课程详情卡片）全面降级为零 BackdropFilter 与零静止 Ticker。
        for (final viaHighContrast in const [true, false]) {
          await pumpThirtyCourseSchedule(
            tester,
            highContrast: viaHighContrast,
            capability: viaHighContrast
                ? null
                : const LiquidGlassCapability(
                    supportsShaderFilter: true,
                    shaderReady: true,
                    reduceTransparency: true,
                  ),
          );
          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);

          // 打开标题菜单 -> 仍全屏零 BackdropFilter
          await tester.tap(find.byKey(const Key('schedule-week-menu')));
          await tester.pumpAndSettle();
          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);

          // 进入周标尺 -> 仍全屏零 BackdropFilter
          await tester.tap(find.text('跳到第几周'));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();

          // 打开课程详情 -> 仍全屏零 BackdropFilter
          await tester.tap(find.byType(CourseCard).first);
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('course-detail-card')), findsOneWidget);
          expect(find.byType(BackdropFilter), findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(tester.binding.hasScheduledFrame, isFalse);
          // 冲刷 Riverpod UncontrolledProviderScope autoDispose 卸载时排队的 0ms 清理定时器。
          await tester.pump(const Duration(milliseconds: 1));
          expect(tester.takeException(), isNull);
        }
      },
    );
  });
}
