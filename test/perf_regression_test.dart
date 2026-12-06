import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';
import 'package:recess/features/import/application/import_provider.dart';
import 'package:recess/features/import/domain/import_course.dart';
import 'package:recess/features/import/presentation/import_screen.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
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
          activeSemesterProvider.overrideWith((ref) async => semester),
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

    // 重叠课程点击命中叠在顶层的课程。
    await tester.tap(find.byKey(const ValueKey('top')).first);
    await tester.pumpAndSettle();
    expect(find.text('顶层课'), findsWidgets);
    expect(find.text('编辑课程'), findsOneWidget);

    // 关闭弹层后长按直接进入该课程编辑页。
    Navigator.of(tester.element(find.text('编辑课程'))).pop();
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(const ValueKey('top')).first);
    await tester.pumpAndSettle();
    expect(editedId, 'top');
    expect(find.text('编辑页'), findsOneWidget);
  });

  testWidgets('CourseEditScreen 输入教师等文本不重建周次芯片与颜色区块', (tester) async {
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

    var chipRebuilds = 0;
    final prevHook = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      if (element.widget is FilterChip || element.widget is ChoiceChip) {
        chipRebuilds++;
      }
      prevHook?.call(element, builtOnce);
    };
    addTearDown(() => debugOnRebuildDirtyWidget = prevHook);

    await tester.enterText(find.byType(TextField).at(1), '李教授');
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(2), '教二-301');
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(3), '需要带实验手册');
    await tester.pump();

    expect(chipRebuilds, 0);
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
}
