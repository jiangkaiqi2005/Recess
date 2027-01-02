import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';

/// 可注入延迟与失败的内存 SharedPreferences，用于验证真实并发串行化与非投毒写队列。
class _ControllableSharedPreferences implements SharedPreferences {
  final Map<String, Object> store;
  final List<String> writeLog = [];
  Completer<void>? gateForNextWrite;
  Object? errorForNextWrite;

  _ControllableSharedPreferences([Map<String, Object>? initial])
    : store = Map<String, Object>.from(initial ?? const {});

  Future<bool> _write(String key, Object value) async {
    writeLog.add('start:$key=$value');
    final err = errorForNextWrite;
    if (err != null) {
      errorForNextWrite = null;
      throw err;
    }
    final gate = gateForNextWrite;
    if (gate != null) {
      gateForNextWrite = null;
      await gate.future;
    }
    store[key] = value;
    writeLog.add('end:$key=$value');
    return true;
  }

  @override
  int? getInt(String key) => store[key] as int?;

  @override
  String? getString(String key) => store[key] as String?;

  @override
  bool? getBool(String key) => store[key] as bool?;

  @override
  Future<bool> setInt(String key, int value) => _write(key, value);

  @override
  Future<bool> setString(String key, String value) => _write(key, value);

  @override
  Future<bool> setBool(String key, bool value) => _write(key, value);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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
        AppPreferencesKeys.themeMode: -1,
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
      expect(
        const ReminderSettings(enabled: true, leadMinutes: 15),
        const ReminderSettings(enabled: true, leadMinutes: 15),
      );
      expect(
        const ReminderSettings(enabled: true, leadMinutes: 15).hashCode,
        const ReminderSettings(enabled: true, leadMinutes: 15).hashCode,
      );
      expect(
        const ReminderSettings(enabled: true, leadMinutes: 15),
        isNot(const ReminderSettings(enabled: false, leadMinutes: 15)),
      );
      expect(
        const ReminderSettings(enabled: true, leadMinutes: 15),
        isNot(const ReminderSettings(enabled: true, leadMinutes: 30)),
      );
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

    test('加载完成前修改任意字段不被延迟的 _load() 覆盖，且未修改字段仍从磁盘恢复（覆盖全部 7 字段）', () async {
      final diskValues = <String, Object>{
        AppPreferencesKeys.themeMode: ThemeMode.dark.index,
        AppPreferencesKeys.coursePalette: CoursePaletteStyle.nippon.name,
        AppPreferencesKeys.hapticsEnabled: false,
        AppPreferencesKeys.showWeekCurrentTimeLine: true,
        AppPreferencesKeys.showDayCurrentTimeLine: true,
        AppPreferencesKeys.reminderEnabled: true,
        AppPreferencesKeys.reminderLeadMinutes: 30,
      };
      // 第一批：加载前修改 themeMode / haptics / weekTimeLine / reminderEnabled
      SharedPreferences.setMockInitialValues(diskValues);
      final notifierA = AppPreferencesNotifier();
      addTearDown(notifierA.dispose);

      await Future.wait([
        notifierA.setThemeMode(ThemeMode.light),
        notifierA.setHapticsEnabled(true),
        notifierA.setShowWeekCurrentTimeLine(false),
        notifierA.setReminderEnabled(false),
      ]);
      await pumpEventQueue();

      expect(
        notifierA.state,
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

      // 第二批：加载前修改其余 3 字段 coursePalette / dayTimeLine / reminderLead
      SharedPreferences.setMockInitialValues(diskValues);
      final notifierB = AppPreferencesNotifier();
      addTearDown(notifierB.dispose);

      await Future.wait([
        notifierB.setCoursePalette(CoursePaletteStyle.classic),
        notifierB.setShowDayCurrentTimeLine(false),
        notifierB.setReminderLeadMinutes(5),
      ]);
      await pumpEventQueue();

      expect(
        notifierB.state,
        const AppPreferences(
          themeMode: ThemeMode.dark,
          coursePalette: CoursePaletteStyle.classic,
          hapticsEnabled: false,
          currentTimeLine: CurrentTimeLineSettings(
            showInWeekView: true,
            showInDayView: false,
          ),
          reminder: ReminderSettings(enabled: true, leadMinutes: 5),
        ),
      );
      expect(AppHaptics.enabled, isFalse);
    });

    test('首笔写入延迟时后续写入严格按 FIFO 排队，不会乱序覆盖', () async {
      final fakePrefs = _ControllableSharedPreferences();
      final notifier = AppPreferencesNotifier(initialPrefs: fakePrefs);
      addTearDown(notifier.dispose);

      final firstWriteGate = Completer<void>();
      fakePrefs.gateForNextWrite = firstWriteGate;

      final f1 = notifier.setThemeMode(ThemeMode.dark);
      final f2 = notifier.setThemeMode(ThemeMode.light);
      await pumpEventQueue();

      // 第一笔写入尚未放行时，第二笔写入绝不提前开始。
      expect(
        fakePrefs.writeLog,
        ['start:${AppPreferencesKeys.themeMode}=${ThemeMode.dark.index}'],
      );

      firstWriteGate.complete();
      await Future.wait([f1, f2]);

      expect(fakePrefs.writeLog, [
        'start:${AppPreferencesKeys.themeMode}=${ThemeMode.dark.index}',
        'end:${AppPreferencesKeys.themeMode}=${ThemeMode.dark.index}',
        'start:${AppPreferencesKeys.themeMode}=${ThemeMode.light.index}',
        'end:${AppPreferencesKeys.themeMode}=${ThemeMode.light.index}',
      ]);
      expect(fakePrefs.getInt(AppPreferencesKeys.themeMode), ThemeMode.light.index);
    });

    test('单次写入异常向调用方抛出但不污染后续写队列；异步 _load() 异常静默降级默认值', () async {
      final fakePrefs = _ControllableSharedPreferences();
      final notifier = AppPreferencesNotifier(initialPrefs: fakePrefs);
      addTearDown(notifier.dispose);

      fakePrefs.errorForNextWrite = StateError('disk full');
      await expectLater(
        notifier.setThemeMode(ThemeMode.dark),
        throwsA(isA<StateError>()),
      );

      // 队列未被投毒：后续合法写入正常落盘。
      await notifier.setThemeMode(ThemeMode.light);
      expect(fakePrefs.getInt(AppPreferencesKeys.themeMode), ThemeMode.light.index);

      // 异步 _load() 底层通道异常时静默保留默认值，不抛未捕获异常。
      final fallbackNotifier = AppPreferencesNotifier(
        loadPrefs: () async => throw StateError('channel broken'),
      );
      addTearDown(fallbackNotifier.dispose);
      await pumpEventQueue();
      expect(fallbackNotifier.state, const AppPreferences());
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
