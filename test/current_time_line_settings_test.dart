import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/current_time_line_provider.dart';
import 'package:recess/features/settings/application/haptics_settings_provider.dart';
import 'package:recess/features/settings/presentation/settings_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CurrentTimeLineSettingsNotifier 持久化', () {
    test('默认两项均关闭；独立切换并持久化，新实例可完整恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpEventQueue();

      expect(
        container.read(currentTimeLineSettingsProvider),
        const CurrentTimeLineSettings(
          showInWeekView: false,
          showInDayView: false,
        ),
      );

      // 仅开启课表页当前时刻线，不影响今日页。
      await container
          .read(currentTimeLineSettingsProvider.notifier)
          .setShowInWeekView(true);
      expect(
        container.read(currentTimeLineSettingsProvider),
        const CurrentTimeLineSettings(
          showInWeekView: true,
          showInDayView: false,
        ),
      );

      // 模拟重启：同一持久化存储下新实例恢复 (true, false)。
      final restoredWeekOnly = CurrentTimeLineSettingsNotifier();
      addTearDown(restoredWeekOnly.dispose);
      await pumpEventQueue();
      expect(
        restoredWeekOnly.state,
        const CurrentTimeLineSettings(
          showInWeekView: true,
          showInDayView: false,
        ),
      );

      // 再独立开启今日页并关闭课表页，模拟重启后恢复 (false, true)。
      await container
          .read(currentTimeLineSettingsProvider.notifier)
          .setShowInDayView(true);
      await container
          .read(currentTimeLineSettingsProvider.notifier)
          .setShowInWeekView(false);
      expect(
        container.read(currentTimeLineSettingsProvider),
        const CurrentTimeLineSettings(
          showInWeekView: false,
          showInDayView: true,
        ),
      );

      final restoredDayOnly = CurrentTimeLineSettingsNotifier();
      addTearDown(restoredDayOnly.dispose);
      await pumpEventQueue();
      expect(
        restoredDayOnly.state,
        const CurrentTimeLineSettings(
          showInWeekView: false,
          showInDayView: true,
        ),
      );
    });

    test('_load() 完成前 dispose 不抛出 StateError', () async {
      SharedPreferences.setMockInitialValues({
        CurrentTimeLineSettingsNotifier.weekPrefKey: true,
        CurrentTimeLineSettingsNotifier.dayPrefKey: true,
      });
      final notifier = CurrentTimeLineSettingsNotifier();
      notifier.dispose();
      await pumpEventQueue();
    });

    test('构造后立即修改其中一项不被延迟的 _load() 覆盖，且另一项仍正常恢复', () async {
      SharedPreferences.setMockInitialValues({
        CurrentTimeLineSettingsNotifier.weekPrefKey: true,
        CurrentTimeLineSettingsNotifier.dayPrefKey: true,
      });
      final notifier = CurrentTimeLineSettingsNotifier();
      addTearDown(notifier.dispose);

      final writeFuture = notifier.setShowInWeekView(false);
      expect(notifier.state.showInWeekView, isFalse);
      await writeFuture;
      await pumpEventQueue();

      expect(
        notifier.state,
        const CurrentTimeLineSettings(
          showInWeekView: false,
          showInDayView: true,
        ),
      );

      final restored = CurrentTimeLineSettingsNotifier();
      addTearDown(restored.dispose);
      await pumpEventQueue();
      expect(
        restored.state,
        const CurrentTimeLineSettings(
          showInWeekView: false,
          showInDayView: true,
        ),
      );
    });
  });

  group('SettingsScreen 外观与交互当前时刻线开关', () {
    final haptics = <String>[];

    setUp(() {
      PackageInfo.setMockInitialValues(
        appName: 'Recess',
        packageName: 'io.github.jiangkaiqi2005.recess',
        version: '1.2.4',
        buildNumber: '24',
        buildSignature: 'test',
      );
      haptics.clear();
      AppHaptics.resetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, (call) async {
        haptics.add((call.arguments as Map)['type'] as String);
        return true;
      });
    });

    tearDown(() {
      AppHaptics.resetForTest();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppHaptics.channel, null);
    });

    Future<ProviderContainer> pumpSettings(WidgetTester tester) async {
      AppHaptics.clock = tester.binding.clock.now;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('默认两项关闭，可独立切换并触发 press 触感，重启后保持持久化状态',
        (tester) async {
      final container = await pumpSettings(tester);

      final weekTile = find.widgetWithText(SwitchListTile, '课表页当前时刻线');
      final dayTile = find.widgetWithText(SwitchListTile, '今日页当前时刻线');
      await tester.ensureVisible(weekTile);
      await tester.pumpAndSettle();

      expect(weekTile, findsOneWidget);
      expect(dayTile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(weekTile).value, isFalse);
      expect(tester.widget<SwitchListTile>(dayTile).value, isFalse);

      // 仅开启课表页当前时刻线。
      haptics.clear();
      await tester.tap(weekTile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(weekTile).value, isTrue);
      expect(tester.widget<SwitchListTile>(dayTile).value, isFalse);
      expect(
        container.read(currentTimeLineSettingsProvider),
        const CurrentTimeLineSettings(
          showInWeekView: true,
          showInDayView: false,
        ),
      );
      expect(haptics, ['press']);

      // 独立开启今日页当前时刻线（间隔 > 40ms 避免节流影响测试断言）。
      await tester.pump(const Duration(milliseconds: 60));
      haptics.clear();
      await tester.tap(dayTile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(weekTile).value, isTrue);
      expect(tester.widget<SwitchListTile>(dayTile).value, isTrue);
      expect(haptics, ['press']);

      // 再关闭课表页当前时刻线，验证关闭时同样触发 press 触感。
      await tester.pump(const Duration(milliseconds: 60));
      haptics.clear();
      await tester.tap(weekTile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(weekTile).value, isFalse);
      expect(tester.widget<SwitchListTile>(dayTile).value, isTrue);
      expect(haptics, ['press']);

      // 模拟重启应用：销毁旧容器并重新打开设置页，两项状态保持 (false, true)。
      final restartedContainer = ProviderContainer();
      addTearDown(restartedContainer.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: restartedContainer,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(weekTile);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(weekTile).value, isFalse);
      expect(tester.widget<SwitchListTile>(dayTile).value, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('关闭触感反馈总开关后切换当前时刻线开关保持静默但正常生效', (tester) async {
      final container = await pumpSettings(tester);
      await container.read(hapticsEnabledProvider.notifier).setEnabled(false);
      await tester.pumpAndSettle();

      final weekTile = find.widgetWithText(SwitchListTile, '课表页当前时刻线');
      await tester.ensureVisible(weekTile);
      haptics.clear();
      await tester.tap(weekTile);
      await tester.pumpAndSettle();

      expect(tester.widget<SwitchListTile>(weekTile).value, isTrue);
      expect(haptics, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('从设置页分别切换两个开关后返回课表主页实时生效', (tester) async {
      AppHaptics.clock = tester.binding.clock.now;
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final database = db.AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final fixedNow = DateTime(2026, 9, 23, 10, 20); // 第 3 周周三 10:20
      final semRepo = SemesterRepository(database);
      await tester.runAsync(() async {
        await semRepo.upsert(
          Semester(
            id: 'sem',
            name: '测试学期',
            startDate: DateTime(2026, 9, 7),
            totalWeeks: 18,
          ),
        );
        await semRepo.setActive('sem');
      });

      const courses = [
        Course(
          id: 'c_now',
          semesterId: 'sem',
          name: '计算机网络',
          dayOfWeek: 3,
          startSection: 3,
          endSection: 4,
          weeks: [3],
        ),
      ];
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          selectedWeekProvider.overrideWith(
            (ref) => SelectedWeekNotifier(ref, now: () => fixedNow),
          ),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(courses),
          ),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
      );
      addTearDown(container.dispose);

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, __) => ScheduleScreen(now: () => fixedNow),
          ),
          GoRoute(
            path: '/settings',
            builder: (_, __) => const SettingsScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      // 初始两项关闭：整周视图无当前时刻细线。
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);

      // 进入设置页，仅开启「课表页当前时刻线」并返回。
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      final weekTile = find.widgetWithText(SwitchListTile, '课表页当前时刻线');
      final dayTile = find.widgetWithText(SwitchListTile, '今日页当前时刻线');
      await tester.ensureVisible(weekTile);
      await tester.pumpAndSettle();
      await tester.tap(weekTile);
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();

      // 整周视图立即显示细线，进入今日单日视图后隐藏。
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      await tester.tap(find.byKey(const Key('schedule-dock-today')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);

      // 再次进入设置页，改开「今日页当前时刻线」并关闭「课表页当前时刻线」。
      await tester.tap(find.byTooltip('设置'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(weekTile);
      await tester.pumpAndSettle();
      await tester.tap(weekTile);
      await tester.pumpAndSettle();
      await tester.tap(dayTile);
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();

      // 留在今日单日视图即刻显示细线与 10:20 时刻标签；退回整周视图后隐藏。
      expect(find.byKey(const Key('week-view-now-indicator')), findsOneWidget);
      expect(find.byKey(const Key('week-view-now-time-label')), findsOneWidget);
      expect(find.text('10:20'), findsOneWidget);

      await tester.tap(find.byKey(const Key('schedule-dock-schedule')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('week-view-now-indicator')), findsNothing);
      expect(find.byKey(const Key('week-view-now-time-label')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
