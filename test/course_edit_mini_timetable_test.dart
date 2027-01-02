import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/theme/course_card_color.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/full_week_course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/application/course_edit_session.dart';
import 'package:recess/features/course/domain/course_edit_helpers.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.AppDatabase database;

  const mainCourse = Course(
    id: 'c1',
    semesterId: 's1',
    name: '操作系统',
    teacher: '张敏',
    location: 'D1210',
    dayOfWeek: 2,
    startSection: 3,
    endSection: 4,
    weeks: [1, 2, 3, 4],
    colorValue: 0xFF4BA89A, // 青瓷绿
  );

  const peerConflictA = Course(
    id: 'p1',
    semesterId: 's1',
    name: '计算机网络',
    dayOfWeek: 3,
    startSection: 5,
    endSection: 6,
    weeks: [1, 2, 3, 4],
  );

  const peerConflictB = Course(
    id: 'p2',
    semesterId: 's1',
    name: '算法设计',
    dayOfWeek: 3,
    startSection: 6,
    endSection: 7,
    weeks: [2, 3],
  );

  const fullWeekCourse = FullWeekCourse(
    id: 'f1',
    semesterId: 's1',
    name: '硬件综合设计',
    weeks: [17, 18],
    colorValue: 0xFFB28C6D,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    database = db.AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  Future<void> pumpEdit(
    WidgetTester tester, {
    String? courseId = 'c1',
    List<Course> courses = const [mainCourse, peerConflictA, peerConflictB],
    List<FullWeekCourse> fullWeekCourses = const [fullWeekCourse],
    ThemeData? theme,
    bool disableAnimations = false,
  }) async {
    await tester.binding.setSurfaceSize(const Size(390, 1200));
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
      final courseRepo = CourseRepository(database);
      for (final c in courses) {
        await courseRepo.upsert(c);
      }
      final fullWeekRepo = FullWeekCourseRepository(database);
      for (final fw in fullWeekCourses) {
        await fullWeekRepo.save(fw);
      }
    });

    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const Text('首页')),
        GoRoute(
          path: '/edit',
          builder: (_, __) => CourseEditScreen(courseId: courseId),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(390, 1200),
            disableAnimations: disableAnimations,
          ),
          child: MaterialApp.router(
            routerConfig: router,
            theme: theme ?? AppTheme.light,
          ),
        ),
      ),
    );
    router.push('/edit');
    await tester.pumpAndSettle();
  }

  testWidgets('顶栏对称圆钮：关闭/保存为 Material CircleBorder，脏态点亮为 App 主题蓝', (
    tester,
  ) async {
    await pumpEdit(tester, theme: AppTheme.light);

    final closeMat = tester.widget<Material>(
      find.byKey(const Key('course-edit-close-button')),
    );
    final saveIdleMat = tester.widget<Material>(
      find.byKey(const Key('course-edit-save-button')),
    );
    expect(closeMat.shape, isA<CircleBorder>());
    expect(saveIdleMat.shape, isA<CircleBorder>());
    expect(saveIdleMat.color, AppTheme.light.colorScheme.primaryContainer);
    expect(find.byTooltip('保存'), findsOneWidget);

    // 切换课程色为琥珀橙后，保存圆钮点亮为 App 主题蓝而非课程橙色。
    final orangeSwatch = find.byWidgetPredicate((w) {
      if (w is! Container || w.decoration is! BoxDecoration) return false;
      final d = w.decoration! as BoxDecoration;
      return d.shape == BoxShape.circle && d.color == const Color(0xFFE3753F);
    });
    await tester.tap(orangeSwatch);
    await tester.pumpAndSettle();

    final saveDirtyMat = tester.widget<Material>(
      find.byKey(const Key('course-edit-save-button')),
    );
    expect(saveDirtyMat.color, AppTheme.light.colorScheme.primary);
    expect(saveDirtyMat.color, isNot(const Color(0xFFE3753F)));
    expect(find.text('琥珀橙'), findsOneWidget);

    // 改回原色后恢复柔和 primaryContainer。
    final tealSwatch = find.byWidgetPredicate((w) {
      if (w is! Container || w.decoration is! BoxDecoration) return false;
      final d = w.decoration! as BoxDecoration;
      return d.shape == BoxShape.circle && d.color == const Color(0xFF4BA89A);
    });
    await tester.tap(tealSwatch);
    await tester.pumpAndSettle();

    final saveRevertedMat = tester.widget<Material>(
      find.byKey(const Key('course-edit-save-button')),
    );
    expect(saveRevertedMat.color, AppTheme.light.colorScheme.primaryContainer);
  });

  for (final (label, theme, isDark) in [
    ('浅色', AppTheme.light, false),
    ('深色', AppTheme.dark, true),
  ]) {
    testWidgets('$label主题：选中星期无底色框无边框且对应列无高亮，仅改变文字颜色并加粗', (tester) async {
      await pumpEdit(tester, theme: theme);

      final selectedDayFinder = find.byKey(const Key('course-edit-day-2'));
      final unselectedDayFinder = find.byKey(const Key('course-edit-day-4'));

      // 星期表头内部绝不含任何 Container 或 DecoratedBox 底色框/边框。
      expect(
        find.descendant(of: selectedDayFinder, matching: find.byType(Container)),
        findsNothing,
      );
      expect(
        find.descendant(
          of: selectedDayFinder,
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );

      final selectedText = tester.widget<Text>(
        find.descendant(of: selectedDayFinder, matching: find.text('周二')),
      );
      final unselectedText = tester.widget<Text>(
        find.descendant(of: unselectedDayFinder, matching: find.text('周四')),
      );
      expect(
        selectedText.style?.color,
        courseTintedInkColor(mainCourse.colorValue, dark: isDark),
      );
      expect(selectedText.style?.fontWeight, FontWeight.w800);
      expect(unselectedText.style?.fontWeight, FontWeight.w600);
      expect(
        unselectedText.style?.color,
        theme.colorScheme.onSurfaceVariant,
      );

      // 7 列网格底色完全一致，选中星期列严禁高亮。
      final expectedColDecoration = tester
          .widget<Container>(find.byKey(const Key('course-edit-mini-col-1')))
          .decoration;
      for (var d = 1; d <= 7; d++) {
        final col = tester.widget<Container>(
          find.byKey(Key('course-edit-mini-col-$d')),
        );
        expect(col.decoration, expectedColDecoration);
      }
    });
  }

  testWidgets('迷你课表支持点星期、点网格落位并保持跨度，弹簧收敛后零残留 Ticker', (
    tester,
  ) async {
    await pumpEdit(tester);

    // 初始位于周二 3–4 节，无冲突。
    expect(find.byKey(const Key('course-edit-conflict-banner')), findsNothing);
    expect(find.byKey(const Key('course-edit-status-banner')), findsOneWidget);
    expect(find.text('10:00–11:40'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('course-edit-mini-col-2')),
        matching: find.byKey(const Key('course-edit-live-block')),
      ),
      findsOneWidget,
    );

    // 点星期表头「周四」切换星期，节次不变。
    await tester.tap(find.byKey(const Key('course-edit-day-4')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key('course-edit-mini-col-4')),
        matching: find.byKey(const Key('course-edit-live-block')),
      ),
      findsOneWidget,
    );
    expect(find.text('10:00–11:40'), findsOneWidget);

    // 点击周五列第 7 节纵向位置：保持 2 节跨度落位为第 7–8 节。
    final col5Rect =
        tester.getRect(find.byKey(const Key('course-edit-mini-col-5')));
    final tapY = col5Rect.top + (6.5 / 12.0) * col5Rect.height;
    await tester.tapAt(Offset(col5Rect.center.dx, tapY));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byKey(const Key('course-edit-mini-col-5')),
        matching: find.byKey(const Key('course-edit-live-block')),
      ),
      findsOneWidget,
    );
    expect(find.text('第 7 节'), findsOneWidget);
    expect(find.text('第 8 节'), findsOneWidget);
    expect(find.text('16:00–17:40'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('实时撞课提醒：移入冲突时段显示单/多门撞课，切走或清周次后解除', (tester) async {
    await pumpEdit(tester);

    // 点击周三列第 5 节（5-6 节同时与 5-6 节的计算机网络和 6-7 节的算法设计重叠）。
    final col3Rect =
        tester.getRect(find.byKey(const Key('course-edit-mini-col-3')));
    final tapY = col3Rect.top + (4.5 / 12.0) * col3Rect.height;
    await tester.tapAt(Offset(col3Rect.center.dx, tapY));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('course-edit-conflict-banner')), findsOneWidget);
    expect(find.text('与「计算机网络」第 5–6 节时间重叠等 2 门课'), findsOneWidget);

    // 取消第 2、3 周，只保留第 1、4 周：仅与「计算机网络」冲突（单门）。
    await tester.tap(find.byKey(const Key('course-edit-week-2')));
    await tester.tap(find.byKey(const Key('course-edit-week-3')));
    await tester.pumpAndSettle();
    expect(find.text('与「计算机网络」第 5–6 节时间重叠'), findsOneWidget);

    // 切到周五无课时段：冲突解除。
    await tester.tap(find.byKey(const Key('course-edit-day-5')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-edit-conflict-banner')), findsNothing);
    expect(find.text('点上方网格可直接改星期与节次 · 无冲突'), findsOneWidget);
  });

  testWidgets('整周课显示顶部全天预览条，点星期与网格不改变草稿，减少动画模式无残留 Ticker', (
    tester,
  ) async {
    await pumpEdit(
      tester,
      courseId: const CourseEditTarget.editFullWeek('f1').toRouteExtra(),
      disableAnimations: true,
    );

    final preview = find.byKey(const Key('course-edit-fullweek-preview'));
    expect(preview, findsOneWidget);
    expect(
      find.descendant(of: preview, matching: find.text('硬件综合设计 · 整周')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: preview, matching: find.text('17–18 周')),
      findsOneWidget,
    );
    expect(find.text('预览：全天行横跨 7 列显示'), findsOneWidget);
    expect(find.byKey(const Key('course-edit-live-block')), findsNothing);
    expect(find.byKey(const Key('course-edit-section-stepper')), findsNothing);

    // 点星期与点网格在整周课模式下静默无效，保存按钮仍为干净态。
    await tester.tap(find.byKey(const Key('course-edit-day-4')));
    await tester.tap(find.byKey(const Key('course-edit-mini-col-4')));
    await tester.pumpAndSettle();
    final saveMat = tester.widget<Material>(
      find.byKey(const Key('course-edit-save-button')),
    );
    expect(saveMat.color, AppTheme.light.colorScheme.primaryContainer);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('周次卡片默认展开、快捷条单行 5 等分、支持折叠与展开', (tester) async {
    await pumpEdit(tester);

    expect(find.byKey(const Key('course-edit-weeks-wrap')), findsOneWidget);
    expect(find.text('已选 4 周'), findsOneWidget);

    // 5 个快捷按钮位于同一水平行（中心 Y 坐标完全一致），绝不折行。
    final quickLabels = ['全选', '单周', '双周', '反选', '清空'];
    final firstY = tester.getCenter(find.widgetWithText(TextButton, '全选')).dy;
    for (final label in quickLabels) {
      final y = tester.getCenter(find.widgetWithText(TextButton, label)).dy;
      expect((y - firstY).abs(), lessThan(0.5), reason: label);
    }

    // 点击标题行折叠：周次网格收起，标题行仍显示「已选 4 周」。
    await tester.tap(find.byKey(const Key('course-edit-weeks-header')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-edit-weeks-wrap')), findsNothing);
    expect(find.text('已选 4 周'), findsOneWidget);

    // 再次点击标题行展开：周次网格恢复且「已选 4 周」仍唯一。
    await tester.tap(find.byKey(const Key('course-edit-weeks-header')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-edit-weeks-wrap')), findsOneWidget);
    expect(find.text('已选 4 周'), findsOneWidget);

    // 逐一点击全部 8 颗色板，验证规格要求的 8 个色名与无障碍标签全部真实呈现。
    for (var i = 0; i < AppConstants.coursePalette.length; i++) {
      final swatchColor = Color(AppConstants.coursePalette[i]);
      final swatchFinder = find.byWidgetPredicate((w) {
        if (w is! Container || w.decoration is! BoxDecoration) return false;
        final d = w.decoration! as BoxDecoration;
        return d.shape == BoxShape.circle && d.color == swatchColor;
      });
      await tester.tap(swatchFinder);
      await tester.pumpAndSettle();
      expect(find.text(coursePaletteNames[i]), findsOneWidget);
    }

    // 步进器按钮具备完整 Tooltip / 语义标签。
    expect(find.byTooltip('起始节次减一'), findsOneWidget);
    expect(find.byTooltip('起始节次加一'), findsOneWidget);
    expect(find.byTooltip('结束节次减一'), findsOneWidget);
    expect(find.byTooltip('结束节次加一'), findsOneWidget);
  });

  testWidgets('自定义高亮 ARGB 颜色在迷你色块与整周课条上复用 courseCardColor 白字可读性处理', (
    tester,
  ) async {
    const brightYellow = 0xFFFFFF00;
    final expectedFill =
        courseCardColor(const Color(brightYellow), Brightness.light);
    expect(expectedFill, isNot(const Color(brightYellow)));

    // 1. 普通课迷你实时色块
    await pumpEdit(
      tester,
      courseId: 'c-yellow',
      courses: const [
        Course(
          id: 'c-yellow',
          semesterId: 's1',
          name: '亮黄测试课',
          dayOfWeek: 2,
          startSection: 3,
          endSection: 4,
          weeks: [1, 2],
          colorValue: brightYellow,
        ),
      ],
    );
    final liveDecorated = tester.widget<DecoratedBox>(
      find
          .descendant(
            of: find.byKey(const Key('course-edit-live-block')),
            matching: find.byType(DecoratedBox),
          )
          .first,
    );
    expect((liveDecorated.decoration as BoxDecoration).color, expectedFill);
    expect(find.text('自定义'), findsOneWidget);

    // 2. 整周课顶部全天预览条
    await pumpEdit(
      tester,
      courseId: const CourseEditTarget.editFullWeek('f-yellow').toRouteExtra(),
      courses: const [],
      fullWeekCourses: const [
        FullWeekCourse(
          id: 'f-yellow',
          semesterId: 's1',
          name: '亮黄整周课',
          weeks: [17, 18],
          colorValue: brightYellow,
        ),
      ],
    );
    final fullWeekBox = tester.widget<Container>(
      find.byKey(const Key('course-edit-fullweek-preview')),
    );
    expect((fullWeekBox.decoration! as BoxDecoration).color, expectedFill);
  });

  testWidgets('编辑周一非 1–2 节课程入页首帧即位于目标节次，无占位闪动与入页伪下落弹簧动画', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const mondayAfternoon = Course(
      id: 'mon-56',
      semesterId: 's1',
      name: '编译原理',
      dayOfWeek: 1,
      startSection: 5,
      endSection: 6,
      weeks: [1, 2, 3],
      colorValue: 0xFFE3753F,
    );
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
      await CourseRepository(database).upsert(mondayAfternoon);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.light,
          home: const CourseEditScreen(courseId: 'mon-56'),
        ),
      ),
    );

    // 推进到 CourseFormBody 首次挂载的那一帧（不调用 pumpAndSettle）。
    for (var i = 0;
        i < 20 && find.byType(CourseFormBody).evaluate().isEmpty;
        i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(find.byType(CourseFormBody), findsOneWidget);

    final col1Rect =
        tester.getRect(find.byKey(const Key('course-edit-mini-col-1')));
    final firstFrameLiveBox = find
        .descendant(
          of: find.byKey(const Key('course-edit-live-block')),
          matching: find.byType(DecoratedBox),
        )
        .first;
    final firstFrameTop = tester.getRect(firstFrameLiveBox).top;
    // 目标为第 5 节（topFraction = 4 / 12），绝不能停在第 1 节占位位置。
    final expectedTop = col1Rect.top + (4.0 / 12.0) * col1Rect.height + 1.0;
    expect(firstFrameTop, closeTo(expectedTop, 1.5));
    expect(find.text('第 5 节'), findsOneWidget);
    expect(find.text('第 6 节'), findsOneWidget);
    expect(find.text('新课程'), findsNothing);

    // 继续推进 120 ms 与 360 ms：不存在伪下落弹簧动画，位置零位移且无多余活跃帧。
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getRect(firstFrameLiveBox).top, closeTo(firstFrameTop, 0.1));
    await tester.pump(const Duration(milliseconds: 360));
    expect(tester.getRect(firstFrameLiveBox).top, closeTo(firstFrameTop, 0.1));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('整周课模式不按 id 过滤同学期普通课背景轮廓（防止跨表 ID 碰撞）', (tester) async {
    await pumpEdit(
      tester,
      courseId: const CourseEditTarget.editFullWeek('shared-id').toRouteExtra(),
      courses: const [
        Course(
          id: 'shared-id',
          semesterId: 's1',
          name: '高等数学',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: [1, 2],
        ),
      ],
      fullWeekCourses: const [
        FullWeekCourse(
          id: 'shared-id',
          semesterId: 's1',
          name: '金工实习',
          weeks: [17, 18],
        ),
      ],
    );

    expect(
      find.descendant(
        of: find.byKey(const Key('course-edit-mini-col-1')),
        matching: find.text('高等数学'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('节次步进器边界禁用与 start <= end 自动联动', (tester) async {
    await pumpEdit(
      tester,
      courseId: 'c-edge',
      courses: const [
        Course(
          id: 'c-edge',
          semesterId: 's1',
          name: '线性代数',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 1,
          weeks: [1],
        ),
      ],
    );

    // 第 1–1 节时，两端减号禁用（点按不越界）。
    await tester.tap(find.byKey(const Key('course-edit-start-dec')));
    await tester.tap(find.byKey(const Key('course-edit-end-dec')));
    await tester.pumpAndSettle();
    expect(find.text('第 1 节'), findsNWidgets(2));

    // 起始加一推着结束同步前进（1-1 -> 2-2）。
    await tester.tap(find.byKey(const Key('course-edit-start-inc')));
    await tester.pumpAndSettle();
    expect(find.text('第 2 节'), findsNWidgets(2));

    // 结束减一拉着起始同步回退（2-2 -> 1-1）。
    await tester.tap(find.byKey(const Key('course-edit-end-dec')));
    await tester.pumpAndSettle();
    expect(find.text('第 1 节'), findsNWidgets(2));

    // 连续递增到第 12 节上限后，继续点加号被禁用不再越界。
    for (var i = 0; i < 13; i++) {
      await tester.tap(find.byKey(const Key('course-edit-end-inc')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('第 12 节'), findsOneWidget);
    expect(find.text('第 13 节'), findsNothing);
  });
}
