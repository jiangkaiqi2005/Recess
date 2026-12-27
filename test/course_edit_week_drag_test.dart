import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;
  final haptics = <String>[];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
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
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, null);
    await database.close();
  });

  Future<void> pumpEdit(WidgetTester tester, {List<int> weeks = const [1]}) async {
    AppHaptics.clock = tester.binding.clock.now;
    await tester.binding.setSurfaceSize(const Size(400, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      await SemesterRepository(database).upsert(
        Semester(
          id: 's1',
          name: '测试学期',
          startDate: DateTime(2026, 9, 7),
          totalWeeks: 18,
        ),
        activate: true,
      );
      await CourseRepository(database).upsert(
        Course(
          id: 'c1',
          semesterId: 's1',
          name: '编译原理',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: weeks,
        ),
      );
    });
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const Text('首页')),
        GoRoute(
          path: '/edit',
          builder: (_, __) => const CourseEditScreen(courseId: 'c1'),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    router.push('/edit');
    await tester.pumpAndSettle();
  }

  testWidgets('在周次芯片上横向滑动可连续涂抹勾选并触发刻度震动', (tester) async {
    await pumpEdit(tester, weeks: const [1]);

    final w2 = tester.getCenter(find.widgetWithText(FilterChip, '2'));
    final w3 = tester.getCenter(find.widgetWithText(FilterChip, '3'));
    final w4 = tester.getCenter(find.widgetWithText(FilterChip, '4'));

    final gesture = await tester.startGesture(w2);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(Offset((w2.dx + w3.dx) / 2, w2.dy));
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(w3);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.moveTo(w4);
    await tester.pump(const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      tester.widget<FilterChip>(find.widgetWithText(FilterChip, '2')).selected,
      isTrue,
    );
    expect(
      tester.widget<FilterChip>(find.widgetWithText(FilterChip, '3')).selected,
      isTrue,
    );
    expect(
      tester.widget<FilterChip>(find.widgetWithText(FilterChip, '4')).selected,
      isTrue,
    );
    expect(haptics.where((t) => t == 'tick').length, greaterThanOrEqualTo(3));

    // 保存成功触发 success 震动
    haptics.clear();
    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();
    expect(find.text('首页'), findsOneWidget);
    expect(haptics, contains('success'));
  });

  testWidgets('空名称保存失败触发 error 语义触感', (tester) async {
    await pumpEdit(tester);
    await tester.enterText(find.byType(TextField).first, '');
    await tester.pump();
    haptics.clear();

    await tester.tap(find.byTooltip('保存'));
    await tester.pumpAndSettle();

    expect(find.text('请填写课程名称'), findsOneWidget);
    expect(haptics, contains('error'));
  });
}
