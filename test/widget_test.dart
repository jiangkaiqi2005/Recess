// Smoke test for the recess app shell.
//
// This verifies the root widget tree builds without throwing. Detailed
// business-logic coverage lives in the unit test suites under test/.

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';
import 'package:recess/main.dart';

void main() {
  testWidgets('RecessApp builds without throwing', (WidgetTester tester) async {
    // RecessApp 会在根部安装全局构建失败兜底（ErrorWidget.builder）。
    // 测试框架在测试体一结束就校验该全局未被改动，因此必须在体内
    // （而非 addTearDown）手动恢复原值。
    final originalBuilder = ErrorWidget.builder;

    // Build the real app root inside a Riverpod scope. The router resolves
    // asynchronously; we only assert the widget tree mounts successfully.
    await tester.pumpWidget(const ProviderScope(child: RecessApp()));
    await tester.pump();

    expect(find.byType(MaterialApp), findsOneWidget);

    ErrorWidget.builder = originalBuilder;
  });

  testWidgets('启动配色跟随系统，切换后保留应用标识色并恢复手动选择', (tester) async {
    final originalBuilder = ErrorWidget.builder;
    final platform = tester.platformDispatcher;
    addTearDown(platform.clearPlatformBrightnessTestValue);
    SharedPreferences.setMockInitialValues({});
    platform.platformBrightnessTestValue = Brightness.light;
    try {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          activeSemesterProvider.overrideWith((ref) => Stream.value(null)),
          scheduleCoursesProvider.overrideWith((ref) => Stream.value(const [])),
          scheduleFullWeekCoursesProvider.overrideWith(
            (ref) => Stream.value(const []),
          ),
        ],
        child: const RecessApp(),
      ));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(RecessApp)),
        listen: false,
      );

      Future<void> checkTheme(Brightness expected) async {
        await tester.pumpAndSettle();
        expect(tester.widget<WidgetsApp>(find.byType(WidgetsApp)).color,
            AppColors.primaryLight);
        final screen = tester.element(find.byType(Scaffold).first);
        final theme = Theme.of(screen);
        expect(theme.brightness, expected);
        expect(theme.colorScheme.primary, expected == Brightness.dark
            ? AppColors.primaryDark
            : AppColors.primaryLight);
      }

      await checkTheme(Brightness.light);
      platform.platformBrightnessTestValue = Brightness.dark;
      await checkTheme(Brightness.dark);
      final prefs = container.read(appPreferencesProvider.notifier);
      await prefs.setThemeMode(ThemeMode.light);
      await checkTheme(Brightness.light);
      platform.platformBrightnessTestValue = Brightness.light;
      await prefs.setThemeMode(ThemeMode.dark);
      await checkTheme(Brightness.dark);
      container.invalidate(appPreferencesProvider);
      await checkTheme(Brightness.dark);
      await container
          .read(appPreferencesProvider.notifier)
          .setThemeMode(ThemeMode.system);
      await checkTheme(Brightness.light);
    } finally {
      ErrorWidget.builder = originalBuilder;
    }
  });
}
