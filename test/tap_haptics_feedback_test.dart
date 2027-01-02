import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';
import 'package:recess/features/settings/application/backup_service.dart';
import 'package:recess/features/settings/presentation/section_time_editor.dart';
import 'package:recess/features/settings/presentation/settings_screen.dart';
import 'package:recess/features/update/application/app_update_controller.dart';
import 'package:recess/features/update/data/github_release_repository.dart';
import 'package:recess/features/update/domain/app_release.dart';

import 'support/memory_file_picker.dart';

class _FakeBackupService extends BackupService {
  _FakeBackupService(super.ref);

  int exportCalls = 0;

  @override
  Future<ShareResult> exportToJson() async {
    exportCalls++;
    throw StateError('模拟导出失败');
  }
}

class _FakeAppUpdateController extends AppUpdateController {
  _FakeAppUpdateController(super.repository);

  int checkCalls = 0;

  void setBusy(bool busy) {
    state = AppUpdateState(
      status: busy ? AppUpdateStatus.checking : AppUpdateStatus.idle,
    );
  }

  @override
  Future<AppRelease?> checkForUpdate({bool automatic = false}) async {
    checkCalls++;
    state = const AppUpdateState(
      status: AppUpdateStatus.upToDate,
      installedVersion: '1.2.4',
      message: '当前已是最新版本',
    );
    return null;
  }
}

class _PushObserver extends NavigatorObserver {
  final List<String?> pushed = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    pushed.add(route.settings.name);
  }
}

class _Harness {
  _Harness({
    required this.container,
    required this.router,
    required this.pushedRoutes,
    required this.backupService,
    required this.updateController,
  });

  final ProviderContainer container;
  final GoRouter router;
  final List<String?> pushedRoutes;
  final _FakeBackupService backupService;
  final _FakeAppUpdateController updateController;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final haptics = <String>[];
  final launchedUrls = <String>[];
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  // 让今天落在第 3 周（周一为一周起点）。
  final semesterStart =
      today.subtract(Duration(days: today.weekday - 1 + 7 * 2));
  final semester = Semester(
    id: 'semester',
    name: '测试学期',
    startDate: semesterStart,
    totalWeeks: 18,
  );
  const course = Course(
    id: 'course-1',
    semesterId: 'semester',
    name: '高等数学',
    dayOfWeek: 1,
    startSection: 3,
    endSection: 4,
    location: 'D1318',
    weeks: [3],
  );
  const fullWeekCourse = FullWeekCourse(
    id: 'fw1',
    semesterId: 'semester',
    name: '课程设计',
    weeks: [3],
  );

