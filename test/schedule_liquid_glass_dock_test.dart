import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/presentation/schedule_bottom_bar.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;
  final now = DateTime(2026, 9, 23, 10, 20);
  final today = DateTime(now.year, now.month, now.day);
  final semesterStart =
      today.subtract(Duration(days: today.weekday - 1 + 7 * 2));

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    database = db.AppDatabase(NativeDatabase.memory());
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (_) async => true);
  });

  tearDown(() async {
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, null);
    await database.close();
  });

  Future<void> pumpSchedule(
    WidgetTester tester, {
    LiquidGlassCapability? capability,
    ThemeData? theme,
    CoursePaletteStyle palette = CoursePaletteStyle.classic,
    bool highContrast = false,
  }) async {
    AppHaptics.clock = tester.binding.clock.now;
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(720, 1600);
    addTearDown(tester.view.reset);

    final repo = SemesterRepository(database);
    await tester.runAsync(() async {
      await repo.upsert(Semester(
        id: 'sem-glass',
        name: '液态玻璃测试学期',
        startDate: semesterStart,
        totalWeeks: 18,
      ));
      await repo.setActive('sem-glass');
    });

    const courses = [
      Course(
        id: 'c-evening',
        semesterId: 'sem-glass',
        name: '现代光学与色彩科学',
        dayOfWeek: 3,
        startSection: 9,
        endSection: 11,
        weeks: [3],
      ),
    ];

    Widget app = MaterialApp(
      theme: theme ?? AppTheme.light,
      home: ScheduleScreen(now: () => today),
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
          coursePaletteStyleProvider.overrideWith(
            (_) => _FixedPaletteNotifier(palette),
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
  }

  testWidgets('底栏已移除 88% 淡出遮罩并挂载 LiquidGlassSurface(capsule)，周视图零模糊零 LayoutBuilder',
      (tester) async {
    await pumpSchedule(tester);

    final bar = find.byKey(const Key('schedule-bottom-bar'));
    final dock = find.byKey(const Key('schedule-dock-capsule'));
    expect(bar, findsOneWidget);
    expect(dock, findsOneWidget);
    expect(tester.getSize(bar).height, ScheduleBottomBar.barBodyHeight);
    expect(tester.getSize(dock), const Size(192, 56));

    // 底栏内除胶囊本身外不再铺设全宽渐变淡出遮罩。
    final barDecorations = tester
        .widgetList<DecoratedBox>(
          find.descendant(of: bar, matching: find.byType(DecoratedBox)),
        )
        .where((box) {
      final dec = box.decoration;
      return dec is BoxDecoration && dec.gradient is LinearGradient;
    }).toList();
    // 仅有嵌套液态水滴指示器使用渐变，外层底栏不再有全宽底衬渐变。
    for (final box in barDecorations) {
      final rect = tester.getRect(find.byWidget(box));
      expect(rect.width, lessThanOrEqualTo(ScheduleBottomBar.segmentWidth + 2));
    }

    // 胶囊挂载统一 LiquidGlassSurface(capsule) 且测试默认走 frostedFallback。
    final glassFinder = find.descendant(
      of: dock,
      matching: find.byType(LiquidGlassSurface),
    );
    expect(glassFinder, findsOneWidget);
    final glass = tester.widget<LiquidGlassSurface>(glassFinder);
    expect(glass.variant, LiquidGlassVariant.capsule);
    expect(
      LiquidGlassSurface.resolveModeOf(
        tester.element(glassFinder),
        variant: LiquidGlassVariant.capsule,
      ),
      LiquidGlassRenderMode.frostedFallback,
    );
    expect(
      find.descendant(of: dock, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );

    // 严格层级隔离：WeekView 与课程卡片内零 BackdropFilter、零 LayoutBuilder、静止零 Ticker。
    expect(
      find.descendant(
        of: find.byType(WeekView),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: find.byType(WeekView),
        matching: find.byType(LayoutBuilder),
      ),
      findsNothing,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('通过唯一能力接缝在 ScheduleScreen 上确定性覆盖 liquidShader / frostedFallback / accessibilitySolid 三档',
      (tester) async {
    // 1. liquidShader 路径
    final shaderFrames = <LiquidGlassShaderFrame>[];
    await pumpSchedule(
      tester,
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

    final glassFinder = find.descendant(
      of: find.byKey(const Key('schedule-dock-capsule')),
      matching: find.byType(LiquidGlassSurface),
    );
    expect(
      LiquidGlassSurface.resolveModeOf(
        tester.element(glassFinder),
        variant: LiquidGlassVariant.capsule,
      ),
      LiquidGlassRenderMode.liquidShader,
    );
    expect(shaderFrames, isNotEmpty);
    final dockFrame = shaderFrames.last;
    expect(dockFrame.globalPhysicalRect.width, closeTo(192.0 * 2.0, 1.0));
    expect(dockFrame.globalPhysicalRect.height, closeTo(56.0 * 2.0, 1.0));
    expect(dockFrame.physicalRadius, closeTo(28.0 * 2.0, 1.0));
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 2. frostedFallback 路径
    await pumpSchedule(
      tester,
      capability: const LiquidGlassCapability(
        supportsShaderFilter: false,
        shaderReady: false,
      ),
    );
    expect(
      LiquidGlassSurface.resolveModeOf(
        tester.element(glassFinder),
        variant: LiquidGlassVariant.capsule,
      ),
      LiquidGlassRenderMode.frostedFallback,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('schedule-dock-capsule')),
        matching: find.byType(BackdropFilter),
      ),
      findsOneWidget,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 3. accessibilitySolid 路径（减弱透明度 & 系统高对比度）
    await pumpSchedule(
      tester,
      capability: const LiquidGlassCapability(
        supportsShaderFilter: true,
        shaderReady: true,
        reduceTransparency: true,
      ),
    );
    expect(
      LiquidGlassSurface.resolveModeOf(
        tester.element(glassFinder),
        variant: LiquidGlassVariant.capsule,
      ),
      LiquidGlassRenderMode.accessibilitySolid,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('schedule-bottom-bar')),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    final solidScheme = Theme.of(tester.element(glassFinder)).colorScheme;
    expect(
      tester.widget<Text>(find.text('今日')).style?.color,
      solidScheme.onSurfaceVariant,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 系统高对比度同样降级为 accessibilitySolid，零 BackdropFilter。
    await pumpSchedule(tester, highContrast: true);
    expect(
      LiquidGlassSurface.resolveModeOf(
        tester.element(glassFinder),
        variant: LiquidGlassVariant.capsule,
      ),
      LiquidGlassRenderMode.accessibilitySolid,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('schedule-bottom-bar')),
        matching: find.byType(BackdropFilter),
      ),
      findsNothing,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('浅深主题与经典/蓝染双色板下液态玻璃底栏均正常渲染且静止零活动 Ticker',
      (tester) async {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      for (final palette in CoursePaletteStyle.values) {
        await pumpSchedule(tester, theme: theme, palette: palette);

        expect(find.byKey(const Key('schedule-dock-capsule')), findsOneWidget);
        expect(find.byKey(const Key('schedule-dock-indicator')), findsOneWidget);
        expect(find.text('课表'), findsOneWidget);
        expect(find.text('今日'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(WeekView),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
      }
    }
  });
}

class _FixedPaletteNotifier extends CoursePaletteStyleNotifier {
  _FixedPaletteNotifier(CoursePaletteStyle style) {
    state = style;
  }
}
