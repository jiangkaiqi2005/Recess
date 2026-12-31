import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/presentation/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;
  final haptics = <String>[];
  final now = DateTime(2026, 9, 23, 10, 20);
  final today = DateTime(now.year, now.month, now.day);
  final semesterStart =
      today.subtract(Duration(days: today.weekday - 1 + 7 * 2));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PageMorphCoordinator.resetForTest();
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
    PageMorphCoordinator.resetForTest();
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, null);
    await database.close();
  });

  Future<({GoRouter router, List<Route<dynamic>> pushed})> pumpSchedule(
    WidgetTester tester, {
    LiquidGlassCapability? capability,
    ThemeData? theme,
    bool highContrast = false,
  }) async {
    AppHaptics.clock = tester.binding.clock.now;
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(720, 1600);
    addTearDown(tester.view.reset);

    final repo = SemesterRepository(database);
    await tester.runAsync(() async {
      await repo.upsert(Semester(
        id: 'sem-top-glass',
        name: '顶栏液态玻璃测试学期',
        startDate: semesterStart,
        totalWeeks: 18,
      ));
      await repo.setActive('sem-top-glass');
    });

    const courses = [
      Course(
        id: 'c-math',
        semesterId: 'sem-top-glass',
        name: '高等数学',
        dayOfWeek: 3,
        startSection: 1,
        endSection: 2,
        weeks: [3],
      ),
    ];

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
          path: '/settings',
          pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
            state: state,
            child: const SettingsScreen(),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    Widget app = MaterialApp.router(
      theme: theme ?? AppTheme.light,
      routerConfig: router,
    );
    if (highContrast) {
      app = MediaQuery(
        data: const MediaQueryData(highContrast: true),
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
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          selectedWeekProvider.overrideWith(
            (ref) => SelectedWeekNotifier(ref, now: () => today),
          ),
          scheduleCoursesProvider.overrideWith((_) => Stream.value(courses)),
          scheduleFullWeekCoursesProvider.overrideWith(
            (_) => Stream.value(const []),
          ),
        ],
        child: app,
      ),
    );
    await tester.pumpAndSettle();
    return (router: router, pushed: pushed);
  }

  testWidgets(
      '顶栏右侧胶囊挂载统一 LiquidGlassSurface(capsule)，在浅深主题下正确响应三档渲染模式并保持图标清晰与零静止 Ticker',
      (tester) async {
    final capsule = find.byKey(const Key('schedule-top-actions-capsule'));
    final capsuleGlass = find.descendant(
      of: capsule,
      matching: find.byType(LiquidGlassSurface),
    );
    final capsuleBackdrop = find.descendant(
      of: capsule,
      matching: find.byType(BackdropFilter),
    );

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      // 1. liquidShader 档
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

      final appBar = tester.widget<AppBar>(find.byType(AppBar));
      expect(appBar.automaticallyImplyLeading, isFalse);
      expect(capsule, findsOneWidget);
      expect(tester.getSize(capsule).height, 44.0);
      expect(capsuleGlass, findsOneWidget);
      expect(
        tester.widget<LiquidGlassSurface>(capsuleGlass).variant,
        LiquidGlassVariant.capsule,
      );
      expect(
        LiquidGlassSurface.resolveModeOf(
          tester.element(capsuleGlass),
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.liquidShader,
      );

      final capsuleRect = tester.getRect(capsule);
      final topFrames = shaderFrames.where(
        (f) => (f.globalPhysicalRect.top - capsuleRect.top * 2.0).abs() < 2.0,
      );
      expect(topFrames, isNotEmpty);
      final topFrame = topFrames.last;
      expect(topFrame.globalPhysicalRect.height, closeTo(44.0 * 2.0, 1.0));
      expect(topFrame.physicalRadius, closeTo(22.0 * 2.0, 1.0));
      expect(topFrame.brightness, theme.brightness);

      final searchIcon = tester.widget<Icon>(find.byIcon(Icons.search_rounded));
      final settingsIcon =
          tester.widget<Icon>(find.byIcon(Icons.settings_outlined));
      expect(searchIcon.color, theme.colorScheme.onSurface);
      expect(settingsIcon.color, theme.colorScheme.onSurface);
      expect(searchIcon.shadows, isNotEmpty);
      expect(settingsIcon.shadows, isNotEmpty);
      expect(
        find.descendant(
          of: find.byType(WeekView),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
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
      expect(
        LiquidGlassSurface.resolveModeOf(
          tester.element(capsuleGlass),
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.frostedFallback,
      );
      expect(capsuleBackdrop, findsOneWidget);
      expect(tester.widget<BackdropFilter>(capsuleBackdrop).enabled, isTrue);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.settings_outlined)).shadows,
        isNotEmpty,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);

      // 3. accessibilitySolid 档（reduceTransparency 与系统 highContrast）
      await pumpSchedule(
        tester,
        theme: theme,
        capability: const LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          reduceTransparency: true,
        ),
      );
      expect(
        LiquidGlassSurface.resolveModeOf(
          tester.element(capsuleGlass),
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.accessibilitySolid,
      );
      expect(capsuleBackdrop, findsNothing);
      expect(
        tester.widget<Icon>(find.byIcon(Icons.settings_outlined)).shadows,
        isNull,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);

      await pumpSchedule(tester, theme: theme, highContrast: true);
      expect(
        LiquidGlassSurface.resolveModeOf(
          tester.element(capsuleGlass),
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.accessibilitySolid,
      );
      expect(capsuleBackdrop, findsNothing);
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      '设置生长转场锚点按三档液态玻璃光学底色与主题校准，展开与收起末段无空白色块跳变且图标 1:1 衔接',
      (tester) async {
    final cases = <({
      String label,
      LiquidGlassCapability capability,
      LiquidGlassRenderMode expectedMode,
    })>[
      (
        label: 'liquidShader',
        capability: LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          shaderFilterBuilder: (frame) => ui.ImageFilter.blur(
            sigmaX: frame.physicalBlurPx,
            sigmaY: frame.physicalBlurPx,
          ),
        ),
        expectedMode: LiquidGlassRenderMode.liquidShader,
      ),
      (
        label: 'frostedFallback',
        capability: const LiquidGlassCapability(
          supportsShaderFilter: false,
          shaderReady: false,
        ),
        expectedMode: LiquidGlassRenderMode.frostedFallback,
      ),
      (
        label: 'accessibilitySolid',
        capability: const LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          reduceTransparency: true,
        ),
        expectedMode: LiquidGlassRenderMode.accessibilitySolid,
      ),
    ];

    void expectSameColor(Color actual, Color expected, String reason) {
      expect(actual.a, closeTo(expected.a, 0.004), reason: '$reason (alpha)');
      expect(actual.r, closeTo(expected.r, 0.004), reason: '$reason (red)');
      expect(actual.g, closeTo(expected.g, 0.004), reason: '$reason (green)');
      expect(actual.b, closeTo(expected.b, 0.004), reason: '$reason (blue)');
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      final appBarBg =
          theme.appBarTheme.backgroundColor ?? theme.scaffoldBackgroundColor;
      for (final c in cases) {
        final app = await pumpSchedule(
          tester,
          theme: theme,
          capability: c.capability,
        );
        final expectedTokens = resolveLiquidGlassTokens(
          variant: LiquidGlassVariant.capsule,
          brightness: theme.brightness,
          mode: c.expectedMode,
        );
        final expectedFill =
            c.expectedMode == LiquidGlassRenderMode.accessibilitySolid
                ? expectedTokens.morphAnchorColor
                : Color.alphaBlend(expectedTokens.centerTint, appBarBg);

        final settingsFinder = find.byTooltip('设置');
        final realSettingsIcon = find.descendant(
          of: find.byKey(
            const Key('schedule-top-actions-capsule'),
            skipOffstage: false,
          ),
          matching: find.byIcon(Icons.settings_outlined, skipOffstage: false),
          skipOffstage: false,
        );
        final settingsRect = tester.getRect(settingsFinder);
        final titleBefore =
            tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));

        haptics.clear();
        await tester.tap(settingsFinder);
        await tester.pumpAndSettle();

        expect(haptics, ['press']);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(app.pushed.last, isA<MorphPageRoute<void>>());
        final morphRoute = app.pushed.last as MorphPageRoute<void>;
        final origin = morphRoute.spec.origin;
        final returnAnchor = morphRoute.spec.resolveReturnTarget();
        expect(returnAnchor, isNotNull);

        // 起点与返回落点均使用不透明校准底色与同心圆角，杜绝半透重影或纯白闪块。
        for (final anchor in [origin, returnAnchor!]) {
          expect(
            (anchor.rect.center - settingsRect.center).distance,
            lessThan(1.0),
          );
          expect(anchor.borderRadius, closeTo(21.0, 0.5));
          expect(anchor.centerContent, isTrue);
          expect(anchor.contentBuilder, isNotNull);
          expect(anchor.backgroundColor.a, closeTo(1.0, 0.002));
          expectSameColor(
            anchor.backgroundColor,
            expectedFill,
            '${theme.brightness.name}/${c.label} 锚点底色',
          );
        }

        // 纯几何终帧（t = 0.0）：容器 1:1 落回设置图标矩形、阴影归零、底色等于液态玻璃校准色。
        final endFrame = computePageMorphExitFrame(
          t: 0.0,
          startProgress: 1.0,
          startRect: Offset.zero & const Size(360, 800),
          startRadius: 0.0,
          startColor: theme.scaffoldBackgroundColor,
          target: returnAnchor,
          screenSize: const Size(360, 800),
          pageBackgroundColor: theme.scaffoldBackgroundColor,
          isDark: theme.brightness == Brightness.dark,
        );
        expect(endFrame.rect, returnAnchor.rect);
        expect(endFrame.radius, closeTo(21.0, 0.5));
        expect(endFrame.pageContentOpacity, 0.0);
        expect(endFrame.anchorContentOpacity, 1.0);
        expect(endFrame.shadowAlpha, 0.0);
        expectSameColor(
          endFrame.containerColor,
          expectedFill,
          '${theme.brightness.name}/${c.label} 终帧容器底色',
        );

        // 逐帧验证退出收尾：渲染真实设置图标（无空白块）、高不透明度时与真实设置图标收敛重合。
        await tester.binding.handlePopRoute();
        final morphContainer = find.byKey(const Key('page-morph-container'));
        var sawAnchorIcon = false;
        var highOpacityFrames = 0;
        var minIconDistance = double.infinity;
        List<Shadow>? observedShadows;
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 8));
          if (morphContainer.evaluate().isEmpty) break;
          final morphIcon = find.descendant(
            of: morphContainer,
            matching: find.byIcon(Icons.settings_outlined),
          );
          if (morphIcon.evaluate().isEmpty) continue;
          sawAnchorIcon = true;
          observedShadows = tester.widget<Icon>(morphIcon).shadows;

          final anchorOpacity = tester
              .widget<Opacity>(
                find
                    .ancestor(of: morphIcon, matching: find.byType(Opacity))
                    .first,
              )
              .opacity;
          if (anchorOpacity > 0.9) {
            highOpacityFrames++;
            final distance = (tester.getRect(morphIcon).center -
                    tester.getRect(realSettingsIcon).center)
                .distance;
            if (distance < minIconDistance) minIconDistance = distance;
          }
        }

        expect(sawAnchorIcon, isTrue, reason: '${c.label}: 退出末段必须渲染设置图标锚点');
        expect(highOpacityFrames, greaterThan(0));
        expect(minIconDistance, lessThan(2.0));
        if (c.expectedMode == LiquidGlassRenderMode.accessibilitySolid) {
          expect(observedShadows, isNull);
        } else {
          expect(observedShadows, isNotEmpty);
        }

        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsNothing);
        expect(
          tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
          titleBefore,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets('胶囊按钮保留按压缩放、搜索静默打开及浮层开关标题零位移', (tester) async {
    await pumpSchedule(tester);
    final titleOrigin =
        tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));
    final capsule = find.byKey(const Key('schedule-top-actions-capsule'));

    // 1. 搜索按钮按压缩放（TactilePress），松手静默打开搜索且标题零位移。
    final searchFinder = find.byTooltip('搜索课程');
    final press = await tester.startGesture(tester.getCenter(searchFinder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final searchTransform = find.descendant(
      of: capsule,
      matching: find.ancestor(
        of: searchFinder,
        matching: find.byType(Transform),
      ),
    );
    expect(searchTransform, findsOneWidget);
    final searchMatrix = tester.widget<Transform>(searchTransform).transform;
    expect(searchMatrix.storage[0], lessThan(0.98));
    expect(searchMatrix.storage[5], lessThan(0.98));

    haptics.clear();
    await press.up();
    await tester.pumpAndSettle();
    expect(haptics, isEmpty);
    expect(find.byType(TextField), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
      titleOrigin,
    );
    expect(find.byType(BackButton), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 2. 设置按钮按压缩放（TactilePress），取消按压平滑回弹至静止零 Transform、零 Ticker。
    final settingsFinder = find.byTooltip('设置');
    final settingsPress =
        await tester.startGesture(tester.getCenter(settingsFinder));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final settingsTransform = find.descendant(
      of: capsule,
      matching: find.ancestor(
        of: settingsFinder,
        matching: find.byType(Transform),
      ),
    );
    expect(settingsTransform, findsOneWidget);
    final settingsMatrix =
        tester.widget<Transform>(settingsTransform).transform;
    expect(settingsMatrix.storage[0], lessThan(0.98));
    expect(settingsMatrix.storage[5], lessThan(0.98));
    await settingsPress.cancel();
    await tester.pumpAndSettle();
    expect(settingsTransform, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 3. 打开/关闭标题胶囊菜单与周标尺期间，顶栏标题与右上角液态玻璃胶囊均零位移且不长出返回箭头。
    final capsuleOrigin = tester.getTopLeft(capsule);
    await tester.tap(find.byKey(const Key('schedule-week-menu')));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
      titleOrigin,
    );
    expect(tester.getTopLeft(capsule), capsuleOrigin);
    expect(find.byType(BackButton), findsNothing);

    await tester.tap(find.text('跳到第几周'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-ruler-bar')), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
      titleOrigin,
    );
    expect(tester.getTopLeft(capsule), capsuleOrigin);
    expect(find.byType(BackButton), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('week-ruler-bar')), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
      titleOrigin,
    );
    expect(tester.getTopLeft(capsule), capsuleOrigin);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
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
