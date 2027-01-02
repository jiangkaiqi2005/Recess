import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/utils/week_calculator.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 2026-12-23 是周三，周一为 12-21，开学日 12-07 时处于第 3 周。
  final now = DateTime(2026, 12, 23, 10);
  final semester = Semester(
    id: 'semester',
    name: '测试学期',
    startDate: DateTime(2026, 12, 7),
    totalWeeks: 18,
  );
  const headerKey = Key('week-view-day-header-indicator');

  Future<void> pumpHeader(WidgetTester tester, int selectedWeek) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(semester)),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
          scheduleCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: WeekView(
              selectedWeek: selectedWeek,
              now: () => now,
              onTapDayHeader: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder headerText(String text) => find.descendant(
        of: find.byKey(headerKey),
        matching: find.text(text),
      );

  void expectNoPrimaryPillBackground(WidgetTester tester, Finder dateFinder) {
    final scheme = Theme.of(tester.element(dateFinder)).colorScheme;
    var stoppedAtHeader = false;
    tester.element(dateFinder).visitAncestorElements((element) {
      if (element.widget.key == headerKey) {
        stoppedAtHeader = true;
        return false;
      }
      final widget = element.widget;
      if (widget is Container) {
        final decoration = widget.decoration;
        expect(
          decoration is BoxDecoration ? decoration.color : widget.color,
          isNot(scheme.primary),
        );
      } else if (widget is DecoratedBox) {
        final decoration = widget.decoration;
        expect(
          decoration is BoxDecoration ? decoration.color : null,
          isNot(scheme.primary),
        );
      } else if (widget is ColoredBox) {
        expect(widget.color, isNot(scheme.primary));
      }
      return true;
    });
    expect(stoppedAtHeader, isTrue);
  }

  testWidgets('当前周今天的「周X」与日期数字为主色加粗文字且无椭圆底色胶囊', (tester) async {
    expect(teachingWeekOf(semester, now), 3);
    await pumpHeader(tester, 3);

    final headerContext = tester.element(find.byKey(headerKey));
    final theme = Theme.of(headerContext);
    final todayDayLabel = '周${AppConstants.weekdayLabels[now.weekday - 1]}';
    final todayDayText = tester.widget<Text>(headerText(todayDayLabel));
    final todayDateText = tester.widget<Text>(headerText('${now.day}'));

    expect(headerText(todayDayLabel), findsOneWidget);
    expect(headerText('${now.day}'), findsOneWidget);

    expect(todayDayText.style?.color, theme.colorScheme.primary);
    expect(todayDayText.style?.fontWeight, FontWeight.bold);
    expect(todayDateText.style?.color, theme.colorScheme.primary);
    expect(todayDateText.style?.fontWeight, FontWeight.bold);
    expectNoPrimaryPillBackground(tester, headerText('${now.day}'));

    for (var day = 1; day <= 7; day++) {
      if (day == now.weekday) continue;
      final date = dateForWeekday(semester.startDate, 3, day);
      final label = '周${AppConstants.weekdayLabels[day - 1]}';
      final labelStyle = tester.widget<Text>(headerText(label)).style;
      final dateStyle = tester.widget<Text>(headerText('${date.day}')).style;
      expect(labelStyle?.color, isNot(theme.colorScheme.primary));
      expect(dateStyle?.color, isNot(theme.colorScheme.primary));
    }
  });

  testWidgets('非当前周查看时今天对应列不做主色高亮', (tester) async {
    await pumpHeader(tester, 4);

    final theme = Theme.of(tester.element(find.byKey(headerKey)));
    final label = '周${AppConstants.weekdayLabels[now.weekday - 1]}';
    final date = dateForWeekday(semester.startDate, 4, now.weekday);
    final labelStyle = tester.widget<Text>(headerText(label)).style;
    final dateStyle = tester.widget<Text>(headerText('${date.day}')).style;

    expect(labelStyle?.color, isNot(theme.colorScheme.primary));
    expect(dateStyle?.color, isNot(theme.colorScheme.primary));
  });
}
