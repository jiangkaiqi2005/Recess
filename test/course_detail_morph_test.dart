import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/schedule/domain/course_detail_motion.dart';
import 'package:recess/features/schedule/presentation/course_detail_sheet.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('course_detail_motion 纯函数', () {
    test('computeCourseDetailTargetRect：宽 屏宽-40、高 <= 70% 屏高、垂直以原卡中心夹在安全区内',
        () {
      const screen = Size(360, 800);
      const safe = EdgeInsets.only(top: 32, bottom: 24);

      // 中部卡片：原地居中长大。
      final mid = computeCourseDetailTargetRect(
        originRect: const Rect.fromLTWH(80, 320, 44, 108),
        screenSize: screen,
        safePadding: safe,
        contentHeight: 312,
      );
      expect(mid.targetWidth, 320);
      expect(mid.targetRect.width, 320);
      expect(mid.targetRect.height, 312);
      expect(mid.targetRect.center.dx, 180);
      expect(mid.targetRect.center.dy, closeTo(374, 0.5));

      // 顶部边缘卡片：被夹在安全区顶部 + 16 dp 以内。
      final top = computeCourseDetailTargetRect(
        originRect: const Rect.fromLTWH(40, 60, 44, 100),
        screenSize: screen,
        safePadding: safe,
        contentHeight: 320,
      );
      expect(top.targetRect.top, closeTo(safe.top + 16, 0.5));

      // 超长内容：最高 70% 屏高（560 dp）。
      final tall = computeCourseDetailTargetRect(
        originRect: const Rect.fromLTWH(80, 320, 44, 108),
        screenSize: screen,
        safePadding: safe,
        contentHeight: 900,
      );
      expect(tall.targetRect.height, closeTo(560, 0.5));
      expect(tall.maxAllowedHeight, closeTo(560, 0.5));

      // 无来源卡片（搜索结果）：垂直居中。
      final search = computeCourseDetailTargetRect(
        originRect: null,
        screenSize: screen,
        safePadding: safe,
        contentHeight: 300,
      );
      expect(search.targetRect.center.dy, closeTo((48 + 760) / 2, 0.5));
    });

    test('computeCourseDetailMorphVisuals：圆角 6->24 与各段淡入淡出节点精确匹配规格 §4.4',
        () {
      final v0 = computeCourseDetailMorphVisuals(t: 0.0, hasOrigin: true);
      expect(v0.radius, 6.0);
      expect(v0.narrowTextOpacity, 1.0);
      expect(v0.detailContentOpacity, 0.0);
      expect(v0.footerButtonsOpacity, 0.0);
      expect(v0.panelProgress, 0.0);

      final v30 = computeCourseDetailMorphVisuals(t: 0.30, hasOrigin: true);
      expect(v30.narrowTextOpacity, 0.0);
      expect(v30.detailContentOpacity, greaterThan(0.0));
      expect(v30.footerButtonsOpacity, 0.0);

      final v70 = computeCourseDetailMorphVisuals(t: 0.70, hasOrigin: true);
      expect(v70.detailContentOpacity, 1.0);
      expect(v70.footerButtonsOpacity, 0.0);

      final v76 = computeCourseDetailMorphVisuals(t: 0.76, hasOrigin: true);
      expect(v76.footerButtonsOpacity, 0.0);

      final v100 = computeCourseDetailMorphVisuals(t: 1.0, hasOrigin: true);
      expect(v100.radius, 24.0);
      expect(v100.panelProgress, 1.0);
      expect(v100.detailContentOpacity, 1.0);
      expect(v100.footerButtonsOpacity, 1.0);

      // 无来源卡片：0.96 -> 1 缩放淡入。
      final noOrigin0 =
          computeCourseDetailMorphVisuals(t: 0.0, hasOrigin: false);
      expect(noOrigin0.fallbackScale, closeTo(0.96, 0.001));
      expect(noOrigin0.overallOpacity, 0.0);
      final noOrigin1 =
          computeCourseDetailMorphVisuals(t: 1.0, hasOrigin: false);
      expect(noOrigin1.fallbackScale, closeTo(1.0, 0.001));
      expect(noOrigin1.overallOpacity, 1.0);

      // 原卡消失退化：缩小到 0.92 并淡出。
      final gone = computeCourseDetailMorphVisuals(
        t: 0.0,
        hasOrigin: true,
        targetGone: true,
        closeFraction: 0.0,
      );
      expect(gone.fallbackScale, closeTo(0.92, 0.001));
      expect(gone.overallOpacity, 0.0);

      // 减少动画模式：纯淡变，无缩放与变形，且值语义相等成立。
      final rm0 = computeCourseDetailMorphVisuals(
        t: 0.0,
        hasOrigin: true,
        reduceMotion: true,
      );
      final rm50 = computeCourseDetailMorphVisuals(
        t: 0.5,
        hasOrigin: true,
        reduceMotion: true,
      );
      expect(rm0.fallbackScale, 1.0);
      expect(rm0.radius, 24.0);
      expect(rm0.panelProgress, 1.0);
      expect(rm0.detailContentOpacity, 1.0);
      expect(rm0.footerButtonsOpacity, 1.0);
      expect(rm0.overallOpacity, 0.0);
      expect(rm50.fallbackScale, 1.0);
      expect(rm50.overallOpacity, closeTo(0.5, 0.001));
      expect(
        rm50,
        equals(
          computeCourseDetailMorphVisuals(
            t: 0.5,
            hasOrigin: true,
            reduceMotion: true,
          ),
        ),
      );
    });

    test('computeDetailDragTransform 与 shouldDismissDetailDrag：下拉 1:1 跟手微缩，上拉橡皮筋阻力',
        () {
      final down =
          computeDetailDragTransform(rawDragY: 120, screenHeight: 800);
      expect(down.offsetY, 120);
      expect(down.scale, lessThan(1.0));
      expect(down.scale, greaterThan(0.9));

      final upSmall =
          computeDetailDragTransform(rawDragY: -40, screenHeight: 800);
      final upLarge =
          computeDetailDragTransform(rawDragY: -400, screenHeight: 800);
      expect(upSmall.offsetY, lessThan(0));
      expect(upSmall.offsetY.abs(), lessThan(40));
      expect(upLarge.offsetY.abs(), lessThan(44.0));
      expect(upLarge.scale, 1.0);

      expect(shouldDismissDetailDrag(offsetY: -20, velocityY: 0), isFalse);
      expect(shouldDismissDetailDrag(offsetY: 40, velocityY: 0), isFalse);
      expect(shouldDismissDetailDrag(offsetY: 120, velocityY: 0), isTrue);
      expect(shouldDismissDetailDrag(offsetY: 30, velocityY: 900), isTrue);
    });
  });

  group('课程卡片长成详情集成测试', () {
    late db.AppDatabase database;
    final today = DateTime(2026, 9, 14); // 周一，第 2 周
    final semesterStart = DateTime(2026, 9, 7);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      database = db.AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await database.close();
    });

    Future<void> seedDefault({
      List<Course>? courses,
      List<FullWeekCourse>? fullWeeks,
    }) async {
      await SemesterRepository(database).upsert(
        Semester(
          id: 's1',
          name: '2026 秋',
          startDate: semesterStart,
          totalWeeks: 18,
          currentWeekOverride: 2,
        ),
        activate: true,
      );
      for (final c in courses ??
          const [
            Course(
              id: 'c1',
              semesterId: 's1',
              name: 'JAVA企业级应用',
              teacher: '赵老师',
              location: 'B3105',
              dayOfWeek: 2,
              startSection: 3,
              endSection: 4,
              weeks: [1, 2, 3, 4],
              notes: '带实验指导书',
            ),
          ]) {
        await CourseRepository(database).upsert(c);
      }
      for (final fw in fullWeeks ?? const <FullWeekCourse>[]) {
        await FullWeekCourseRepository(database).save(fw);
      }
    }

    Future<void> pumpSchedule(
      WidgetTester tester, {
      Brightness brightness = Brightness.light,
      List<CoursePlatform> platforms = const [],
      LiquidGlassCapability? capability,
      bool highContrast = false,
      bool useAppTheme = false,
    }) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          coursePlatformsProvider.overrideWith(
            (ref, key) => Stream.value(platforms),
          ),
        ],
      );
      addTearDown(container.dispose);

      Widget app = MaterialApp(
        theme: useAppTheme
            ? (brightness == Brightness.dark ? AppTheme.dark : AppTheme.light)
            : ThemeData(brightness: brightness),
        home: ScheduleScreen(now: () => today),
      );
      if (highContrast) {
        app = MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 800),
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
      for (var i = 0; i < 20 && find.byType(CourseCard).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
    }

    testWidgets('卡片按下缩到 0.97，松手从按压矩形直接长成厚磨砂玻璃详情，原位隐藏、收起恢复且静态模糊无 BackdropFilter',
        (tester) async {
      await tester.runAsync(() => seedDefault());
      await pumpSchedule(tester);

      final titlePosBefore = tester.getTopLeft(find.text('第 2 周'));
      final cardFinder = find.byType(CourseCard).first;
      final unscaledRect = tester.getRect(cardFinder);

      // 按住 120 ms 让 PressScaleSpring 缩到 ~0.97。
      final gesture = await tester.startGesture(unscaledRect.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final pressedTransform = tester.widget<Transform>(
        find
            .ancestor(of: cardFinder, matching: find.byType(Transform))
            .first,
      );
      final pressedScale = pressedTransform.transform.entry(0, 0);
      expect(pressedScale, closeTo(0.97, 0.01));

      // 松手：首帧从按压后的实际宽度开始生长（不先弹回 1.0），且原位 CourseCard 隐藏。
      await gesture.up();
      await tester.pump();
      expect(find.byType(CourseCard), findsNothing);
      final morphStartRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(
        morphStartRect.width,
        closeTo(unscaledRect.width * pressedScale, 2.0),
      );

      // 展开到位：宽度 屏宽-40 (320)，StaticBlurBackdrop 零 BackdropFilter，正文挂载 thickDetail 厚磨砂玻璃。
      await tester.pumpAndSettle();
      final detailCard = find.byKey(const Key('course-detail-card'));
      final settledRect = tester.getRect(detailCard);
      expect(settledRect.width, closeTo(320.0, 0.5));
      expect(
        find.descendant(
          of: find.byType(StaticBlurBackdrop),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      final glassFinder = find.descendant(
        of: detailCard,
        matching: find.byType(LiquidGlassSurface),
      );
      expect(glassFinder, findsOneWidget);
      final glass = tester.widget<LiquidGlassSurface>(glassFinder);
      expect(glass.variant, LiquidGlassVariant.thickDetail);
      expect(glass.showSpecularRim, isTrue);
      expect(glass.backdropEnabled, isTrue);
      expect(
        find.descendant(
          of: detailCard,
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
      // 底部按钮栏透明融入厚磨砂玻璃面，不再使用不透明 ColoredBox。
      expect(
        tester.widget(find.byKey(const Key('course-detail-footer'))),
        isNot(isA<ColoredBox>()),
      );
      expect(find.byKey(const Key('static-blur-backdrop-image')), findsOneWidget);
      final scrim = tester.widget<ColoredBox>(
        find.byKey(const Key('static-blur-backdrop-scrim')),
      );
      expect(scrim.color.a, closeTo(kBackdropScrimAlphaLight, 0.01));
      expect(find.text('赵老师'), findsOneWidget);
      expect(find.text('B3105'), findsOneWidget);
      expect(find.text('编辑课程'), findsOneWidget);
      expect(find.text('复制课程'), findsOneWidget);
      // 标题零位移且不出现返回箭头。
      expect(tester.getTopLeft(find.text('第 2 周')), titlePosBefore);
      expect(find.byType(BackButton), findsNothing);

      // 按系统返回键收起：恢复网格原位卡片且无残留 Ticker。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(find.byType(CourseCard), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('展开到一半按返回键，从当前变形矩形平滑反向收起，零跳变', (tester) async {
      await tester.runAsync(() => seedDefault());
      await pumpSchedule(tester);

      await tester.tap(find.byType(CourseCard).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));

      final midRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(midRect.width, greaterThan(60));
      expect(midRect.width, lessThan(310));

      // 中途打断返回：紧接着的一帧位置与尺寸连续无跳变。
      await tester.binding.handlePopRoute();
      await tester.pump();
      final rightAfterBack =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect((rightAfterBack.width - midRect.width).abs(), lessThan(4.0));
      expect(
        (rightAfterBack.center - midRect.center).distance,
        lessThan(4.0),
      );

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(find.byType(CourseCard), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('下拉详情 1:1 跟手并在越过阈值后收回卡片；上拉具橡皮筋阻力并弹性弹回',
        (tester) async {
      await tester.runAsync(() => seedDefault());
      await pumpSchedule(tester);

      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(const Key('course-detail-card'));
      final settled = tester.getRect(cardFinder);

      // 1. 向上拖动 180 dp：受橡皮筋阻力位移远小于 180 dp，松手弹回原位不关闭。
      final upGesture = await tester.startGesture(
        Offset(settled.center.dx, settled.top + 30),
      );
      await upGesture.moveBy(const Offset(0, -30));
      await tester.pump();
      await upGesture.moveBy(const Offset(0, -150));
      await tester.pump();
      final pulledUp = tester.getRect(cardFinder);
      expect(pulledUp.top, lessThan(settled.top));
      expect(settled.top - pulledUp.top, lessThan(45.0));
      await upGesture.up();
      await tester.pumpAndSettle();
      expect(cardFinder, findsOneWidget);
      expect(tester.getRect(cardFinder).top, closeTo(settled.top, 1.0));

      // 2. 向下拖动 180 dp：1:1 跟手下移并略微缩小，松手收回原卡片。
      final downGesture = await tester.startGesture(
        Offset(settled.center.dx, settled.top + 30),
      );
      await downGesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await downGesture.moveBy(const Offset(0, 150));
      await tester.pump();
      final pulledDown = tester.getRect(cardFinder);
      expect(pulledDown.top, greaterThan(settled.top + 100));
      expect(pulledDown.width, lessThan(settled.width));

      await downGesture.up();
      await tester.pumpAndSettle();
      expect(cardFinder, findsNothing);
      expect(find.byType(CourseCard), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('长内容最高 70% 屏高且支持内部滚动，滚到顶再下拉可关闭', (tester) async {
      await tester.runAsync(
        () => seedDefault(
          courses: const [
            Course(
              id: 'c1',
              semesterId: 's1',
              name: '超长内容测试课程',
              teacher: '王教授',
              location: '综合楼 401',
              dayOfWeek: 2,
              startSection: 3,
              endSection: 4,
              weeks: [1, 2, 3],
              notes: '第一行备注\n第二行备注\n第三行备注\n第四行备注\n第五行备注\n第六行备注',
            ),
          ],
        ),
      );
      final manyPlatforms = List.generate(
        8,
        (i) => CoursePlatform(
          purpose: CoursePlatformPurpose.onlineCourse,
          name: '学习平台 $i',
          url: 'https://example.com/$i',
        ),
      );
      await pumpSchedule(tester, platforms: manyPlatforms);

      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();

      final cardRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(cardRect.height, lessThanOrEqualTo(800 * 0.70 + 0.5));

      // 内部滚动列表向下滚，卡片本体保持不动。
      final scrollFinder = find.descendant(
        of: find.byKey(const Key('course-detail-card')),
        matching: find.byType(SingleChildScrollView),
      );
      await tester.drag(scrollFinder, const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const Key('course-detail-card'))).top,
        closeTo(cardRect.top, 1.0),
      );

      // 滚回顶部后再下拉关闭。
      await tester.drag(scrollFinder, const Offset(0, 300));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const Key('course-detail-color-band')),
        const Offset(0, 180),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('全天行整周课从色条长出、展开期间原条隐藏且不跳格，保留删除确认框层级',
        (tester) async {
      await tester.runAsync(
        () => seedDefault(
          fullWeeks: const [
            FullWeekCourse(
              id: 'fw1',
              semesterId: 's1',
              name: '操作系统实训',
              weeks: [2],
            ),
          ],
        ),
      );
      await pumpSchedule(tester);

      final gridBefore =
          tester.getTopLeft(find.byKey(const Key('week-view-vertical-scroll')));
      final barFinder = find.text('操作系统实训 · 整周');
      final barRect = tester.getRect(barFinder);

      await tester.tap(barFinder);
      await tester.pump();
      // 首帧从色条位置开始变形，下方网格垂直坐标不动。
      final morphStart =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(morphStart.top, closeTo(barRect.top, 12.0));
      expect(
        tester.getTopLeft(find.byKey(const Key('week-view-vertical-scroll'))),
        gridBefore,
      );

      await tester.pumpAndSettle();
      expect(find.text('整周，教务系统没有给出具体星期和节次'), findsOneWidget);

      // 点击删除：确认对话框显示在详情卡片之上且可点取消/确认。
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除整周课'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsOneWidget);

      // 确认删除后关闭详情并从数据库删除。
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(find.text('操作系统实训 · 整周'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('收起时来源卡片已不可见（resolver 返回 null）：在原位缩小淡出而不飞向无效坐标',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var targetAvailable = true;
      const origin = Rect.fromLTWH(40, 120, 46, 108);
      const course = Course(
        id: 'c1',
        semesterId: 's1',
        name: '编译原理',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coursePlatformsProvider.overrideWith((ref, key) => Stream.value([])),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showCourseDetailSheet(
                    context,
                    course,
                    const {},
                    originRect: origin,
                    resolveReturnRect: () => targetAvailable ? origin : null,
                  ),
                  child: const Text('打开'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      final openRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));

      // 模拟收起时来源卡片已被删或滚出屏幕。
      targetAvailable = false;
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final shrinkingRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      // 保持以当前详情中心缩小，不飞向左上的 originRect。
      expect(
        (shrinkingRect.center - openRect.center).distance,
        lessThan(2.0),
      );
      expect(shrinkingRect.width, lessThan(openRect.width));
      expect(shrinkingRect.width, greaterThan(openRect.width * 0.90));

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('深色模式下遮罩压暗为 40%', (tester) async {
      await tester.runAsync(() => seedDefault());
      await pumpSchedule(tester, brightness: Brightness.dark);

      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();

      final scrim = tester.widget<ColoredBox>(
        find.byKey(const Key('static-blur-backdrop-scrim')),
      );
      expect(scrim.color.a, closeTo(kBackdropScrimAlphaDark, 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets('整体缩放（下拉微缩、无来源打开、原卡消失收起）等比缩放内容：不右裁切复制按钮且底栏不压盖信息行',
        (tester) async {
      await tester.runAsync(() => seedDefault());
      await pumpSchedule(tester);

      void expectWholeCardIntact(String stage) {
        final cardRect =
            tester.getRect(find.byKey(const Key('course-detail-card')));
        final copyRect = tester.getRect(find.text('复制课程'));
        final footerRect =
            tester.getRect(find.byKey(const Key('course-detail-footer')));
        final bodyRect = tester.getRect(
          find.descendant(
            of: find.byKey(const Key('course-detail-card')),
            matching: find.byType(SingleChildScrollView),
          ),
        );
        expect(
          copyRect.right,
          lessThanOrEqualTo(cardRect.right - 8.0),
          reason: '$stage：「复制课程」按钮右侧不得被裁切',
        );
        expect(
          footerRect.top,
          greaterThanOrEqualTo(bodyRect.bottom - 0.5),
          reason: '$stage：底部操作栏不得向上压盖正文信息行',
        );
      }

      // 1. 下拉微缩态。
      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      final settled =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      final downGesture = await tester.startGesture(
        Offset(settled.center.dx, settled.top + 30),
      );
      await downGesture.moveBy(const Offset(0, 30));
      await tester.pump();
      await downGesture.moveBy(const Offset(0, 150));
      await tester.pump();
      final draggedRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(draggedRect.width, lessThan(settled.width - 2.0));
      expectWholeCardIntact('下拉微缩');
      await downGesture.up();
      await tester.pumpAndSettle();

      // 2. 无来源打开（0.96 -> 1.0）与 3. 原卡消失收起（1.0 -> 0.92）。
      var targetAvailable = true;
      const origin = Rect.fromLTWH(40, 120, 46, 108);
      const course = Course(
        id: 'c1',
        semesterId: 's1',
        name: '计算机体系结构',
        teacher: '周教授',
        location: 'A102',
        dayOfWeek: 1,
        startSection: 1,
        endSection: 2,
        weeks: [1, 2],
        notes: '需要提前预习第三章',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coursePlatformsProvider.overrideWith((ref, key) => Stream.value([])),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showCourseDetailSheet(
                        context,
                        course,
                        const {},
                      ),
                      child: const Text('无来源打开'),
                    ),
                  ),
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showCourseDetailSheet(
                        context,
                        course,
                        const {},
                        originRect: origin,
                        resolveReturnRect: () => targetAvailable ? origin : null,
                      ),
                      child: const Text('有来源打开'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('无来源打开'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      final noOriginMid =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(noOriginMid.width, greaterThanOrEqualTo(320.0 * 0.955));
      expect(noOriginMid.width, lessThan(319.5));
      expectWholeCardIntact('无来源打开 0.96->1');
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      await tester.tap(find.text('有来源打开'));
      await tester.pumpAndSettle();
      targetAvailable = false;
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));
      final goneMid =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(goneMid.width, lessThan(319.5));
      expect(goneMid.width, greaterThan(320.0 * 0.91));
      expectWholeCardIntact('原卡消失收起 1->0.92');

      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('无来源详情下拉松手关闭留在拖曳位置原位淡出，绝不瞬移回屏幕中央', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      const course = Course(
        id: 'c1',
        semesterId: 's1',
        name: '编译原理',
        teacher: '林老师',
        location: 'B204',
        dayOfWeek: 3,
        startSection: 3,
        endSection: 4,
        weeks: [1, 2, 3],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            coursePlatformsProvider.overrideWith((ref, key) => Stream.value([])),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      showCourseDetailSheet(context, course, const {}),
                  child: const Text('打开搜索详情'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开搜索详情'));
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(const Key('course-detail-card'));
      final settled = tester.getRect(cardFinder);

      final gesture = await tester.startGesture(
        Offset(settled.center.dx, settled.top + 30),
      );
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump();
      // 大幅下拉 310 dp（使 startScale < 0.96），验证松手后留在拖曳位且只继续轻缩不反向回涨。
      await gesture.moveBy(const Offset(0, 280));
      await tester.pump();

      final beforeRelease = tester.getRect(cardFinder);
      expect(beforeRelease.center.dy, greaterThan(settled.center.dy + 250));
      expect(beforeRelease.width, lessThan(settled.width * 0.96));

      await gesture.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));

      final afterRelease = tester.getRect(cardFinder);
      // 留在下拉松手位置原位继续缩小淡出，不回跳屏幕中央。
      expect(
        (afterRelease.center.dy - beforeRelease.center.dy).abs(),
        lessThan(4.0),
      );
      expect(afterRelease.width, lessThanOrEqualTo(beforeRelease.width + 0.05));

      await tester.pump(const Duration(milliseconds: 64));
      final deeperFade = tester.getRect(cardFinder);
      expect(deeperFade.width, lessThan(beforeRelease.width));

      await tester.pumpAndSettle();
      expect(cardFinder, findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('整周课详情删除确认后显式失效原色条，原位 0.92 缩小淡出不飞回顶部色条',
        (tester) async {
      await tester.runAsync(
        () => seedDefault(
          fullWeeks: const [
            FullWeekCourse(
              id: 'fw1',
              semesterId: 's1',
              name: '金工实习',
              weeks: [2],
            ),
          ],
        ),
      );
      await pumpSchedule(tester);

      final barFinder = find.text('金工实习 · 整周');
      final barRect = tester.getRect(barFinder);
      await tester.tap(barFinder);
      await tester.pumpAndSettle();

      final detailRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect((detailRect.center.dy - barRect.center.dy).abs(), greaterThan(30));

      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));

      final closingRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));
      expect(
        (closingRect.center - detailRect.center).distance,
        lessThan(2.0),
      );
      expect(closingRect.width, lessThan(detailRect.width));
      expect(closingRect.width, greaterThan(detailRect.width * 0.91));

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('小幅下拉回弹途中轻点详情卡片，松手后完整弹回原位不卡死偏移', (tester) async {
      await tester.runAsync(() => seedDefault());
      await pumpSchedule(tester);

      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(const Key('course-detail-card'));
      final settled = tester.getRect(cardFinder);

      // 下拉 60 dp（小于关闭阈值）松手进入回弹。
      final drag = await tester.startGesture(
        Offset(settled.center.dx, settled.top + 30),
      );
      await drag.moveBy(const Offset(0, 24));
      await tester.pump();
      await drag.moveBy(const Offset(0, 36));
      await tester.pump();
      expect(tester.getRect(cardFinder).top, greaterThan(settled.top + 30));
      await drag.up();

      // 回弹中途轻点卡片（不移动超过 slop）再抬手，必须补发弹回归零。
      await tester.pump(const Duration(milliseconds: 32));
      final midBounce = tester.getRect(cardFinder);
      expect(midBounce.top, greaterThan(settled.top + 5));

      final tap = await tester.startGesture(midBounce.center);
      await tester.pump();
      await tap.up();
      await tester.pumpAndSettle();

      expect(cardFinder, findsOneWidget);
      expect(tester.getRect(cardFinder).top, closeTo(settled.top, 0.5));
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('减少动画模式下课程详情纯淡变无缩放，静止时零残留 Ticker', (tester) async {
      await tester.runAsync(() => seedDefault());
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          coursePlatformsProvider.overrideWith((ref, key) => Stream.value([])),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(360, 800),
              disableAnimations: true,
            ),
            child: MaterialApp(
              home: ScheduleScreen(now: () => today),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 20 && find.byType(CourseCard).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byType(CourseCard).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      // 减少动画下打开全程保持最终宽度 320，无 0.96 缩放或卡片变形。
      expect(
        tester.getRect(find.byKey(const Key('course-detail-card'))).width,
        closeTo(320.0, 0.5),
      );

      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(
        tester.getRect(find.byKey(const Key('course-detail-card'))).width,
        closeTo(320.0, 0.5),
      );

      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      expect(find.byType(CourseCard), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      '普通课与整周课详情正文均挂载 thickDetail 厚磨砂玻璃（禁边缘透镜折射），覆盖浅深主题、无障碍降级与底栏退入静态模糊层',
      (tester) async {
        await tester.runAsync(
          () => seedDefault(
            fullWeeks: const [
              FullWeekCourse(
                id: 'fw1',
                semesterId: 's1',
                name: '软件工程综合实践',
                teacher: '陈教授',
                location: '实训中心 201',
                weeks: [2, 3],
                notes: '提交设计说明书',
              ),
            ],
          ),
        );
        const platforms = [
          CoursePlatform(
            purpose: CoursePlatformPurpose.onlineCourse,
            name: '超星学习通',
            url: 'https://mooc.example.com',
          ),
        ];

        final detailCard = find.byKey(const Key('course-detail-card'));
        final detailGlass = find.descendant(
          of: detailCard,
          matching: find.byType(LiquidGlassSurface),
        );
        final detailBackdrop = find.descendant(
          of: detailCard,
          matching: find.byType(BackdropFilter),
        );

        for (final brightness in Brightness.values) {
          // 1. 支持着色器滤镜的 Impeller 环境：普通课与整周课详情仍跳过边缘透镜折射（thickDetail 走 frostedFallback）。
          final detailShaderFrames = <LiquidGlassShaderFrame>[];
          await pumpSchedule(
            tester,
            brightness: brightness,
            useAppTheme: true,
            platforms: platforms,
            capability: LiquidGlassCapability(
              supportsShaderFilter: true,
              shaderReady: true,
              shaderFilterBuilder: (frame) {
                detailShaderFrames.add(frame);
                return ui.ImageFilter.blur(
                  sigmaX: frame.physicalBlurPx,
                  sigmaY: frame.physicalBlurPx,
                );
              },
            ),
          );

          // 1a. 普通课程详情
          await tester.tap(find.byType(CourseCard).first);
          await tester.pumpAndSettle();

          expect(detailGlass, findsOneWidget);
          final regularSurface = tester.widget<LiquidGlassSurface>(detailGlass);
          expect(regularSurface.variant, LiquidGlassVariant.thickDetail);
          expect(regularSurface.showSpecularRim, isTrue);
          expect(regularSurface.backdropEnabled, isTrue);
          expect(
            LiquidGlassSurface.resolveModeOf(
              tester.element(detailGlass),
              variant: LiquidGlassVariant.thickDetail,
            ),
            LiquidGlassRenderMode.frostedFallback,
          );
          expect(
            detailShaderFrames.where(
              (f) => f.variant == LiquidGlassVariant.thickDetail,
            ),
            isEmpty,
            reason: 'thickDetail 不得对密集正文启用着色器边缘透镜折射',
          );
          expect(detailBackdrop, findsOneWidget);
          expect(tester.widget<BackdropFilter>(detailBackdrop).enabled, isTrue);

          // 顶部色带与厚磨砂正文无缝衔接，底栏按钮区透明覆盖在厚磨砂玻璃上且所有信息可见。
          final bandRect =
              tester.getRect(find.byKey(const Key('course-detail-color-band')));
          final glassRect = tester.getRect(detailGlass);
          final footerRect =
              tester.getRect(find.byKey(const Key('course-detail-footer')));
          expect(glassRect.top, closeTo(bandRect.bottom, 0.5));
          expect(footerRect.bottom, closeTo(glassRect.bottom, 0.5));
          expect(find.text('赵老师'), findsOneWidget);
          expect(find.text('B3105'), findsOneWidget);
          expect(find.text('网课 · 超星学习通'), findsOneWidget);
          expect(find.text('带实验指导书'), findsOneWidget);

          // 底部悬浮导航底栏位于 StaticBlurBackdropHost 内，并被静态模糊图与压暗层完整覆盖；
          // 点击底栏位置触发的是详情遮罩关闭，不会误入单日视图。
          final bottomBarFinder = find.byKey(const Key('schedule-bottom-bar'));
          expect(
            find.ancestor(
              of: bottomBarFinder,
              matching: find.byType(StaticBlurBackdropHost),
            ),
            findsOneWidget,
          );
          final dockRect =
              tester.getRect(find.byKey(const Key('schedule-dock-capsule')));
          final blurImageRect = tester
              .getRect(find.byKey(const Key('static-blur-backdrop-image')));
          final scrimRect = tester
              .getRect(find.byKey(const Key('static-blur-backdrop-scrim')));
          expect(blurImageRect.contains(dockRect.center), isTrue);
          expect(scrimRect.contains(dockRect.center), isTrue);
          expect(tester.binding.hasScheduledFrame, isFalse);

          await tester.tapAt(
            tester.getCenter(find.byKey(const Key('schedule-dock-today'))),
          );
          await tester.pumpAndSettle();
          expect(detailCard, findsNothing);
          expect(find.text('第 2 周'), findsOneWidget);

          // 1b. 整周课详情同样挂载 thickDetail 厚磨砂玻璃（禁边缘透镜折射）且静止零 Ticker。
          await tester.tap(find.text('软件工程综合实践 · 整周'));
          await tester.pumpAndSettle();
          expect(detailGlass, findsOneWidget);
          final fullWeekSurface =
              tester.widget<LiquidGlassSurface>(detailGlass);
          expect(fullWeekSurface.variant, LiquidGlassVariant.thickDetail);
          expect(fullWeekSurface.showSpecularRim, isTrue);
          expect(fullWeekSurface.backdropEnabled, isTrue);
          expect(
            detailShaderFrames.where(
              (f) => f.variant == LiquidGlassVariant.thickDetail,
            ),
            isEmpty,
          );
          expect(detailBackdrop, findsOneWidget);
          expect(find.text('陈教授'), findsOneWidget);
          expect(find.text('实训中心 201'), findsOneWidget);
          expect(find.text('提交设计说明书'), findsOneWidget);
          expect(tester.binding.hasScheduledFrame, isFalse);

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();

          // 2. accessibilitySolid（reduceTransparency 与系统 highContrast）：普通课与整周课均降级零 BackdropFilter。
          await pumpSchedule(
            tester,
            brightness: brightness,
            useAppTheme: true,
            platforms: platforms,
            capability: const LiquidGlassCapability(
              supportsShaderFilter: true,
              shaderReady: true,
              reduceTransparency: true,
            ),
          );
          await tester.tap(find.byType(CourseCard).first);
          await tester.pumpAndSettle();
          expect(detailGlass, findsOneWidget);
          expect(
            LiquidGlassSurface.resolveModeOf(
              tester.element(detailGlass),
              variant: LiquidGlassVariant.thickDetail,
            ),
            LiquidGlassRenderMode.accessibilitySolid,
          );
          expect(detailBackdrop, findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();

          await pumpSchedule(
            tester,
            brightness: brightness,
            useAppTheme: true,
            platforms: platforms,
            highContrast: true,
          );
          await tester.tap(find.text('软件工程综合实践 · 整周'));
          await tester.pumpAndSettle();
          expect(detailGlass, findsOneWidget);
          expect(
            LiquidGlassSurface.resolveModeOf(
              tester.element(detailGlass),
              variant: LiquidGlassVariant.thickDetail,
            ),
            LiquidGlassRenderMode.accessibilitySolid,
          );
          expect(detailBackdrop, findsNothing);
          expect(tester.binding.hasScheduledFrame, isFalse);
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
      },
    );

    testWidgets(
      '无来源淡入与原卡消失淡出期间暂停实时 BackdropFilter 避开局部透明层隔离，停稳后自动开启且编辑转场锚点底色校准',
      (tester) async {
        PageMorphCoordinator.resetForTest();
        addTearDown(PageMorphCoordinator.resetForTest);
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        const course = Course(
          id: 'c1',
          semesterId: 's1',
          name: '数字逻辑',
          teacher: '刘老师',
          location: 'C201',
          dayOfWeek: 4,
          startSection: 1,
          endSection: 2,
          weeks: [1, 2],
        );

        final pushed = <Route<dynamic>>[];
        var originAvailable = true;
        const origin = Rect.fromLTWH(40, 120, 46, 108);
        final router = GoRouter(
          initialLocation: '/',
          observers: [_RecordingObserver(pushed)],
          routes: [
            GoRoute(
              path: '/',
              pageBuilder: (_, state) => MaterialPage<void>(
                key: state.pageKey,
                child: Scaffold(
                  body: Column(
                    children: [
                      Builder(
                        builder: (context) => TextButton(
                          onPressed: () =>
                              showCourseDetailSheet(context, course, const {}),
                          child: const Text('打开无来源详情'),
                        ),
                      ),
                      Builder(
                        builder: (context) => TextButton(
                          onPressed: () => showCourseDetailSheet(
                            context,
                            course,
                            const {},
                            originRect: origin,
                            resolveReturnRect: () =>
                                originAvailable ? origin : null,
                          ),
                          child: const Text('打开可失效来源详情'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            GoRoute(
              path: '/course/edit',
              pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
                state: state,
                child: const Scaffold(body: Text('编辑占位')),
              ),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              coursePlatformsProvider
                  .overrideWith((ref, key) => Stream.value(const [])),
            ],
            child: MaterialApp.router(
              theme: AppTheme.light,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final detailCard = find.byKey(const Key('course-detail-card'));
        final detailGlass = find.descendant(
          of: detailCard,
          matching: find.byType(LiquidGlassSurface),
        );
        final detailBackdrop = find.descendant(
          of: detailCard,
          matching: find.byType(BackdropFilter),
        );

        // 1. 无来源淡入中段（overallOpacity < 1.0）：停用实时 BackdropFilter 避开 OpacityLayer saveLayer 隔离。
        await tester.tap(find.text('打开无来源详情'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 48));
        expect(
          tester.widget<LiquidGlassSurface>(detailGlass).backdropEnabled,
          isFalse,
        );
        expect(tester.widget<BackdropFilter>(detailBackdrop).enabled, isFalse);

        // 停稳展开后：启用实时厚磨砂玻璃，静止零 Ticker。
        await tester.pumpAndSettle();
        expect(
          tester.widget<LiquidGlassSurface>(detailGlass).backdropEnabled,
          isTrue,
        );
        expect(tester.widget<BackdropFilter>(detailBackdrop).enabled, isTrue);
        expect(tester.binding.hasScheduledFrame, isFalse);

        // 2. 点击「编辑课程」：无缝推入 MorphPageRoute，起点底色为不透明厚磨砂校准色。
        await tester.tap(find.text('编辑课程'));
        await tester.pumpAndSettle();
        expect(pushed.last, isA<MorphPageRoute<void>>());
        final editRoute = pushed.last as MorphPageRoute<void>;
        final expectedTokens = resolveLiquidGlassTokens(
          variant: LiquidGlassVariant.thickDetail,
          brightness: Brightness.light,
          mode: LiquidGlassRenderMode.frostedFallback,
        );
        final expectedFill = Color.alphaBlend(
          expectedTokens.centerTint,
          AppTheme.light.scaffoldBackgroundColor,
        );
        expect(editRoute.spec.origin.backgroundColor.a, closeTo(1.0, 0.002));
        expect(
          editRoute.spec.origin.backgroundColor.r,
          closeTo(expectedFill.r, 0.004),
        );
        expect(
          editRoute.spec.origin.backgroundColor.g,
          closeTo(expectedFill.g, 0.004),
        );
        expect(
          editRoute.spec.origin.backgroundColor.b,
          closeTo(expectedFill.b, 0.004),
        );
        router.pop();
        await tester.pumpAndSettle();

        // 3. 原卡消失（targetGone）退场淡出中段：立即暂停实时 BackdropFilter，防止 OpacityLayer 隔离。
        await tester.tap(find.text('打开可失效来源详情'));
        await tester.pumpAndSettle();
        expect(tester.widget<BackdropFilter>(detailBackdrop).enabled, isTrue);
        originAvailable = false;
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 64));
        expect(
          tester.widget<LiquidGlassSurface>(detailGlass).backdropEnabled,
          isFalse,
        );
        expect(tester.widget<BackdropFilter>(detailBackdrop).enabled, isFalse);

        await tester.pumpAndSettle();
        expect(detailCard, findsNothing);
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _RecordingObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushed;
  _RecordingObserver(this.pushed);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }
}
