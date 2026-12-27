import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/domain/unsaved_course_changes.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';
import 'package:recess/features/import/presentation/course_capture_guide_screen.dart';
import 'package:recess/features/import/presentation/import_screen.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/presentation/semester_screen.dart';
import 'package:recess/features/settings/presentation/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(PageMorphCoordinator.resetForTest);

  group('page_morph 纯几何与透明度曲线', () {
    test('computeMorphOpenRadius 与 computeMorphExitRadius 精确遵循规格 §4.6', () {
      // 打开：originRadius(6) -> 28 (0.5..0.8) -> 0 (1.0)。
      expect(computeMorphOpenRadius(t: 0.0, originRadius: 6.0), 6.0);
      expect(computeMorphOpenRadius(t: 0.5, originRadius: 6.0), 28.0);
      expect(computeMorphOpenRadius(t: 0.8, originRadius: 6.0), 28.0);
      expect(computeMorphOpenRadius(t: 1.0, originRadius: 6.0), 0.0);

      // 全屏收起：0 -> 28 -> targetRadius(28)。
      expect(
        computeMorphExitRadius(frac: 1.0, startRadius: 0.0, targetRadius: 28.0),
        0.0,
      );
      expect(
        computeMorphExitRadius(frac: 0.8, startRadius: 0.0, targetRadius: 28.0),
        28.0,
      );
      expect(
        computeMorphExitRadius(frac: 0.0, startRadius: 0.0, targetRadius: 6.0),
        6.0,
      );

      // 中途打断 / 预测式返回收起：frac=1 严格等于 startRadius，零跳变。
      expect(
        computeMorphExitRadius(frac: 1.0, startRadius: 24.0, targetRadius: 6.0),
        24.0,
      );
      expect(
        computeMorphExitRadius(frac: 0.0, startRadius: 24.0, targetRadius: 6.0),
        6.0,
      );
    });

    test('computePageMorphOpenFrame：颜色前 40% 过渡，内容 15%–55% 淡入，压暗 22%', () {
      const origin = PageMorphAnchor(
        rect: Rect.fromLTWH(200, 640, 140, 52),
        backgroundColor: Colors.white,
        borderRadius: 26,
      );
      final f0 = computePageMorphOpenFrame(
        t: 0.0,
        origin: origin,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(f0.rect, origin.rect);
      expect(f0.radius, 26.0);
      expect(f0.pageContentOpacity, 0.0);
      expect(f0.anchorContentOpacity, 1.0);

      final f15 = computePageMorphOpenFrame(
        t: 0.15,
        origin: origin,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(f15.pageContentOpacity, 0.0);

      final f40 = computePageMorphOpenFrame(
        t: 0.40,
        origin: origin,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(f40.containerColor, const Color(0xFFF3F6FB));
      expect(f40.pageContentOpacity, inExclusiveRange(0.5, 0.7));

      final f55 = computePageMorphOpenFrame(
        t: 0.55,
        origin: origin,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(f55.pageContentOpacity, 1.0);

      final f100 = computePageMorphOpenFrame(
        t: 1.0,
        origin: origin,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(f100.rect, const Rect.fromLTWH(0, 0, 360, 800));
      expect(f100.radius, 0.0);
      expect(f100.scrimAlpha, closeTo(0.22, 0.001));
    });

    test('computePageMorphExitFrame：起点与落点不同时中途反向零跳变；落点消失缩小到 0.92 淡出',
        () {
      const origin = PageMorphAnchor(
        rect: Rect.fromLTWH(160, 620, 140, 52),
        backgroundColor: Colors.white,
        borderRadius: 26,
      );
      const plusTarget = PageMorphAnchor(
        rect: Rect.fromLTWH(253, 720, 56, 56),
        backgroundColor: Color(0xFF3568D4),
        borderRadius: 28,
        centerContent: true,
      );

      final openMid = computePageMorphOpenFrame(
        t: 0.45,
        origin: origin,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );

      // 在 t = 0.45 立刻切换为缩回 + 按钮：首帧矩形、圆角、透明度严格相等（零跳变）。
      final exitStart = computePageMorphExitFrame(
        t: 0.45,
        startProgress: 0.45,
        startRect: openMid.rect,
        startRadius: openMid.radius,
        startColor: openMid.containerColor,
        target: plusTarget,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(exitStart.rect, openMid.rect);
      expect(exitStart.radius, openMid.radius);
      expect(exitStart.pageContentOpacity, openMid.pageContentOpacity);

      final exitEnd = computePageMorphExitFrame(
        t: 0.0,
        startProgress: 0.45,
        startRect: openMid.rect,
        startRadius: openMid.radius,
        startColor: openMid.containerColor,
        target: plusTarget,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(exitEnd.rect, plusTarget.rect);
      expect(exitEnd.radius, plusTarget.borderRadius);

      // 落点消失：缩小到 0.92 并淡出到 0。
      final goneEnd = computePageMorphExitFrame(
        t: 0.0,
        startProgress: 1.0,
        startRect: const Rect.fromLTWH(0, 0, 360, 800),
        startRadius: 0.0,
        startColor: const Color(0xFFF3F6FB),
        target: null,
        screenSize: const Size(360, 800),
        pageBackgroundColor: const Color(0xFFF3F6FB),
        isDark: false,
      );
      expect(goneEnd.rect.width, closeTo(360 * 0.92, 0.5));
      expect(goneEnd.rect.height, closeTo(800 * 0.92, 0.5));
      expect(goneEnd.overallOpacity, 0.0);
    });

    test('computePageMorphExitFrame：全屏返回首尾阴影归零，中段抬起且落点平滑收敛', () {
      const target = PageMorphAnchor(
        rect: Rect.fromLTWH(16, 40, 140, 48),
        backgroundColor: Color(0xFFF3F6FB),
        borderRadius: 0,
      );
      for (final isDark in [false, true]) {
        final peakShadow = isDark ? 0.34 : 0.18;
        PageMorphFrame frameAt(double t, {double startProgress = 1.0}) {
          return computePageMorphExitFrame(
            t: t,
            startProgress: startProgress,
            startRect: const Rect.fromLTWH(0, 0, 360, 800),
            startRadius: 0.0,
            startColor: const Color(0xFFF3F6FB),
            target: target,
            screenSize: const Size(360, 800),
            pageBackgroundColor: const Color(0xFFF3F6FB),
            isDark: isDark,
          );
        }

        // 起点与静止全屏页的零阴影状态连续，终点与底层 AppBar 零阴影完全重合。
        expect(frameAt(1.0).shadowAlpha, 0.0);
        expect(frameAt(0.0).shadowAlpha, 0.0);
        // 中段容器抬升时保留完整投影。
        expect(frameAt(0.5).shadowAlpha, closeTo(peakShadow, 1e-6));
        // 落点前最后 20% 区间（t 从 0.2 递减到 0）阴影单调收敛归零，不残留末帧满值阴影。
        var prev = frameAt(0.2).shadowAlpha;
        expect(prev, greaterThan(0.0));
        for (var t = 0.18; t >= -0.001; t -= 0.02) {
          final next = frameAt(t < 0 ? 0.0 : t).shadowAlpha;
          expect(next, lessThanOrEqualTo(prev + 1e-9));
          prev = next;
        }
        // 中途打断反向的首帧（frac = 1）仍保持零跳变。
        expect(frameAt(0.5, startProgress: 0.5).shadowAlpha, 0.0);
      }
    });

    test('computePredictiveBackFrame：随手势缩放到 0.90 并出现 28 dp 圆角', () {
      final f0 = computePredictiveBackFrame(
        progress: 0.0,
        screenSize: const Size(360, 800),
        pageBackgroundColor: Colors.white,
        isDark: false,
      );
      expect(f0.rect, const Rect.fromLTWH(0, 0, 360, 800));
      expect(f0.radius, 0.0);

      final f1 = computePredictiveBackFrame(
        progress: 1.0,
        screenSize: const Size(360, 800),
        pageBackgroundColor: Colors.white,
        isDark: false,
        swipeEdge: SwipeEdge.left,
      );
      expect(f1.rect.width, closeTo(360 * 0.90, 0.5));
      expect(f1.rect.height, closeTo(800 * 0.90, 0.5));
      expect(f1.radius, closeTo(28.0, 0.1));
    });

    test('isRectVisibleInViewport 正确判断在屏与越界', () {
      const vp = Rect.fromLTWH(0, 80, 360, 640);
      expect(
        isRectVisibleInViewport(const Rect.fromLTWH(40, 200, 50, 100), vp),
        isTrue,
      );
      expect(
        isRectVisibleInViewport(const Rect.fromLTWH(-100, 200, 50, 100), vp),
        isFalse,
      );
      expect(
        isRectVisibleInViewport(const Rect.fromLTWH(40, 740, 50, 100), vp),
        isFalse,
      );
    });

    test('didCourseSlotChange 精确区分时段/周次变更与纯文案变更', () {
      const base = Course(
        id: 'c1',
        semesterId: 's1',
        name: '计算机网络',
        teacher: '李老师',
        location: 'D1422',
        dayOfWeek: 2,
        startSection: 3,
        endSection: 4,
        weeks: [1, 2, 3],
      );

      // 仅改课名/教师/教室/备注/颜色或调整周次顺序：格位未变。
      expect(
        didCourseSlotChange(
          initial: base,
          saved: base.copyWith(
            name: '计网进阶',
            teacher: '王老师',
            location: 'D1500',
            notes: '带教材',
            colorValue: 0xFF1F9D76,
            weeks: [3, 1, 2],
          ),
          fullWeek: false,
        ),
        isFalse,
      );

      // 普通课修改星期/起始节/结束节/周次：格位已变。
      expect(
        didCourseSlotChange(
          initial: base,
          saved: base.copyWith(dayOfWeek: 4),
          fullWeek: false,
        ),
        isTrue,
      );
      expect(
        didCourseSlotChange(
          initial: base,
          saved: base.copyWith(startSection: 5, endSection: 6),
          fullWeek: false,
        ),
        isTrue,
      );
      expect(
        didCourseSlotChange(
          initial: base,
          saved: base.copyWith(weeks: [1, 3, 4]),
          fullWeek: false,
        ),
        isTrue,
      );

      // 整周课：只关心 weeks 是否改变。
      expect(
        didCourseSlotChange(
          initial: base,
          saved: base.copyWith(name: '实训改名', dayOfWeek: 5),
          fullWeek: true,
        ),
        isFalse,
      );
      expect(
        didCourseSlotChange(
          initial: base,
          saved: base.copyWith(weeks: [2, 3]),
          fullWeek: true,
        ),
        isTrue,
      );
    });
  });

  group('页面生长转场与预测式返回集成测试', () {
    late db.AppDatabase database;
    final today = DateTime(2026, 9, 14);
    final semesterStart = DateTime(2026, 9, 7);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PageMorphCoordinator.resetForTest();
      database = db.AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      PageMorphCoordinator.resetForTest();
      await database.close();
    });

    Future<void> seed({
      bool withCourse = true,
      bool withFullWeek = false,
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
      if (withCourse) {
        await CourseRepository(database).upsert(
          const Course(
            id: 'c1',
            semesterId: 's1',
            name: '计算机网络',
            teacher: '李老师',
            location: 'D1422',
            dayOfWeek: 2,
            startSection: 3,
            endSection: 4,
            weeks: [1, 2, 3],
          ),
        );
      }
      if (withFullWeek) {
        await FullWeekCourseRepository(database).save(
          const FullWeekCourse(
            id: 'fw1',
            semesterId: 's1',
            name: '专业实习',
            weeks: [2],
          ),
        );
      }
    }

    Future<({GoRouter router, List<Route<dynamic>> pushed})> pumpApp(
      WidgetTester tester, {
      bool disableAnimations = false,
    }) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final pushed = <Route<dynamic>>[];
      final observer = _RecordingNavigatorObserver(pushed);

      final router = GoRouter(
        initialLocation: '/',
        observers: [observer],
        routes: [
          GoRoute(
            path: '/',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: ScheduleScreen(now: () => today),
            ),
          ),
          GoRoute(
            path: '/course/edit',
            pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
              state: state,
              child: CourseEditScreen(
                courseId: state.extra is String ? state.extra as String : null,
              ),
            ),
          ),
          GoRoute(
            path: '/import',
            pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
              state: state,
              child: const ImportScreen(),
            ),
          ),
          GoRoute(
            path: '/import/guide',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const CourseCaptureGuideScreen(),
            ),
          ),
          GoRoute(
            path: '/import/webview',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const Scaffold(body: Text('教务导入占位页')),
            ),
          ),
          GoRoute(
            path: '/settings',
            pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
              state: state,
              child: const SettingsScreen(),
            ),
          ),
          GoRoute(
            path: '/semester',
            pageBuilder: (_, state) => MaterialPage<void>(
              key: state.pageKey,
              child: const SemesterScreen(),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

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
            data: MediaQueryData(
              size: const Size(360, 800),
              disableAnimations: disableAnimations,
            ),
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 15 && find.byType(WeekView).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pumpAndSettle();
      }
      return (router: router, pushed: pushed);
    }

    Future<bool> sendBackGesture(
      WidgetTester tester,
      String method, [
      Map<String, Object?>? args,
    ]) async {
      final data = const StandardMethodCodec().encodeMethodCall(
        MethodCall(method, args),
      );
      ByteData? reply;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        SystemChannels.backGesture.name,
        data,
        (ByteData? response) => reply = response,
      );
      if (reply == null) return false;
      final decoded = const StandardMethodCodec().decodeEnvelope(reply!);
      return decoded == true;
    }

    testWidgets('标题菜单「手动添加」与「文件导入」从胶囊长出、缩回标题菜单，且 SnapshotWidget 动时开静时关',
        (tester) async {
      await tester.runAsync(() => seed());
      final app = await pumpApp(tester);

      final titleMenuRect =
          tester.getRect(find.byKey(const Key('schedule-week-menu')));
      final realTitle = find.descendant(
        of: find.byKey(const Key('schedule-week-menu'), skipOffstage: false),
        matching: find.byKey(const Key('schedule-week-title-text'), skipOffstage: false),
        skipOffstage: false,
      );
      final titleTextRectBefore = tester.getRect(realTitle);
      final scheduleAppBar = find.ancestor(
        of: find.byKey(const Key('schedule-week-menu'), skipOffstage: false),
        matching: find.byType(AppBar, skipOffstage: false),
      );
      final appBarBg = tester
          .widget<Material>(
            find.descendant(of: scheduleAppBar, matching: find.byType(Material)).first,
          )
          .color!;
      void expectAppBarBgColor(Color color) {
        expect(color.a, closeTo(appBarBg.a, 0.002));
        expect(color.r, closeTo(appBarBg.r, 0.002));
        expect(color.g, closeTo(appBarBg.g, 0.002));
        expect(color.b, closeTo(appBarBg.b, 0.002));
      }

      // 1. 标题菜单 -> 手动添加 -> /course/edit
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      final pillRect = tester.getRect(
        find.ancestor(
          of: find.text('手动添加'),
          matching: find.byType(Container),
        ).first,
      );

      await tester.tap(find.text('手动添加'));
      // 起页项 0 ms 交棒推入 /course/edit。
      for (var i = 0; i < 20 && app.pushed.whereType<MorphPageRoute<void>>().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      final morphRoute = app.pushed.last;
      expect(morphRoute, isA<MorphPageRoute<void>>());
      final typed = morphRoute as MorphPageRoute<void>;
      expect((typed.spec.origin.rect.center - pillRect.center).distance, lessThan(4.0));

      // 打开动画中段：SnapshotWidget 存在且开启快照缓存。
      await tester.pump(const Duration(milliseconds: 64));
      final snapshotMid = tester.widget<SnapshotWidget>(
        find.byKey(const Key('page-morph-snapshot')),
      );
      expect(snapshotMid.controller.allowSnapshotting, isTrue);

      // 完全静止后：关闭快照缓存恢复实时交互，零残留 Ticker。
      await tester.pumpAndSettle();
      final snapshotSettled = tester.widget<SnapshotWidget>(
        find.byKey(const Key('page-morph-snapshot')),
      );
      expect(snapshotSettled.controller.allowSnapshotting, isFalse);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(find.text('添加课程'), findsOneWidget);

      // 返回时缩回左上角标题菜单触发器（「第 N 周」标题区域）。
      final returnAnchor = typed.spec.resolveReturnTarget();
      expect(returnAnchor, isNotNull);
      expect(
        (returnAnchor!.rect.center - titleMenuRect.center).distance,
        lessThan(2.0),
      );
      expect(returnAnchor.rect.width, closeTo(titleMenuRect.width, 0.5));
      expect(returnAnchor.rect.height, closeTo(titleMenuRect.height, 0.5));
      // 落点贴合纯文字标题块：无胶囊圆角、背景与真实 AppBar 完全一致且带真实标题内容。
      expect(returnAnchor.borderRadius, 0.0);
      expect(returnAnchor.centerContent, isFalse);
      expect(returnAnchor.contentBuilder, isNotNull);
      expectAppBarBgColor(returnAnchor.backgroundColor);
      expectAppBarBgColor(
        Theme.of(tester.element(scheduleAppBar)).scaffoldBackgroundColor,
      );

      // 纯几何终帧（t=0）：容器缩回锚点矩形，页面内容已全淡出，标题锚点内容完全不透明。
      final endFrame = computePageMorphExitFrame(
        t: 0.0,
        startProgress: 1.0,
        startRect: Offset.zero & const Size(360, 800),
        startRadius: 0.0,
        startColor: returnAnchor.backgroundColor,
        target: returnAnchor,
        screenSize: const Size(360, 800),
        pageBackgroundColor:
            Theme.of(tester.element(scheduleAppBar)).scaffoldBackgroundColor,
        isDark: false,
      );
      expect(endFrame.rect, returnAnchor.rect);
      expect(endFrame.pageContentOpacity, 0.0);
      expect(endFrame.anchorContentOpacity, 1.0);
      expect(endFrame.shadowAlpha, 0.0);
      expectAppBarBgColor(endFrame.containerColor);

      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 16));
      final snapshotClosing = tester.widget<SnapshotWidget>(
        find.byKey(const Key('page-morph-snapshot')),
      );
      expect(snapshotClosing.controller.allowSnapshotting, isTrue);

      // 退出中段：容器从全屏持续缩向标题菜单。
      final closingStartRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      await tester.pump(const Duration(milliseconds: 64));
      final closingMidRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(closingMidRect.width, lessThan(closingStartRect.width));
      expect(closingMidRect.width, lessThan(350.0));
      expect(
        (closingMidRect.center - titleMenuRect.center).distance,
        lessThan((closingStartRect.center - titleMenuRect.center).distance),
      );

      // 退出末段逐帧（8 ms 步长）验证：渲染的是真实标题内容而非空白菜单胶囊块，
      // 容器底色始终等于 AppBar 背景，且锚点标题高不透明度时与底层真实标题 1:1 重合。
      final morphContainer = find.byKey(const Key('page-morph-container'));
      var sawAnchorContent = false;
      var highOpacityFrames = 0;
      var minCenterDistance = double.infinity;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 8));
        if (morphContainer.evaluate().isEmpty) break;
        final morphTitle = find.descendant(
          of: morphContainer,
          matching: find.byKey(const Key('schedule-week-title-text')),
        );
        if (morphTitle.evaluate().isEmpty) continue;
        sawAnchorContent = true;

        final containerFill = tester.widget<ColoredBox>(
          find.descendant(of: morphContainer, matching: find.byType(ColoredBox)).first,
        );
        expectAppBarBgColor(containerFill.color);

        final anchorOpacity = tester
            .widget<Opacity>(
              find.ancestor(of: morphTitle, matching: find.byType(Opacity)).first,
            )
            .opacity;
        if (anchorOpacity > 0.9) {
          highOpacityFrames++;
          final distance =
              (tester.getRect(morphTitle).center - tester.getRect(realTitle).center)
                  .distance;
          if (distance < minCenterDistance) minCenterDistance = distance;
        }
      }

      expect(sawAnchorContent, isTrue, reason: '退出末段必须渲染标题锚点内容，不得只剩空白底色块');
      expect(highOpacityFrames, greaterThan(0), reason: '必须覆盖到锚点标题高不透明度帧');
      expect(
        minCenterDistance,
        lessThan(1.0),
        reason: '退出末段锚点标题必须与底层真实标题位置 1:1 对齐（实测最近 $minCenterDistance dp）',
      );

      await tester.pumpAndSettle();
      expect(find.text('添加课程'), findsNothing);
      expect(find.text('第 2 周'), findsOneWidget);
      expect(
        (tester.getRect(realTitle).topLeft - titleTextRectBefore.topLeft).distance,
        lessThan(0.1),
      );

      // 2. 标题菜单 -> 文件导入 -> /import 同样走 MorphPageRoute 并缩回标题菜单。
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      final filePillRect = tester.getRect(
        find.ancestor(
          of: find.text('文件导入'),
          matching: find.byType(Container),
        ).first,
      );
      await tester.tap(find.text('文件导入'));
      await tester.pumpAndSettle();
      expect(app.pushed.last, isA<MorphPageRoute<void>>());
      final fileRoute = app.pushed.last as MorphPageRoute<void>;
      expect(
        (fileRoute.spec.origin.rect.center - filePillRect.center).distance,
        lessThan(4.0),
      );
      final fileReturn = fileRoute.spec.resolveReturnTarget();
      expect(fileReturn, isNotNull);
      expect(
        (fileReturn!.rect.center - titleMenuRect.center).distance,
        lessThan(2.0),
      );
      expect(fileReturn.contentBuilder, isNotNull);
      expect(fileReturn.borderRadius, 0.0);
      expectAppBarBgColor(fileReturn.backgroundColor);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('第 2 周'), findsOneWidget);

      // 3. 标题菜单 -> 教务系统导入 -> /import/webview 不参与页面生长，保持平台默认 MaterialPage。
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('教务系统导入'));
      await tester.pumpAndSettle();
      expect(app.pushed.last, isNot(isA<MorphPageRoute<void>>()));
      expect(app.pushed.last.settings, isA<MaterialPage<void>>());
      expect(find.text('教务导入占位页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('打开到一半（标题胶囊长出）按返回键从实时矩形平滑缩向标题菜单，零跳变',
        (tester) async {
      await tester.runAsync(() => seed());
      final app = await pumpApp(tester);

      final titleMenuRect =
          tester.getRect(find.byKey(const Key('schedule-week-menu')));

      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动添加'));

      for (var i = 0; i < 20 && app.pushed.whereType<MorphPageRoute<void>>().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 64));

      final midRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(midRect.width, greaterThan(150));
      expect(midRect.width, lessThan(350));

      // 打开途中按返回：紧接下一帧无跳变，并缩向标题菜单。
      await tester.binding.handlePopRoute();
      await tester.pump();
      final afterBack =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect((afterBack.width - midRect.width).abs(), lessThan(4.0));
      expect((afterBack.center - midRect.center).distance, lessThan(4.0));

      // 反向退出中段持续朝标题菜单落点收缩。
      await tester.pump(const Duration(milliseconds: 64));
      final exitMidRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(exitMidRect.width, lessThan(afterBack.width));
      expect(
        (exitMidRect.center - titleMenuRect.center).distance,
        lessThan((midRect.center - titleMenuRect.center).distance),
      );

      await tester.pumpAndSettle();
      expect(find.text('添加课程'), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('详情内「编辑课程」无闪烁衔接生长，返回缩回网格课程卡片；长按胶囊编辑也缩回课程卡片',
        (tester) async {
      await tester.runAsync(() => seed());
      final app = await pumpApp(tester);

      final cardRect = tester.getRect(find.byType(CourseCard).first);

      // 1. 卡片 -> 详情 -> 编辑课程
      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      final detailRect =
          tester.getRect(find.byKey(const Key('course-detail-card')));

      await tester.tap(find.text('编辑课程'));
      await tester.pump();
      // 详情层瞬间移除，不与编辑页重叠。
      expect(find.byKey(const Key('course-detail-card')), findsNothing);
      await tester.pumpAndSettle();

      final editRoute = app.pushed.last as MorphPageRoute<void>;
      expect(
        (editRoute.spec.origin.rect.center - detailRect.center).distance,
        lessThan(2.0),
      );
      expect(editRoute.spec.origin.borderRadius, closeTo(24.0, 0.5));
      expect(find.text('编辑课程'), findsOneWidget);

      final returnAnchor = editRoute.spec.resolveReturnTarget();
      expect(returnAnchor, isNotNull);
      expect(
        (returnAnchor!.rect.center - cardRect.center).distance,
        lessThan(2.0),
      );
      expect(returnAnchor.borderRadius, 6.0);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // 2. 长按课程卡片 -> 胶囊「复制课程」 -> 缩回课程卡片。
      await tester.longPress(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('复制课程'));
      await tester.pumpAndSettle();

      final copyRoute = app.pushed.last as MorphPageRoute<void>;
      expect(copyRoute.spec.origin.borderRadius, closeTo(26.0, 0.5));
      final copyReturn = copyRoute.spec.resolveReturnTarget();
      expect(copyReturn, isNotNull);
      expect(
        (copyReturn!.rect.center - cardRect.center).distance,
        lessThan(2.0),
      );
      expect(copyReturn.borderRadius, 6.0);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('整周课详情点击「编辑课程」生长并在返回时缩回全天行色条', (tester) async {
      await tester.runAsync(() => seed(withFullWeek: true));
      final app = await pumpApp(tester);

      final barRect = tester.getRect(find.byKey(const ValueKey('all-day-fw1')));
      await tester.tap(find.text('专业实习 · 整周'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();

      final route = app.pushed.last as MorphPageRoute<void>;
      final ret = route.spec.resolveReturnTarget();
      expect(ret, isNotNull);
      expect((ret!.rect.center - barRect.center).distance, lessThan(4.0));
      expect(ret.borderRadius, 6.0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('设置图标按钮生长并缩回设置图标，二级页再进「学期管理」保持默认转场',
        (tester) async {
      await tester.runAsync(() => seed());
      final app = await pumpApp(tester);

      final settingsRect = tester.getRect(find.byTooltip('设置'));
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();

      final settingsRoute = app.pushed.last as MorphPageRoute<void>;
      expect(
        (settingsRoute.spec.origin.rect.center - settingsRect.center).distance,
        lessThan(2.0),
      );
      expect(
        (settingsRoute.spec.resolveReturnTarget()!.rect.center -
                settingsRect.center)
            .distance,
        lessThan(2.0),
      );

      // 从设置页继续进入学期管理：使用平台默认 MaterialPage。
      app.router.push('/semester');
      await tester.pumpAndSettle();
      expect(app.pushed.last.settings, isA<MaterialPage<void>>());
      expect(app.pushed.last, isNot(isA<MorphPageRoute<void>>()));
      expect(tester.takeException(), isNull);
    });

    testWidgets('空课表「导入课表」按钮生长并返回，若期间已导入课程使按钮消失则缩小 0.92 淡出；「从教务导入」走默认转场',
        (tester) async {
      await tester.runAsync(() => seed(withCourse: false));
      final app = await pumpApp(tester);

      final importBtnRect = tester.getRect(find.text('导入课表'));
      await tester.tap(find.text('导入课表'));
      await tester.pumpAndSettle();

      final importRoute = app.pushed.last as MorphPageRoute<void>;
      expect(
        (importRoute.spec.origin.rect.center - importBtnRect.center).distance,
        lessThan(20.0),
      );

      // 模拟期间已导入课程，空状态按钮消失 -> resolveReturnTarget 返回 null，退化为 0.92 淡出。
      await tester.runAsync(
        () => CourseRepository(database).upsert(
          const Course(
            id: 'added',
            semesterId: 's1',
            name: '新导入课',
            dayOfWeek: 1,
            startSection: 1,
            endSection: 2,
            weeks: [2],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final fadingRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      // 落点消失退化为居中微缩，中心接近屏幕中心而非左上角。
      expect((fadingRect.center - const Offset(180, 400)).distance, lessThan(2.0));
      expect(fadingRect.width, lessThan(360));
      expect(fadingRect.width, greaterThan(360 * 0.90));
      await tester.pumpAndSettle();

      // 重置空课表验证「从教务导入」不参与页面生长。
      await tester.runAsync(() => CourseRepository(database).delete('added'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从教务导入'));
      await tester.pumpAndSettle();
      expect(app.pushed.last.settings, isA<MaterialPage<void>>());
      expect(app.pushed.last, isNot(isA<MorphPageRoute<void>>()));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Android 14+ 预测式返回：手势缩放 0.9 并出圆角、取消弹回、提交无缝缩回落点',
        (tester) async {
      await tester.runAsync(() => seed());
      await pumpApp(tester);

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();

      // 1. 开始预测式返回并推进到 progress = 0.8。
      final started = await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      expect(started, isTrue);
      await tester.pump();

      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [120.0, 400.0],
        'progress': 0.8,
        'swipeEdge': 0,
      });
      await tester.pump();

      final shrunk =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(shrunk.width, closeTo(360 * (1.0 - 0.1 * 0.8), 1.0));
      expect(
        tester
            .widget<SnapshotWidget>(find.byKey(const Key('page-morph-snapshot')))
            .controller
            .allowSnapshotting,
        isTrue,
      );

      // 2. 取消手势：弹回全屏并关闭快照。
      await sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const Key('page-morph-container'))),
        const Rect.fromLTWH(0, 0, 360, 800),
      );
      expect(
        tester
            .widget<SnapshotWidget>(find.byKey(const Key('page-morph-snapshot')))
            .controller
            .allowSnapshotting,
        isFalse,
      );

      // 3. 再次开始并推到 progress = 1.0 后提交：从缩小矩形无缝继续缩回设置图标（零跳变）。
      await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [160.0, 400.0],
        'progress': 1.0,
        'swipeEdge': 0,
      });
      await tester.pump();

      final beforeCommit =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(beforeCommit.width, closeTo(360 * 0.90, 1.0));

      await sendBackGesture(tester, 'commitBackGesture');
      await tester.pump();
      final rightAfterCommit =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(
        (rightAfterCommit.width - beforeCommit.width).abs(),
        lessThan(4.0),
      );
      expect(
        (rightAfterCommit.center - beforeCommit.center).distance,
        lessThan(4.0),
      );

      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CourseEditScreen 有未保存修改时预测式返回尊重 PopScope，不绕过未保存确认弹窗',
        (tester) async {
      await tester.runAsync(() => seed());
      await pumpApp(tester);

      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动添加'));
      await tester.pumpAndSettle();

      // 输入课程名使表单变脏（PopScope.canPop == false）。
      await tester.enterText(find.byType(TextField).first, '未保存课程');
      await tester.pumpAndSettle();

      // startBackGesture 必须返回 false（不强行拦截预测式返回动画）。
      final started = await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      expect(started, isFalse);

      // 提交后走普通返回并弹出「放弃修改？」确认框。
      await sendBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('放弃修改？'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('减少动画模式下页面生长路由平稳淡入淡出且无残留 Ticker', (tester) async {
      await tester.runAsync(() => seed());
      await pumpApp(tester, disableAnimations: true);

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('真实 CourseEditScreen 删除课程后自动 pop 退化为 0.92 居中淡出',
        (tester) async {
      await tester.runAsync(() => seed());
      await pumpApp(tester);

      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();

      final formScrollable = find
          .descendant(
            of: find.byType(CourseFormBody),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('删除课程'),
        240,
        scrollable: formScrollable,
      );
      await tester.tap(find.text('删除课程'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));

      final closingRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      // 旧卡片落点已被显式失效，退出保持居中微缩（0.92），绝不飞向已删旧卡片。
      expect(
        (closingRect.center - const Offset(180, 400)).distance,
        lessThan(2.0),
      );
      expect(closingRect.width, lessThan(360.0));
      expect(closingRect.width, greaterThan(360.0 * 0.91));

      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsNothing);
      expect(find.byType(CourseCard), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '真实 CourseEditScreen 改星期或改周次保存后退化 0.92 淡出；仅改课名保存仍缩回原卡片',
        (tester) async {
      await tester.runAsync(() => seed());
      await pumpApp(tester);

      final initialCardRect = tester.getRect(find.byType(CourseCard).first);

      // 1. 仅修改课程名并保存：未改时段/周次，退出仍缩向原卡片。
      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '计算机网络（新版）');
      await tester.pump();
      await tester.tap(find.byTooltip('保存'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));

      final shrinkToCard =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(shrinkToCard.width, lessThan(360.0 * 0.85));
      expect(
        (shrinkToCard.center - initialCardRect.center).distance,
        lessThan((const Offset(180, 400) - initialCardRect.center).distance),
      );
      await tester.pumpAndSettle();

      // 2. 修改星期（周二 -> 周三）并保存：旧卡片落点失效，退出走 0.92 居中淡出。
      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();

      final dayFormScrollable = find
          .descendant(
            of: find.byType(CourseFormBody),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('周三'),
        200,
        scrollable: dayFormScrollable,
      );
      await tester.tap(find.text('周三'));
      await tester.pump();
      await tester.tap(find.byTooltip('保存'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));

      final dayChangedRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(
        (dayChangedRect.center - const Offset(180, 400)).distance,
        lessThan(2.0),
      );
      expect(dayChangedRect.width, lessThan(360.0));
      expect(dayChangedRect.width, greaterThan(360.0 * 0.91));
      await tester.pumpAndSettle();

      // 3. 修改周次（取消第 2 周、勾选第 4 周）并保存：退出走 0.92 居中淡出。
      await tester.tap(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();

      final weeksFormScrollable = find
          .descendant(
            of: find.byType(CourseFormBody),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.text('卡片颜色'),
        200,
        scrollable: weeksFormScrollable,
      );
      await tester.tap(
        find.ancestor(
          of: find.descendant(
            of: find.byKey(const Key('course-edit-weeks-wrap')),
            matching: find.text('2'),
          ),
          matching: find.byType(FilterChip),
        ),
      );
      await tester.pump();
      await tester.tap(find.byTooltip('保存'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 40)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 64));

      final weeksChangedRect =
          tester.getRect(find.byKey(const Key('page-morph-container')));
      expect(
        (weeksChangedRect.center - const Offset(180, 400)).distance,
        lessThan(2.0),
      );
      expect(weeksChangedRect.width, lessThan(360.0));
      expect(weeksChangedRect.width, greaterThan(360.0 * 0.91));

      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsNothing);
      // 第 2 周已被取消勾选，本周网格中不再出现该课程卡片。
      expect(find.byType(CourseCard), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        '预测式返回竞态回归：取消回弹途中二次起手势（取消/提交）、上层弹窗时 commit 与回弹途中程序 pop 均无断言崩溃',
        (tester) async {
      await tester.runAsync(() => seed());
      final app = await pumpApp(tester);

      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();

      // 路由级语义隔离（Std #7）。
      final routeSemantics = tester.widgetList<Semantics>(
        find.ancestor(
          of: find.byType(SettingsScreen),
          matching: find.byType(Semantics),
        ),
      );
      expect(
        routeSemantics.any(
          (s) => s.properties.scopesRoute == true && s.explicitChildNodes,
        ),
        isTrue,
      );

      // 1. 取消回弹途中二次起手势 -> 再取消：不重复调 didStopUserGesture，最终满屏停稳。
      await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [120.0, 400.0],
        'progress': 0.7,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'cancelBackGesture');
      await tester.pump(const Duration(milliseconds: 32));

      final restarted = await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      expect(restarted, isTrue);
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [140.0, 400.0],
        'progress': 0.8,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const Key('page-morph-container'))),
        const Rect.fromLTWH(0, 0, 360, 800),
      );
      expect(
        tester
            .widget<SnapshotWidget>(find.byKey(const Key('page-morph-snapshot')))
            .controller
            .allowSnapshotting,
        isFalse,
      );

      // 2. 取消回弹途中二次起手势 -> 提交：无缝退场不抛断言错误。
      await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [120.0, 400.0],
        'progress': 0.7,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'cancelBackGesture');
      await tester.pump(const Duration(milliseconds: 32));
      await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [150.0, 400.0],
        'progress': 0.9,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // 3. 上层已有弹窗时收到 commitBackGesture：中止底层预测式返回，不锁死快照。
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [100.0, 400.0],
        'progress': 0.6,
        'swipeEdge': 0,
      });
      await tester.pump();

      final settingsCtx = tester.element(find.byType(SettingsScreen));
      showDialog<void>(
        context: settingsCtx,
        builder: (_) => const AlertDialog(title: Text('上层临时弹窗')),
      );
      await tester.pumpAndSettle();
      expect(find.text('上层临时弹窗'), findsOneWidget);

      await sendBackGesture(tester, 'commitBackGesture');
      await tester.pump();
      // 底层路由中止了手势：弹窗关闭后设置页恢复满屏且关闭快照。
      Navigator.of(settingsCtx).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(
        tester.getRect(find.byKey(const Key('page-morph-container'))),
        const Rect.fromLTWH(0, 0, 360, 800),
      );
      expect(
        tester
            .widget<SnapshotWidget>(find.byKey(const Key('page-morph-snapshot')))
            .controller
            .allowSnapshotting,
        isFalse,
      );

      // 4. 取消回弹途中程序调用 router.pop()：立即接管退场不被回弹劫持。
      await sendBackGesture(tester, 'startBackGesture', {
        'touchOffset': [12.0, 400.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'updateBackGestureProgress', {
        'touchOffset': [100.0, 400.0],
        'progress': 0.6,
        'swipeEdge': 0,
      });
      await tester.pump();
      await sendBackGesture(tester, 'cancelBackGesture');
      await tester.pump(const Duration(milliseconds: 32));
      app.router.pop();
      await tester.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('搜索入口位于静态模糊与锚点作用域内：搜索打开详情带静态模糊，点编辑返回缩回对应网格卡片',
        (tester) async {
      await tester.runAsync(() => seed());
      final app = await pumpApp(tester);

      final cardRect = tester.getRect(find.byType(CourseCard).first);

      await tester.tap(find.byTooltip('搜索课程'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '计算机');
      await tester.pumpAndSettle();
      await tester.tap(find.text('计算机网络').last);
      await tester.pumpAndSettle();

      // 搜索结果详情位于 StaticBlurBackdropHost 内，能够捕获静态模糊底图。
      expect(find.byKey(const Key('course-detail-card')), findsOneWidget);
      expect(find.byKey(const Key('static-blur-backdrop-image')), findsOneWidget);

      // 从搜索详情进入编辑课程，返回落点准确解析到对应网格卡片。
      await tester.tap(find.text('编辑课程'));
      await tester.pumpAndSettle();
      final editRoute = app.pushed.last as MorphPageRoute<void>;
      final ret = editRoute.spec.resolveReturnTarget();
      expect(ret, isNotNull);
      expect((ret!.rect.center - cardRect.center).distance, lessThan(2.0));
      expect(ret.borderRadius, 6.0);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'growsIntoPage 交棒起页（标题周菜单与课程卡片长按）：16/32/64 ms 帧 MorphPageRoute 恒定绘制在胶囊菜单层之上，无双影叠加且打断/静止零残留',
        (tester) async {
      await tester.runAsync(() => seed());
      await pumpApp(tester);

      int overlayPaintOrderIndex(Finder target) {
        final theater = tester.renderObject(find.byType(Overlay).first);
        final children = <RenderObject>[];
        theater.visitChildren(children.add);

        RenderObject? node = tester.renderObject(target);
        while (node != null && !identical(node.parent, theater)) {
          node = node.parent;
        }
        expect(node, isNotNull, reason: '目标节点必须位于根 Overlay 下');
        return children.indexOf(node!);
      }

      // 1. 标题周菜单 -> 手动添加：首帧即交棒推入 MorphPageRoute，并在 16/32/64 ms 帧校验新页恒定高于胶囊菜单层且底层标题不双影。
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动添加'));
      await tester.pump();

      var observedCoexistence = false;
      for (final step in const [16, 16, 32]) {
        await tester.pump(Duration(milliseconds: step));
        expect(find.byKey(const Key('page-morph-container')), findsOneWidget);
        if (find.byKey(const Key('glass-pill-menu-overlay')).evaluate().isNotEmpty) {
          observedCoexistence = true;
          final morphIdx =
              overlayPaintOrderIndex(find.byKey(const Key('page-morph-container')));
          final menuIdx =
              overlayPaintOrderIndex(find.byKey(const Key('glass-pill-menu-overlay')));
          expect(
            morphIdx,
            greaterThan(menuIdx),
            reason: '生长中的 MorphPageRoute 必须绘制在收起中的胶囊菜单与模糊底图之上',
          );
          // 底层标题保持占位直至菜单浮层真正摘除，屏幕上仅存在一份标题文字（无双影叠加），且全程无加号图标。
          expect(find.text('第 2 周'), findsOneWidget);
          expect(find.byIcon(Icons.add_rounded), findsNothing);
        }
      }
      expect(observedCoexistence, isTrue, reason: '应真实覆盖到菜单收尾与新页生长共存的帧');

      // 64 ms 中途按返回键打断：干净退回且无残留菜单/Ticker。
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsNothing);
      expect(find.byKey(const Key('glass-pill-menu-overlay')), findsNothing);
      expect(find.text('第 2 周'), findsOneWidget);
      expect(find.byIcon(Icons.add_rounded), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);

      // 再次标题周菜单 -> 手动添加并完全展开静止：菜单静默摘除，不误弹新页。
      await tester.tap(find.byKey(const Key('schedule-week-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('手动添加'));
      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsOneWidget);
      expect(find.byKey(const Key('glass-pill-menu-overlay')), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // 2. 长按课程卡片 -> 编辑课程：首帧即交棒推入 MorphPageRoute，并在 16/32/64 ms 帧校验新页恒定高于菜单层且底层卡片不双影。
      await tester.longPress(find.byType(CourseCard).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑课程'));
      await tester.pump();

      var observedCardCoexistence = false;
      for (final step in const [16, 16, 32]) {
        await tester.pump(Duration(milliseconds: step));
        expect(find.byKey(const Key('page-morph-container')), findsOneWidget);
        if (find.byKey(const Key('glass-pill-menu-overlay')).evaluate().isNotEmpty) {
          observedCardCoexistence = true;
          final morphIdx =
              overlayPaintOrderIndex(find.byKey(const Key('page-morph-container')));
          final menuIdx =
              overlayPaintOrderIndex(find.byKey(const Key('glass-pill-menu-overlay')));
          expect(
            morphIdx,
            greaterThan(menuIdx),
            reason: '卡片长按起页时 MorphPageRoute 必须绘制在胶囊菜单与模糊层之上',
          );
          // 底层网格卡片保持隐藏（SizedBox.shrink）直至菜单浮层真正摘除，全屏仅存浮起副本（无双影叠加）。
          expect(
            find.descendant(
              of: find.byType(WeekView),
              matching: find.byType(CourseCard),
            ),
            findsNothing,
          );
          expect(find.byType(CourseCard), findsOneWidget);
        }
      }
      expect(observedCardCoexistence, isTrue);

      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsOneWidget);
      expect(find.byKey(const Key('glass-pill-menu-overlay')), findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(CourseEditScreen), findsNothing);
      expect(
        find.descendant(
          of: find.byType(WeekView),
          matching: find.byType(CourseCard),
        ),
        findsOneWidget,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}

class _RecordingNavigatorObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushed;
  _RecordingNavigatorObserver(this.pushed);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }
}
