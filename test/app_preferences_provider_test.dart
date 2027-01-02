import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppHaptics.resetForTest();
  });

  tearDown(() {
    AppHaptics.resetForTest();
  });

  group('AppPreferencesNotifier 接口行为', () {
    test('通过 initialSharedPreferencesProvider 预热时首帧同步还原全部偏好并同步触感开关', () async {
      SharedPreferences.setMockInitialValues({
        AppPreferencesKeys.themeMode: ThemeMode.dark.index,
        AppPreferencesKeys.coursePalette: CoursePaletteStyle.nippon.name,
        AppPreferencesKeys.hapticsEnabled: false,
        AppPreferencesKeys.showWeekCurrentTimeLine: true,
        AppPreferencesKeys.showDayCurrentTimeLine: true,
        AppPreferencesKeys.reminderEnabled: true,
        AppPreferencesKeys.reminderLeadMinutes: 15,
      });
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [initialSharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      // 不等待异步队列，首帧即读取到完整持久化值。
      expect(
        container.read(appPreferencesProvider),
        const AppPreferences(
          themeMode: ThemeMode.dark,
          coursePalette: CoursePaletteStyle.nippon,
          hapticsEnabled: false,
          currentTimeLine: CurrentTimeLineSettings(
            showInWeekView: true,
            showInDayView: true,
          ),
          reminder: ReminderSettings(enabled: true, leadMinutes: 15),
        ),
      );
      expect(AppHaptics.enabled, isFalse);
      expect(container.read(themeModeProvider), ThemeMode.dark);
      expect(container.read(coursePaletteStyleProvider), CoursePaletteStyle.nippon);
      expect(container.read(hapticsEnabledProvider), isFalse);
      expect(
        container.read(currentTimeLineSettingsProvider),
        const CurrentTimeLineSettings(showInWeekView: true, showInDayView: true),
      );
      expect(
        container.read(reminderSettingsProvider),
        const ReminderSettings(enabled: true, leadMinutes: 15),
      );
    });

    test('未预热时异步加载全部偏好；越界或未知存储值安全回退默认值且默认值不触发多余通知', () async {
      SharedPreferences.setMockInitialValues({
        AppPreferencesKeys.themeMode: 999,
        AppPreferencesKeys.coursePalette: 'mystery',
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);

      var reminderNotifications = 0;
      container.listen(reminderSettingsProvider, (_, __) {
        reminderNotifications++;
      });

      await pumpEventQueue();

      expect(container.read(appPreferencesProvider), const AppPreferences());
      expect(reminderNotifications, 0);
    });

    test('全部 7 个 setter 更新状态、持久化到原键名并同步 AppHaptics.enabled，新实例可完整恢复', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpEventQueue();

      final notifier = container.read(appPreferencesProvider.notifier);
      await notifier.setThemeMode(ThemeMode.light);
      await notifier.setCoursePalette(CoursePaletteStyle.nippon);
      await notifier.setHapticsEnabled(false);
      await notifier.setShowWeekCurrentTimeLine(true);
      await notifier.setShowDayCurrentTimeLine(true);
      await notifier.setReminderEnabled(true);
      await notifier.setReminderLeadMinutes(30);

      expect(AppHaptics.enabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(AppPreferencesKeys.themeMode), ThemeMode.light.index);
      expect(prefs.getString(AppPreferencesKeys.coursePalette), 'nippon');
      expect(prefs.getBool(AppPreferencesKeys.hapticsEnabled), isFalse);
      expect(prefs.getBool(AppPreferencesKeys.showWeekCurrentTimeLine), isTrue);
      expect(prefs.getBool(AppPreferencesKeys.showDayCurrentTimeLine), isTrue);
      expect(prefs.getBool(AppPreferencesKeys.reminderEnabled), isTrue);
      expect(prefs.getInt(AppPreferencesKeys.reminderLeadMinutes), 30);

      final restored = ProviderContainer();
      addTearDown(restored.dispose);
      restored.read(appPreferencesProvider);
      await pumpEventQueue();
      expect(
        restored.read(appPreferencesProvider),
        container.read(appPreferencesProvider),
      );
    });

    test('异步加载完成前 dispose 及 dispose 后调用 setter 均不抛出 StateError', () async {
      SharedPreferences.setMockInitialValues({
        AppPreferencesKeys.themeMode: ThemeMode.dark.index,
        AppPreferencesKeys.reminderEnabled: true,
        AppPreferencesKeys.hapticsEnabled: false,
      });
      final notifier = AppPreferencesNotifier();
      notifier.dispose();
      await notifier.setThemeMode(ThemeMode.light);
      await notifier.setHapticsEnabled(false);
      await pumpEventQueue();
    });

    test('加载完成前修改任意字段不被延迟的 _load() 覆盖，且未修改字段仍从磁盘恢复', () async {
      SharedPreferences.setMockInitialValues({
        AppPreferencesKeys.themeMode: ThemeMode.dark.index,
        AppPreferencesKeys.coursePalette: CoursePaletteStyle.nippon.name,
        AppPreferencesKeys.hapticsEnabled: false,
        AppPreferencesKeys.showWeekCurrentTimeLine: true,
        AppPreferencesKeys.showDayCurrentTimeLine: true,
        AppPreferencesKeys.reminderEnabled: true,
        AppPreferencesKeys.reminderLeadMinutes: 30,
      });
      final notifier = AppPreferencesNotifier();
      addTearDown(notifier.dispose);

      // 加载完成前立刻改写 themeMode / haptics / weekTimeLine / reminderEnabled
      final writes = Future.wait([
        notifier.setThemeMode(ThemeMode.light),
        notifier.setHapticsEnabled(true),
        notifier.setShowWeekCurrentTimeLine(false),
        notifier.setReminderEnabled(false),
      ]);
      await writes;
      await pumpEventQueue();

      expect(
        notifier.state,
        const AppPreferences(
          themeMode: ThemeMode.light,
          coursePalette: CoursePaletteStyle.nippon,
          hapticsEnabled: true,
          currentTimeLine: CurrentTimeLineSettings(
            showInWeekView: false,
            showInDayView: true,
          ),
          reminder: ReminderSettings(enabled: false, leadMinutes: 30),
        ),
      );
      expect(AppHaptics.enabled, isTrue);
    });

    test('连续快速切换按 FIFO 顺序串行落盘，最终值一致', () async {
      final notifier = AppPreferencesNotifier();
      addTearDown(notifier.dispose);
      await pumpEventQueue();

      final f1 = notifier.setThemeMode(ThemeMode.dark);
      final f2 = notifier.setThemeMode(ThemeMode.light);
      final f3 = notifier.setThemeMode(ThemeMode.system);
      await Future.wait([f1, f2, f3]);

      expect(notifier.state.themeMode, ThemeMode.system);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(AppPreferencesKeys.themeMode), ThemeMode.system.index);
    });

    test('修改无关字段不触发其他切片 Provider 重建', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await pumpEventQueue();

      var themeChanges = 0;
      var paletteChanges = 0;
      var reminderChanges = 0;
      container.listen(themeModeProvider, (_, __) => themeChanges++);
      container.listen(coursePaletteStyleProvider, (_, __) => paletteChanges++);
      container.listen(reminderSettingsProvider, (_, __) => reminderChanges++);

      await container
          .read(appPreferencesProvider.notifier)
          .setShowWeekCurrentTimeLine(true);

      expect(themeChanges, 0);
      expect(paletteChanges, 0);
      expect(reminderChanges, 0);
    });
  });
}
