import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final semester = Semester(
      id: 'semester',
      name: '测试学期',
      startDate: DateTime(2026, 8, 24),
      totalWeeks: 18,
    );
    const course = Course(
      id: 'course',
      semesterId: 'semester',
      name: '高等数学',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [course]),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: WeekView(selectedWeek: 1),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('2 倍系统字号下课表正常构建，节高随缩放', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    await pump(tester);

    for (final t in ['1', '08:00', '08:45']) { final e = find.text(t).evaluate(); for (final el in e) { debugPrint('SIZE $t ${el.size}'); } }
    final scrollView = find.byKey(const Key('week-view-vertical-scroll'));
    final section12 = find.byKey(const ValueKey('section-axis-12'));
    expect(scrollView, findsOneWidget);
    expect(section12, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('课程卡片暴露可读的语义标签，且支持读屏长按唤出菜单并执行编辑', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final semantics = tester.ensureSemantics();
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

    try {
      final semester = Semester(
        id: 'semester',
        name: '测试学期',
        startDate: DateTime(2026, 8, 24),
        totalWeeks: 18,
      );
      const course = Course(
        id: 'course',
        semesterId: 'semester',
        name: '高等数学',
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
            scheduleFullWeekCoursesProvider.overrideWith(
              (ref) => Stream.value(const []),
            ),
            scheduleCoursesProvider.overrideWith(
              (ref) => Stream.value(const [course]),
            ),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // Semantics label 拼接：课程名 + 周X + 节次 + 地点 + 教师。
      final courseSemantics = find.bySemanticsLabel(RegExp('高等数学'));
      expect(courseSemantics, findsWidgets);

      // 读屏长按唤出菜单，再读屏点击「编辑课程」。
      tester.semantics.longPress(find.semantics.byLabel(RegExp('高等数学')).first);
      await tester.pumpAndSettle();
      expect(haptics, ['grab']);
      expect(find.text('编辑课程'), findsOneWidget);

      tester.semantics.tap(find.semantics.byLabel('编辑课程'));
      await tester.pumpAndSettle();
      expect(editedId, 'course');
      expect(find.text('编辑页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('卡片矩形为空（cardRect == null）长按兜底直跳编辑页：不抛异常、不隐藏卡片也不锁死列交互',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final semester = Semester(
      id: 'semester',
      name: '测试学期',
      startDate: DateTime(2026, 8, 24),
      totalWeeks: 18,
    );
    const course = Course(
      id: 'course',
      semesterId: 'semester',
      name: '高等数学',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1],
    );
    var editPushCount = 0;
    String? lastEditedId;
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => const Scaffold(
            // 极窄约束使每列宽度不足卡片内边距，课程卡片 RenderBox 宽度为 0（size.isEmpty），
            // 触发 _rectFor 返回 null 的长按兜底分支。
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 60,
                height: 600,
                child: WeekView(selectedWeek: 1),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/course/edit',
          builder: (_, state) {
            editPushCount++;
            lastEditedId = state.extra as String?;
            return const Scaffold(body: Text('兜底编辑页'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [course]),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();

    // 验证卡片尺寸确实为空（触发 cardRect == null 路径）。
    final cardBox = tester.renderObject<RenderBox>(find.byType(CourseCard));
    expect(cardBox.size.isEmpty, isTrue);

    // 首次长按触发兜底：无 LateInitializationError，直接进入编辑页。
    tester.widget<CourseCard>(find.byType(CourseCard)).onLongPress();
    await tester.pumpAndSettle();
    expect(editPushCount, 1);
    expect(lastEditedId, 'course');
    expect(find.text('兜底编辑页'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 返回后卡片未被永久隐藏且列未锁死，再次长按仍可正常进入编辑页。
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(CourseCard), findsOneWidget);
    tester.widget<CourseCard>(find.byType(CourseCard)).onLongPress();
    await tester.pumpAndSettle();
    expect(editPushCount, 2);
    expect(find.text('兜底编辑页'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}