  const urlChannel = MethodChannel('plugins.flutter.io/url_launcher');
  late MemoryFilePicker picker;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Recess',
      packageName: 'io.github.jiangkaiqi2005.recess',
      version: '1.2.4',
      buildNumber: '24',
      buildSignature: 'test',
    );
    AppHaptics.resetForTest();
    haptics.clear();
    launchedUrls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
      haptics.add((call.arguments as Map)['type'] as String);
      return true;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlChannel, (call) async {
      if (call.method == 'launch') {
        launchedUrls.add((call.arguments as Map)['url'] as String);
      }
      return true;
    });
    picker = MemoryFilePicker(name: 'backup');
    FilePicker.platform = picker;
  });

  tearDown(() async {
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(urlChannel, null);
  });

  Future<_Harness> pumpApp(
    WidgetTester tester, {
    bool startAtSettings = false,
  }) async {
    AppHaptics.clock = tester.binding.clock.now;
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    late _FakeBackupService fakeBackup;
    final repository = GitHubReleaseRepository();
    final updateController = _FakeAppUpdateController(repository);
    final container = ProviderContainer(
      overrides: [
        activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
        scheduleCoursesProvider.overrideWith(
          (ref) => Stream.value(const [course]),
        ),
        scheduleFullWeekCoursesProvider.overrideWith(
          (ref) => Stream.value(const [fullWeekCourse]),
        ),
        coursePlatformsProvider.overrideWith(
          (ref, key) => Stream.value(const <CoursePlatform>[]),
        ),
        backupServiceProvider.overrideWith((ref) {
          return fakeBackup = _FakeBackupService(ref);
        }),
        appUpdateControllerProvider.overrideWith((ref) => updateController),
      ],
    );
    // 提前初始化 fakeBackup 以便测试直接断言回调计数。
    container.read(backupServiceProvider);

    final pushObserver = _PushObserver();
    final router = GoRouter(
      initialLocation: startAtSettings ? '/settings' : '/',
      observers: [pushObserver],
      routes: [
        GoRoute(
          path: '/',
          name: '/',
          builder: (_, __) => ScheduleScreen(now: () => today),
        ),
        GoRoute(
          path: '/settings',
          name: '/settings',
          builder: (_, __) => const SettingsScreen(),
        ),
        for (final route in [
          '/semester',
          '/import/guide',
          '/import/webview',
          '/import',
        ])
          GoRoute(
            path: route,
            name: route,
            builder: (_, __) => Scaffold(body: Text('路由:$route')),
          ),
      ],
    );

    addTearDown(() => repository.close());
    addTearDown(container.dispose);
    addTearDown(router.dispose);
    addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    pushObserver.pushed.clear();

    return _Harness(
      container: container,
      router: router,
      pushedRoutes: pushObserver.pushed,
      backupService: fakeBackup,
      updateController: updateController,
    );
  }

  Future<void> tapSettingRow(
    WidgetTester tester,
    _Harness harness,
    String title,
  ) async {
    final finder = find.widgetWithText(ListTile, title);
    await tester.scrollUntilVisible(finder, 200);
    await tester.pumpAndSettle();
    harness.pushedRoutes.clear();
    haptics.clear();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> clearSnackBars(WidgetTester tester) async {
    ScaffoldMessenger.of(
      tester.element(find.byType(SettingsScreen)),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  }

  Future<void> popPushedRoute(
    WidgetTester tester,
    _Harness harness,
    String routePath,
  ) async {
    expect(harness.router.canPop(), isTrue);
    harness.router.pop();
    await tester.pumpAndSettle();
    expect(find.text('路由:$routePath'), findsNothing);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  }

  testWidgets('点击网格普通课程卡片打开详情恰好一次 press', (tester) async {
    await pumpApp(tester);

    final card = find.byKey(const ValueKey('course-1')).first;
    expect(card, findsOneWidget);
    haptics.clear();
    await tester.tap(card);
    await tester.pumpAndSettle();

    expect(haptics, ['press']);
    expect(find.byKey(const Key('course-detail-card')), findsOneWidget);
    expect(find.text('编辑课程'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按网格课程卡片弹出快捷菜单只 grab，松手与关闭菜单均不多出 press',
      (tester) async {
    await pumpApp(tester);

    final cardCenter = tester.getCenter(
      find.byKey(const ValueKey('course-1')).first,
    );
    final gesture = await tester.startGesture(cardCenter);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(haptics, contains('grab'));
    expect(haptics, isNot(contains('press')));
    expect(find.text('编辑课程'), findsOneWidget);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(haptics, isNot(contains('press')));
    expect(haptics, ['grab']);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('编辑课程'), findsNothing);
    expect(find.byType(ScheduleScreen), findsOneWidget);
    expect(haptics, ['grab']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击整周课色条打开整周课详情恰好一次 press', (tester) async {
    await pumpApp(tester);

    final bar = find.byKey(const ValueKey('all-day-fw1'));
    expect(bar, findsOneWidget);
    haptics.clear();
    await tester.tap(bar);
    await tester.pumpAndSettle();

    expect(haptics, ['press']);
    expect(find.byKey(const Key('course-detail-card')), findsOneWidget);
    expect(find.text('整周，教务系统没有给出具体星期和节次'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击顶栏「设置」图标恰好一次 press 并导航到 /settings', (tester) async {
    final harness = await pumpApp(tester);

    final settingsIcon = find.byTooltip('设置');
    expect(settingsIcon, findsOneWidget);
    harness.pushedRoutes.clear();
    haptics.clear();
    await tester.tap(settingsIcon);
    await tester.pumpAndSettle();

    expect(haptics, ['press']);
    expect(harness.pushedRoutes, ['/settings']);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页 8 个 _setting 选项逐行点击恰好一次 press 且原回调生效',
      (tester) async {
    final harness = await pumpApp(tester, startAtSettings: true);

    // 1. 学期管理 → push /semester
    await tapSettingRow(tester, harness, '学期管理');
    expect(haptics, ['press']);
    expect(harness.pushedRoutes, ['/semester']);
    expect(find.text('路由:/semester'), findsOneWidget);
    await popPushedRoute(tester, harness, '/semester');

    // 2. 自定义节次时间 → 打开节次编辑底部弹窗
    await tapSettingRow(tester, harness, '自定义节次时间');
    expect(haptics, ['press']);
    expect(find.byType(SectionTimeEditor), findsOneWidget);
    expect(find.text('节次时间设置'), findsOneWidget);
    Navigator.of(tester.element(find.text('节次时间设置'))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(SectionTimeEditor), findsNothing);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(haptics, ['press']);

    // 3. 课程抓取使用说明 → push /import/guide
    await tapSettingRow(tester, harness, '课程抓取使用说明');
    expect(haptics, ['press']);
    expect(harness.pushedRoutes, ['/import/guide']);
    expect(find.text('路由:/import/guide'), findsOneWidget);
    await popPushedRoute(tester, harness, '/import/guide');

    // 4. 从教务系统导入 → push /import/webview（mock 页面不加载真实 WebView）
    await tapSettingRow(tester, harness, '从教务系统导入');
    expect(haptics, ['press']);
    expect(harness.pushedRoutes, ['/import/webview']);
    expect(find.text('路由:/import/webview'), findsOneWidget);
    await popPushedRoute(tester, harness, '/import/webview');

    // 5. 导入课程 → push /import
    await tapSettingRow(tester, harness, '导入课程');
    expect(haptics, ['press']);
    expect(harness.pushedRoutes, ['/import']);
    expect(find.text('路由:/import'), findsOneWidget);
    await popPushedRoute(tester, harness, '/import');

    // 6. 导出备份 → 调用导出服务（fake 抛错触发 SnackBar 证明原回调执行）
    expect(harness.backupService.exportCalls, 0);
    await tapSettingRow(tester, harness, '导出备份');
    expect(haptics, ['press']);
    expect(harness.backupService.exportCalls, 1);
    expect(find.textContaining('导出失败'), findsOneWidget);
    await clearSnackBars(tester);

    // 7. 从备份恢复 → 打开文件选择并进入解析反馈
    picker.content = 'not a valid backup json';
    await tapSettingRow(tester, harness, '从备份恢复');
    expect(haptics, ['press']);
    expect(find.textContaining('备份文件无效'), findsOneWidget);
    await clearSnackBars(tester);

    // 8. GitHub 仓库 → 拉起外部链接
    await tapSettingRow(tester, harness, 'GitHub 仓库');
    expect(haptics, ['press']);
    expect(
      launchedUrls,
      ['https://github.com/jiangkaiqi2005/recess'],
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('检查更新非忙时点击恰好一次 press 并触发检查，isBusy 禁用时不震',
      (tester) async {
    final harness = await pumpApp(tester, startAtSettings: true);

    await tapSettingRow(tester, harness, '检查更新');
    expect(haptics, ['press']);
    expect(harness.updateController.checkCalls, 1);
    expect(find.text('当前已是最新版本'), findsOneWidget);
    await clearSnackBars(tester);

    // 禁用态：不触发检查也不震动。此处有 CircularProgressIndicator，不能 pumpAndSettle。
    harness.updateController.setBusy(true);
    await tester.pump();
    await tester.pump();
    haptics.clear();
    await tester.tap(find.widgetWithText(ListTile, '检查更新'));
    await tester.pump();
    await tester.pump();
    expect(harness.updateController.checkCalls, 1);
    expect(haptics, isEmpty);

    harness.updateController.setBusy(false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击无 onTap 的「版本」行不震动也不导航', (tester) async {
    final harness = await pumpApp(tester, startAtSettings: true);

    await tapSettingRow(tester, harness, '版本');
    expect(haptics, isEmpty);
    expect(harness.pushedRoutes, isEmpty);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('关闭「触感反馈」后设置选项与返回主页点课程卡片全静默，恢复原回调', (tester) async {
    final harness = await pumpApp(tester);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    haptics.clear();

    final switchFinder = find.descendant(
      of: find.byKey(const Key('settings-haptics-switch')),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    haptics.clear();
    await tester.tap(switchFinder);
    await tester.pumpAndSettle();
    expect(AppHaptics.enabled, isFalse);
    expect(haptics, isEmpty);

    // 点击设置选项仍执行原回调，但零震动。
    await tapSettingRow(tester, harness, '导出备份');
    expect(harness.backupService.exportCalls, 1);
    expect(find.textContaining('导出失败'), findsOneWidget);
    expect(haptics, isEmpty);
    await clearSnackBars(tester);
    expect(haptics, isEmpty);

    await tapSettingRow(tester, harness, '课程抓取使用说明');
    expect(find.text('路由:/import/guide'), findsOneWidget);
    expect(haptics, isEmpty);
    await popPushedRoute(tester, harness, '/import/guide');
    expect(haptics, isEmpty);

    // 返回课表主页点击课程卡片：详情照常打开但无震动。
    expect(harness.router.canPop(), isTrue);
    harness.router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(ScheduleScreen), findsOneWidget);
    expect(AppHaptics.enabled, isFalse);
    expect(haptics, isEmpty);

    await tester.tap(find.byKey(const ValueKey('course-1')).first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-detail-card')), findsOneWidget);
    expect(haptics, isEmpty);

    // 恢复开启，避免影响后续测试。
    Navigator.of(tester.element(find.byKey(const Key('course-detail-card'))))
        .pop();
    await tester.pumpAndSettle();
    await harness.container
        .read(appPreferencesProvider.notifier)
        .setHapticsEnabled(true);
    await tester.pumpAndSettle();
    expect(AppHaptics.enabled, isTrue);

    // 正向对照：恢复开启后同一入口确实能产生 press，证明此前静默来自开关而非通道失效。
    haptics.clear();
    await tester.tap(find.byKey(const ValueKey('course-1')).first);
    await tester.pumpAndSettle();
    expect(haptics, ['press']);
    expect(tester.takeException(), isNull);
  });
}
