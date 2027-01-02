import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PageMorphCoordinator.resetForTest();
  });

  tearDown(PageMorphCoordinator.resetForTest);

  Future<({GoRouter router, List<Object?> editExtras})> pumpSchedule(
    WidgetTester tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final semester = Semester(
      id: 's1',
      name: '2026 秋',
      startDate: DateTime(2026, 9, 7),
      totalWeeks: 18,
      currentWeekOverride: 2,
    );
    const course = Course(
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

    final editExtras = <Object?>[];
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(
          path: '/',
          pageBuilder: (_, state) => MaterialPage<void>(
            key: state.pageKey,
            child: ScheduleScreen(now: () => DateTime(2026, 9, 14)),
          ),
        ),
        GoRoute(
          path: '/course/edit',
          pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
            state: state,
            child: _EditPageProbe(
              extra: state.extra,
              onInit: editExtras.add,
            ),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [course]),
          ),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const <FullWeekCourse>[]),
          ),
          coursePlatformsProvider.overrideWith(
            (ref, key) => Stream.value(const []),
          ),
        ],
        child: MediaQuery(
          data: const MediaQueryData(size: Size(360, 800)),
          child: MaterialApp.router(routerConfig: router),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 20 && find.byType(CourseCard).evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();
    expect(find.byType(CourseCard), findsWidgets);
    return (router: router, editExtras: editExtras);
  }

  Future<void> resetOverlays(WidgetTester tester, GoRouter router) async {
    if (router.canPop()) {
      router.pop();
      await tester.pumpAndSettle();
    }
    if (find.byKey(const Key('course-detail-card')).evaluate().isNotEmpty ||
        find.byKey(const Key('glass-pill-menu-overlay')).evaluate().isNotEmpty) {
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('详情展开期间按钮一旦可见，点一次「编辑课程」即进入该课程编辑页', (tester) async {
    final app = await pumpSchedule(tester);
    final delaysMs = [160, 180, 190, 200, 210, 224, 256, 400];
    final failures = <String>[];

    for (final delayMs in delaysMs) {
      await resetOverlays(tester, app.router);
      final pushBefore = app.editExtras.length;

      await tester.tap(find.byType(CourseCard).first);
      await tester.pump();
      await tester.pump(Duration(milliseconds: delayMs));

      final editButton = find.widgetWithText(FilledButton, '编辑课程');
      expect(editButton, findsOneWidget);
      final footerOpacity = tester
          .widget<Opacity>(
            find
                .ancestor(
                  of: find.byKey(const Key('course-detail-footer')),
                  matching: find.byType(Opacity),
                )
                .first,
          )
          .opacity;
      final tapPoint = tester.getCenter(editButton);

      await tester.tapAt(tapPoint);
      await tester.pumpAndSettle();

      final pushDelta = app.editExtras.length - pushBefore;
      final lastExtra = pushDelta > 0 ? app.editExtras.last : null;
      final summary = 'delay=${delayMs}ms opacity=${footerOpacity.toStringAsFixed(2)} '
          'pushDelta=$pushDelta extra=$lastExtra';
      if (footerOpacity > 0.0 &&
          (pushDelta != 1 || lastExtra != 'c1')) {
        failures.add(summary);
      }
    }

    expect(
      failures,
      isEmpty,
      reason: '可见「编辑课程」单击未进入原课程编辑页：\n${failures.join('\n')}',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('长按菜单展开期间点可见的「编辑课程」一次即编辑，不误关也不误触复制/删除', (tester) async {
    final app = await pumpSchedule(tester);
    final delaysMs = [48, 64, 80, 96, 112, 128, 144, 192, 340];
    final failures = <String>[];

    for (final delayMs in delaysMs) {
      await resetOverlays(tester, app.router);
      final pushBefore = app.editExtras.length;
      final cardRect = tester.getRect(find.byType(CourseCard).first);

      await tester.longPress(find.byType(CourseCard).first);
      for (var elapsed = 0; elapsed < delayMs; elapsed += 16) {
        await tester.pump(const Duration(milliseconds: 16));
      }

      final pillFinder = find.byKey(const ValueKey('glass-pill-item-0'));
      expect(pillFinder, findsOneWidget);
      final pillOpacity = tester
          .widget<Opacity>(
            find
                .ancestor(of: pillFinder, matching: find.byType(Opacity))
                .first,
          )
          .opacity;
      final tapPoint = tester.getCenter(pillFinder);

      await tester.tapAt(tapPoint);
      await tester.pumpAndSettle();

      final pushDelta = app.editExtras.length - pushBefore;
      final lastExtra = pushDelta > 0 ? app.editExtras.last : null;
      final menuStillOpen = find
          .byKey(const Key('glass-pill-menu-overlay'))
          .evaluate()
          .isNotEmpty;
      final summary = 'delay=${delayMs}ms opacity=${pillOpacity.toStringAsFixed(2)} '
          'pushDelta=$pushDelta extra=$lastExtra menuStillOpen=$menuStillOpen';

      if (pillOpacity <= 0.05) continue;
      if (cardRect.contains(tapPoint)) {
        // 该点被绘制在胶囊上层的浮起卡片副本覆盖，点击应按锚点收起菜单而不起页。
        if (pushDelta != 0 || menuStillOpen) failures.add('锚点覆盖：$summary');
      } else if (pushDelta != 1 || lastExtra != 'c1') {
        // 胶囊露出锚点的可见部分：一次点击必须精确进入编辑（extra=c1），非 copy:。
        failures.add('可见胶囊：$summary');
      }
    }

    expect(
      failures,
      isEmpty,
      reason: '长按菜单单击行为错误：\n${failures.join('\n')}',
    );
    expect(tester.takeException(), isNull);
  });
}

class _EditPageProbe extends StatefulWidget {
  final Object? extra;
  final ValueChanged<Object?> onInit;

  const _EditPageProbe({required this.extra, required this.onInit});

  @override
  State<_EditPageProbe> createState() => _EditPageProbeState();
}

class _EditPageProbeState extends State<_EditPageProbe> {
  @override
  void initState() {
    super.initState();
    widget.onInit(widget.extra);
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: Text('课程编辑页占位')));
  }
}
