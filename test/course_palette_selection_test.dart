import 'dart:convert';

import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/full_week_course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/course_repository.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/course/application/course_form_provider.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/presentation/course_edit_screen.dart';
import 'package:recess/features/schedule/presentation/course_detail_sheet.dart';
import 'package:recess/features/schedule/presentation/course_search_delegate.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';
import 'package:recess/features/settings/presentation/settings_screen.dart';
import 'package:recess/features/widget/application/widget_service.dart';

import 'support/widget_sync.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const nipponLight = [
    0xFF40709D,
    0xFF9B5C4F,
    0xFF38776F,
    0xFF70659C,
    0xFF836935,
    0xFF995875,
    0xFF59744D,
    0xFF7E685A,
  ];
  const nipponDark = [
    0xFF446E96,
    0xFF955C50,
    0xFF3E746D,
    0xFF6D6595,
    0xFF7F683A,
    0xFF945972,
    0xFF59724E,
    0xFF7B675B,
  ];
  const classicLight = [
    0xFF4399F1,
    0xFF4BA89A,
    0xFFE3753F,
    0xFF7C83E7,
    0xFFE36679,
    0xFF46A4C1,
    0xFFB28C6D,
    0xFF53A88D,
  ];
  const classicDark = [
    0xFF217BD1,
    0xFF298B7E,
    0xFFC3581D,
    0xFF6266C7,
    0xFFC2485D,
    0xFF2287A3,
    0xFF947052,
    0xFF348B72,
  ];
  const legacy10 = [
    0xFF5B8DEF,
    0xFF3FBFA8,
    0xFFF2A25C,
    0xFF9B8AFB,
    0xFFEF6E8D,
    0xFF4FA3E3,
    0xFFE8BE50,
    0xFF63C98D,
    0xFFC08CE8,
    0xFFF08C7C,
  ];

  // 18 项持久化色值 → 蓝染槽位（顺序：旧十色 10 项 + 现行经典八色 8 项）。
  const legacy18ToNipponSlot = <int, int>{
    0xFF5B8DEF: 0,
    0xFF3FBFA8: 2,
    0xFFF2A25C: 1,
    0xFF9B8AFB: 3,
    0xFFEF6E8D: 5,
    0xFF4FA3E3: 0,
    0xFFE8BE50: 4,
    0xFF63C98D: 6,
    0xFFC08CE8: 3,
    0xFFF08C7C: 1,
    0xFF4399F1: 0,
    0xFF4BA89A: 2,
    0xFFE3753F: 1,
    0xFF7C83E7: 3,
    0xFFE36679: 5,
    0xFF46A4C1: 0,
    0xFFB28C6D: 7,
    0xFF53A88D: 6,
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CoursePaletteStyleNotifier 持久化', () {
    test(
      '默认 classic；setStyle(nippon) 写入 prefs 且新实例可恢复；未知值保持 classic',
      () async {
        final container = ProviderContainer();
        addTearDown(container.dispose);
        await pumpEventQueue();
        expect(
          container.read(coursePaletteStyleProvider),
          CoursePaletteStyle.classic,
        );

        await container
            .read(coursePaletteStyleProvider.notifier)
            .setStyle(CoursePaletteStyle.nippon);
        expect(
          container.read(coursePaletteStyleProvider),
          CoursePaletteStyle.nippon,
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('course_palette'), 'nippon');

        // 同一持久化存储下新 notifier 实例可恢复 nippon。
        final restored = CoursePaletteStyleNotifier();
        addTearDown(restored.dispose);
        await pumpEventQueue();
        expect(restored.state, CoursePaletteStyle.nippon);

        // 未知持久化值保持 classic。
        await prefs.setString('course_palette', 'mystery');
        final unknown = CoursePaletteStyleNotifier();
        addTearDown(unknown.dispose);
        await pumpEventQueue();
        expect(unknown.state, CoursePaletteStyle.classic);

        await restored.setStyle(CoursePaletteStyle.classic);
        expect(prefs.getString('course_palette'), 'classic');
      },
    );

    test('_load() 完成前 dispose 不抛出 StateError', () async {
      SharedPreferences.setMockInitialValues({'course_palette': 'nippon'});
      final notifier = CoursePaletteStyleNotifier();
      notifier.dispose();
      await pumpEventQueue();
    });

    test('构造后立即 setStyle(classic) 不被延迟的 _load() 覆盖', () async {
      SharedPreferences.setMockInitialValues({'course_palette': 'nippon'});
      final notifier = CoursePaletteStyleNotifier();
      addTearDown(notifier.dispose);

      final writeFuture = notifier.setStyle(CoursePaletteStyle.classic);
      expect(notifier.state, CoursePaletteStyle.classic);
      await writeFuture;
      await pumpEventQueue();

      expect(notifier.state, CoursePaletteStyle.classic);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('course_palette'), 'classic');
    });
  });

  group('冻结色板与解析规则', () {
    test('18 项旧色映射到精确蓝染浅/深色与槽位', () {
      expect(legacy18ToNipponSlot.length, 18);
      for (final entry in legacy18ToNipponSlot.entries) {
        final slot = entry.value;
        expect(
          AppConstants.coursePaletteIndex(
            entry.key,
            style: CoursePaletteStyle.nippon,
          ),
          slot,
          reason: '0x${entry.key.toRadixString(16)} index',
        );
        expect(
          AppConstants.courseDisplayColor(
            entry.key,
            style: CoursePaletteStyle.nippon,
          ),
          nipponLight[slot],
          reason: '0x${entry.key.toRadixString(16)} light',
        );
        expect(
          AppConstants.courseDisplayColor(
            entry.key,
            dark: true,
            style: CoursePaletteStyle.nippon,
          ),
          nipponDark[slot],
          reason: '0x${entry.key.toRadixString(16)} dark',
        );
      }
    });

    test('8 个蓝染浅色标识 identity，自定义 ARGB 原样返回且索引为 null', () {
      expect(
        AppConstants.courseSwatchPalette(CoursePaletteStyle.nippon),
        nipponLight,
      );
      expect(
        AppConstants.courseSwatchPalette(CoursePaletteStyle.classic),
        AppConstants.coursePalette,
      );

      for (var i = 0; i < nipponLight.length; i++) {
        final value = nipponLight[i];
        expect(
          AppConstants.coursePaletteIndex(
            value,
            style: CoursePaletteStyle.nippon,
          ),
          i,
        );
        expect(
          AppConstants.courseDisplayColor(
            value,
            style: CoursePaletteStyle.nippon,
          ),
          value,
        );
        expect(
          AppConstants.courseDisplayColor(
            value,
            dark: true,
            style: CoursePaletteStyle.nippon,
          ),
          nipponDark[i],
        );
        // 蓝染浅色标识不属于经典色板，经典模式下按自定义颜色处理。
        expect(AppConstants.coursePaletteIndex(value), isNull);
      }

      for (final custom in [0xFF123456, 0x80123456]) {
        expect(
          AppConstants.coursePaletteIndex(
            custom,
            style: CoursePaletteStyle.nippon,
          ),
          isNull,
        );
        expect(
          AppConstants.courseDisplayColor(
            custom,
            style: CoursePaletteStyle.nippon,
          ),
          custom,
        );
        expect(
          AppConstants.courseDisplayColor(
            custom,
            dark: true,
            style: CoursePaletteStyle.nippon,
          ),
          custom,
        );
      }
    });

    test('默认 classic 解析与现有色板 100% 一致', () {
      expect(AppConstants.defaultCourseColor, 0xFF4399F1);
      for (var i = 0; i < classicLight.length; i++) {
        expect(AppConstants.coursePalette[i], classicLight[i]);
        expect(AppConstants.coursePaletteIndex(classicLight[i]), i);
        expect(
          AppConstants.coursePaletteIndex(
            classicLight[i],
            style: CoursePaletteStyle.classic,
          ),
          i,
        );
        expect(
          AppConstants.courseDisplayColor(classicLight[i]),
          classicLight[i],
        );
        expect(
          AppConstants.courseDisplayColor(classicLight[i], dark: true),
          classicDark[i],
        );
        expect(AppConstants.courseAutoColor(i), classicLight[i]);
      }
      for (var i = 0; i < legacy10.length; i++) {
        expect(AppConstants.coursePaletteIndex(legacy10[i]), i % 8);
        expect(
          AppConstants.courseDisplayColor(legacy10[i]),
          classicLight[i % 8],
        );
        expect(
          AppConstants.courseDisplayColor(legacy10[i], dark: true),
          classicDark[i % 8],
        );
      }
    });

    test('16 个蓝染显示色的纯白与 alpha 0.9 白字对比度均 ≥ 4.5', () {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance();
        final lb = b.computeLuminance();
        return (la > lb ? la + 0.05 : lb + 0.05) /
            (la > lb ? lb + 0.05 : la + 0.05);
      }

      final fg90 = Colors.white.withValues(alpha: 0.9);
      for (final dark in [false, true]) {
        for (final base in nipponLight) {
          final bg = Color(
            AppConstants.courseDisplayColor(
              base,
              dark: dark,
              style: CoursePaletteStyle.nippon,
            ),
          );
          final pureRatio = contrast(Colors.white, bg);
          final blendColor = Color.alphaBlend(fg90, bg);
          final blendRatio = contrast(blendColor, bg);
          expect(pureRatio, greaterThanOrEqualTo(4.5));
          expect(blendRatio, greaterThanOrEqualTo(4.5));
        }
      }
    });
  });

  group('卡片与课表消费', () {
    const course = Course(
      id: 'c-palette',
      semesterId: 's-palette',
      name: '高等数学',
      dayOfWeek: 1,
      startSection: 1,
      endSection: 2,
      weeks: [1, 2],
      colorValue: 0xFF5B8DEF,
    );

    Future<void> pumpCard(
      WidgetTester tester, {
      required Brightness brightness,
      required CoursePaletteStyle style,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 48,
                height: 110,
                child: Builder(
                  builder:
                      (context) => CourseCard(
                        course: course,
                        cardHeight: 110,
                        style: CourseCardStyle.of(context, paletteStyle: style),
                        onTap: () {},
                        onLongPress: () {},
                      ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    BoxDecoration cardDecoration(WidgetTester tester) {
      final decorated = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(CourseCard),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return decorated.decoration as BoxDecoration;
    }

    testWidgets('CourseCard 在 nippon 下使用蓝染实色、白字、6 圆角且无新增装饰', (tester) async {
      await pumpCard(
        tester,
        brightness: Brightness.light,
        style: CoursePaletteStyle.nippon,
      );
      final lightBox = cardDecoration(tester);
      expect(lightBox.color, const Color(0xFF40709D));
      expect(lightBox.borderRadius, BorderRadius.circular(6));
      expect(lightBox.border, isNull);
      expect(lightBox.boxShadow, isNull);
      final text = tester.widget<Text>(
        find.byKey(const Key('course-card-text')),
      );
      expect(text.style?.color, Colors.white);
      expect(find.byKey(const Key('course-card-color-rail')), findsNothing);
      expect(
        find.byKey(const ValueKey('course-ongoing-c-palette')),
        findsNothing,
      );

      await pumpCard(
        tester,
        brightness: Brightness.dark,
        style: CoursePaletteStyle.nippon,
      );
      final darkBox = cardDecoration(tester);
      expect(darkBox.color, const Color(0xFF446E96));
      expect(darkBox.borderRadius, BorderRadius.circular(6));
      expect(darkBox.border, isNull);

      await pumpCard(
        tester,
        brightness: Brightness.light,
        style: CoursePaletteStyle.classic,
      );
      expect(cardDecoration(tester).color, const Color(0xFF4399F1));
    });

    testWidgets('真实 WeekView 在 provider 切换后课程卡与整周色条同步变色', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final semester = Semester(
        id: 's-palette',
        name: '测试学期',
        startDate: DateTime(2026, 8, 31),
        totalWeeks: 18,
      );
      const fullWeek = FullWeekCourse(
        id: 'fw-palette',
        semesterId: 's-palette',
        name: '学术英语',
        weeks: [1, 2],
        colorValue: 0xFF5B8DEF,
      );
      final container = ProviderContainer(
        overrides: [
          activeSemesterProvider.overrideWith((ref) async => semester),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [course]),
          ),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const [fullWeek]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WeekView(
                selectedWeek: 1,
                now: () => DateTime(2026, 8, 31, 6, 30),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      Color fullWeekBarColor() {
        final box = tester.widget<DecoratedBox>(
          find
              .ancestor(
                of: find.text('学术英语 · 整周'),
                matching: find.byType(DecoratedBox),
              )
              .first,
        );
        return (box.decoration as BoxDecoration).color!;
      }

      expect(cardDecoration(tester).color, const Color(0xFF4399F1));
      expect(fullWeekBarColor(), const Color(0xFF4399F1));

      await container
          .read(coursePaletteStyleProvider.notifier)
          .setStyle(CoursePaletteStyle.nippon);
      await tester.pumpAndSettle();
      expect(cardDecoration(tester).color, const Color(0xFF40709D));
      expect(fullWeekBarColor(), const Color(0xFF40709D));

      await container
          .read(coursePaletteStyleProvider.notifier)
          .setStyle(CoursePaletteStyle.classic);
      await tester.pumpAndSettle();
      expect(cardDecoration(tester).color, const Color(0xFF4399F1));
      expect(fullWeekBarColor(), const Color(0xFF4399F1));
      expect(tester.takeException(), isNull);
    });

    test('桌面小组件同步负载随 paletteStyle 更新并绕过 _lastSync 去重', () async {
      final saved = captureWidgetSync();

      final semester = Semester(
        id: 's-widget',
        name: '小组件学期',
        startDate: DateTime(2026, 9, 7),
        totalWeeks: 18,
      );
      final container = ProviderContainer(
        overrides: [
          activeSemesterProvider.overrideWith((ref) async => semester),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const [course]),
          ),
          widgetServiceProvider.overrideWith(
            (ref) => WidgetService(ref, now: () => DateTime(2026, 9, 7, 6, 0)),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(sectionTimesProvider.notifier).setAllTimes(const {
        1: SectionTime('08:00', 45),
        2: SectionTime('08:55', 45),
      });

      final service = container.read(widgetServiceProvider);
      await service.updateWidget();
      var items =
          (jsonDecode(saved['occurrences'] as String) as List)
              .cast<Map<String, dynamic>>();
      expect(items, isNotEmpty);
      expect(items.first['color'], 0xFF4399F1);

      await container
          .read(coursePaletteStyleProvider.notifier)
          .setStyle(CoursePaletteStyle.nippon);
      await service.updateWidget();
      items =
          (jsonDecode(saved['occurrences'] as String) as List)
              .cast<Map<String, dynamic>>();
      expect(items.first['color'], 0xFF40709D);
      expect(items.first['color_dark'], 0xFF446E96);
    });
  });

  group('SettingsScreen 课程配色卡片', () {
    void expectNoForbiddenCopy() {
      expect(find.textContaining('线上当前色板'), findsNothing);
      expect(find.textContaining('浅实色白字'), findsNothing);
      expect(find.textContaining('字号/圆角不变'), findsNothing);
    }

    testWidgets('分段切换持久化生效、无多余说明文案', (tester) async {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'Recess',
        packageName: 'io.github.jiangkaiqi2005.recess',
        version: '1.2.4',
        buildNumber: '24',
        buildSignature: 'test',
      );
      final database = db.AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      SegmentedButton<CoursePaletteStyle> paletteSegmented() =>
          tester.widget<SegmentedButton<CoursePaletteStyle>>(
            find.byWidgetPredicate(
              (w) => w is SegmentedButton<CoursePaletteStyle>,
            ),
          );

      expect(find.text('课程配色'), findsOneWidget);
      expect(find.byIcon(Icons.palette_outlined), findsOneWidget);
      expect(find.text('经典原色 · 保留当前默认配色'), findsOneWidget);
      expect(paletteSegmented().selected, {CoursePaletteStyle.classic});
      expect(find.text('Aa'), findsNWidgets(8));
      expectNoForbiddenCopy();

      await tester.tap(find.text('蓝染和色'));
      await tester.pumpAndSettle();
      expect(
        container.read(coursePaletteStyleProvider),
        CoursePaletteStyle.nippon,
      );
      expect(paletteSegmented().selected, {CoursePaletteStyle.nippon});
      expect(find.text('蓝染和色 · 传统染织低饱和色，白字更清晰'), findsOneWidget);
      expectNoForbiddenCopy();
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('course_palette'), 'nippon');
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('经典原色'));
      await tester.pumpAndSettle();
      expect(
        container.read(coursePaletteStyleProvider),
        CoursePaletteStyle.classic,
      );
      expect(paletteSegmented().selected, {CoursePaletteStyle.classic});
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('course_palette'), 'classic');
      expect(tester.takeException(), isNull);
    });

    testWidgets('深色模式下切换蓝染和色展示深色色样且无异常', (tester) async {
      SharedPreferences.setMockInitialValues({});
      PackageInfo.setMockInitialValues(
        appName: 'Recess',
        packageName: 'io.github.jiangkaiqi2005.recess',
        version: '1.2.4',
        buildNumber: '24',
        buildSignature: 'test',
      );
      final database = db.AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('蓝染和色'));
      await tester.pumpAndSettle();
      expect(
        container.read(coursePaletteStyleProvider),
        CoursePaletteStyle.nippon,
      );
      expectNoForbiddenCopy();

      final swatchColors =
          tester
              .widgetList<Container>(
                find.ancestor(
                  of: find.text('Aa'),
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is Container &&
                        w.decoration is BoxDecoration &&
                        (w.decoration! as BoxDecoration).borderRadius ==
                            BorderRadius.circular(6),
                  ),
                ),
              )
              .map((c) => (c.decoration! as BoxDecoration).color!.toARGB32())
              .toList();
      expect(swatchColors, nipponDark);
      expect(tester.takeException(), isNull);
    });
  });

  group('搜索、详情与编辑页在 nippon 下的表现', () {
    for (final brightness in Brightness.values) {
      testWidgets('CourseSearchDelegate 与课程详情头图在 nippon ($brightness) 下渲染映射色', (
        tester,
      ) async {
        const course = Course(
          id: 'c-search',
          semesterId: 's1',
          name: '操作系统',
          dayOfWeek: 1,
          startSection: 1,
          endSection: 2,
          weeks: [1],
          colorValue: 0xFF4399F1,
        );
        final expected = Color(
          brightness == Brightness.dark ? 0xFF446E96 : 0xFF40709D,
        );
        final container = ProviderContainer(
          overrides: [
            scheduleFullWeekCoursesProvider.overrideWith(
              (ref) => Stream.value(const []),
            ),
            scheduleCoursesProvider.overrideWith(
              (ref) => Stream.value(const [course]),
            ),
            coursePlatformsProvider.overrideWith(
              (ref, key) => Stream.value(const []),
            ),
          ],
        );
        addTearDown(container.dispose);
        await container
            .read(coursePaletteStyleProvider.notifier)
            .setStyle(CoursePaletteStyle.nippon);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              theme:
                  brightness == Brightness.dark
                      ? AppTheme.dark
                      : AppTheme.light,
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    ref.watch(scheduleCoursesProvider);
                    return Column(
                      children: [
                        TextButton(
                          child: const Text('搜索'),
                          onPressed:
                              () => showSearch<Course?>(
                                context: context,
                                delegate: CourseSearchDelegate(ref),
                                query: '操作系统',
                              ),
                        ),
                        TextButton(
                          child: const Text('详情'),
                          onPressed:
                              () => showCourseDetailSheet(
                                context,
                                course,
                                const {},
                              ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('搜索'));
        await tester.pumpAndSettle();
        final leading =
            tester.widget<ListTile>(find.byType(ListTile)).leading!
                as Container;
        expect((leading.decoration! as BoxDecoration).color, expected);

        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('详情'));
        await tester.pumpAndSettle();
        final detailBand = tester.widget<Container>(
          find.byKey(const Key('course-detail-color-band')),
        );
        expect((detailBand.decoration! as BoxDecoration).color, expected);
        expect(tester.takeException(), isNull);
      });
    }

    Future<({db.AppDatabase database, ProviderContainer container})>
    pumpNipponEdit(WidgetTester tester, {required int rawColor}) async {
      await tester.binding.setSurfaceSize(const Size(400, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final database = db.AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      await tester.runAsync(() async {
        final semesters = SemesterRepository(database);
        await semesters.upsert(
          Semester(
            id: 's1',
            name: '学期',
            startDate: DateTime(2026, 9, 1),
            totalWeeks: 18,
          ),
        );
        await semesters.setActive('s1');
        await CourseRepository(database).upsert(
          Course(
            id: 'c1',
            semesterId: 's1',
            name: '操作系统',
            dayOfWeek: 1,
            startSection: 1,
            endSection: 2,
            weeks: const [1],
            colorValue: rawColor,
          ),
        );
      });

      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, __) => const Text('首页')),
          GoRoute(
            path: '/edit',
            builder: (_, __) => const CourseEditScreen(courseId: 'c1'),
          ),
        ],
      );
      addTearDown(router.dispose);

      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);
      await container
          .read(coursePaletteStyleProvider.notifier)
          .setStyle(CoursePaletteStyle.nippon);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            routerConfig: router,
            theme: AppTheme.light,
          ),
        ),
      );
      router.push('/edit');
      await tester.pumpAndSettle();
      return (database: database, container: container);
    }

    Finder swatch(int color) => find.byWidgetPredicate((widget) {
      if (widget is! Container || widget.decoration is! BoxDecoration) {
        return false;
      }
      final decoration = widget.decoration! as BoxDecoration;
      return decoration.shape == BoxShape.circle &&
          decoration.color == Color(color);
    });

    testWidgets('CourseEditScreen 在 nippon 下展示 8 个蓝染圆点、重点击已选色不改写存储色', (
      tester,
    ) async {
      final env = await pumpNipponEdit(tester, rawColor: 0xFF4399F1);

      final circles = find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
      );
      expect(circles, findsNWidgets(8));
      for (final color in nipponLight) {
        expect(swatch(color), findsOneWidget);
      }

      final selected = tester.widget<Container>(swatch(0xFF40709D));
      expect((selected.decoration! as BoxDecoration).border, isNotNull);
      expect(
        find.descendant(
          of: swatch(0xFF40709D),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );

      // 点击已选中的蓝染色样不应弄脏表单或改写原经典存储色。
      await tester.tap(swatch(0xFF40709D));
      await tester.pump();
      expect(env.container.read(courseFormProvider).colorValue, 0xFF4399F1);

      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      final saved = await tester.runAsync(
        () => CourseRepository(env.database).getCourse('c1'),
      );
      expect(saved?.colorValue, 0xFF4399F1);
      expect(find.text('首页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CourseEditScreen 在 nippon 下选择另一色样后保存为新蓝染色', (tester) async {
      final env = await pumpNipponEdit(tester, rawColor: 0xFF4399F1);

      await tester.tap(swatch(0xFF9B5C4F));
      await tester.pump();
      expect(env.container.read(courseFormProvider).colorValue, 0xFF9B5C4F);
      expect(
        find.descendant(
          of: swatch(0xFF9B5C4F),
          matching: find.byIcon(Icons.check),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: swatch(0xFF40709D),
          matching: find.byIcon(Icons.check),
        ),
        findsNothing,
      );

      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();
      final saved = await tester.runAsync(
        () => CourseRepository(env.database).getCourse('c1'),
      );
      expect(saved?.colorValue, 0xFF9B5C4F);
      expect(find.text('首页'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
