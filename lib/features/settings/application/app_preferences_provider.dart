import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';

/// 应用标量偏好的 `SharedPreferences` 持久化键名（升级兼容，不可随意更改）。
abstract final class AppPreferencesKeys {
  static const String themeMode = 'theme_mode';
  static const String coursePalette = 'course_palette';
  static const String hapticsEnabled = 'haptics_enabled';
  static const String showWeekCurrentTimeLine = 'show_week_current_time_line';
  static const String showDayCurrentTimeLine = 'show_day_current_time_line';
  static const String reminderEnabled = 'reminder_enabled';
  static const String reminderLeadMinutes = 'reminder_lead_minutes';
}

/// 课表当前时刻细线显示偏好：整周视图与今日单日视图各自独立开关，默认均关闭。
class CurrentTimeLineSettings {
  final bool showInWeekView;
  final bool showInDayView;

  const CurrentTimeLineSettings({
    this.showInWeekView = false,
    this.showInDayView = false,
  });

  CurrentTimeLineSettings copyWith({
    bool? showInWeekView,
    bool? showInDayView,
  }) => CurrentTimeLineSettings(
    showInWeekView: showInWeekView ?? this.showInWeekView,
    showInDayView: showInDayView ?? this.showInDayView,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CurrentTimeLineSettings &&
          showInWeekView == other.showInWeekView &&
          showInDayView == other.showInDayView;

  @override
  int get hashCode => Object.hash(showInWeekView, showInDayView);
}

/// 课前提醒的设置项。
class ReminderSettings {
  final bool enabled;
  final int leadMinutes;

  const ReminderSettings({this.enabled = false, this.leadMinutes = 10});

  ReminderSettings copyWith({bool? enabled, int? leadMinutes}) =>
      ReminderSettings(
        enabled: enabled ?? this.enabled,
        leadMinutes: leadMinutes ?? this.leadMinutes,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderSettings &&
          enabled == other.enabled &&
          leadMinutes == other.leadMinutes;

  @override
  int get hashCode => Object.hash(enabled, leadMinutes);
}

/// 可选的提前提醒分钟数。
const List<int> reminderLeadOptions = [5, 10, 15, 30];

/// 全部标量用户偏好的不可变快照。
class AppPreferences {
  final ThemeMode themeMode;
  final CoursePaletteStyle coursePalette;
  final bool hapticsEnabled;
  final CurrentTimeLineSettings currentTimeLine;
  final ReminderSettings reminder;

  const AppPreferences({
    this.themeMode = ThemeMode.system,
    this.coursePalette = CoursePaletteStyle.classic,
    this.hapticsEnabled = true,
    this.currentTimeLine = const CurrentTimeLineSettings(),
    this.reminder = const ReminderSettings(),
  });

  AppPreferences copyWith({
    ThemeMode? themeMode,
    CoursePaletteStyle? coursePalette,
    bool? hapticsEnabled,
    CurrentTimeLineSettings? currentTimeLine,
    ReminderSettings? reminder,
  }) => AppPreferences(
    themeMode: themeMode ?? this.themeMode,
    coursePalette: coursePalette ?? this.coursePalette,
    hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
    currentTimeLine: currentTimeLine ?? this.currentTimeLine,
    reminder: reminder ?? this.reminder,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppPreferences &&
          themeMode == other.themeMode &&
          coursePalette == other.coursePalette &&
          hapticsEnabled == other.hapticsEnabled &&
          currentTimeLine == other.currentTimeLine &&
          reminder == other.reminder;

  @override
  int get hashCode => Object.hash(
    themeMode,
    coursePalette,
    hapticsEnabled,
    currentTimeLine,
    reminder,
  );
}

/// 启动预热注入的 [SharedPreferences] 实例；未注入时由 [AppPreferencesNotifier] 异步回退加载。
final initialSharedPreferencesProvider = Provider<SharedPreferences?>(
  (ref) => null,
);

/// 应用标量偏好单一状态源与持久化队列。
final appPreferencesProvider =
    StateNotifierProvider<AppPreferencesNotifier, AppPreferences>(
      (ref) => AppPreferencesNotifier(
        initialPrefs: ref.watch(initialSharedPreferencesProvider),
      ),
    );

/// 主题模式只读切片（仅在 themeMode 变化时重建订阅者）。
final themeModeProvider = Provider<ThemeMode>(
  (ref) => ref.watch(appPreferencesProvider.select((p) => p.themeMode)),
);

/// 课程配色方案只读切片（经典原色 / 蓝染和色）。
final coursePaletteStyleProvider = Provider<CoursePaletteStyle>(
  (ref) => ref.watch(appPreferencesProvider.select((p) => p.coursePalette)),
);

/// 触感反馈总开关只读切片。
final hapticsEnabledProvider = Provider<bool>(
  (ref) => ref.watch(appPreferencesProvider.select((p) => p.hapticsEnabled)),
);

/// 当前时刻细线偏好只读切片。
final currentTimeLineSettingsProvider = Provider<CurrentTimeLineSettings>(
  (ref) => ref.watch(appPreferencesProvider.select((p) => p.currentTimeLine)),
);

/// 课前提醒偏好只读切片。
final reminderSettingsProvider = Provider<ReminderSettings>(
  (ref) => ref.watch(appPreferencesProvider.select((p) => p.reminder)),
);

enum _PrefField {
  themeMode,
  coursePalette,
  hapticsEnabled,
  weekTimeLine,
  dayTimeLine,
  reminderEnabled,
  reminderLead,
}

/// 统一管理应用标量偏好的同步/异步水合、按字段防覆盖保护、串行写盘队列与触感同步。
class AppPreferencesNotifier extends StateNotifier<AppPreferences> {
  final SharedPreferences? _initialPrefs;
  final Future<SharedPreferences> Function() _loadPrefs;
  final Set<_PrefField> _dirty = <_PrefField>{};
  Future<void> _pendingWrite = Future.value();

  AppPreferencesNotifier({
    SharedPreferences? initialPrefs,
    Future<SharedPreferences> Function()? loadPrefs,
  }) : _initialPrefs = initialPrefs,
       _loadPrefs = loadPrefs ?? SharedPreferences.getInstance,
       super(
         initialPrefs == null
             ? const AppPreferences()
             : _decodeAll(initialPrefs),
       ) {
    AppHaptics.enabled = state.hapticsEnabled;
    if (initialPrefs == null) {
      _load();
    }
  }

  static ThemeMode _parseThemeMode(int? index) {
    if (index != null && index >= 0 && index < ThemeMode.values.length) {
      return ThemeMode.values[index];
    }
    return ThemeMode.system;
  }

  static CoursePaletteStyle _parseCoursePalette(String? raw) {
    for (final style in CoursePaletteStyle.values) {
      if (style.name == raw) return style;
    }
    return CoursePaletteStyle.classic;
  }

  static AppPreferences _decodeAll(SharedPreferences prefs) => AppPreferences(
    themeMode: _parseThemeMode(prefs.getInt(AppPreferencesKeys.themeMode)),
    coursePalette: _parseCoursePalette(
      prefs.getString(AppPreferencesKeys.coursePalette),
    ),
    hapticsEnabled: prefs.getBool(AppPreferencesKeys.hapticsEnabled) ?? true,
    currentTimeLine: CurrentTimeLineSettings(
      showInWeekView:
          prefs.getBool(AppPreferencesKeys.showWeekCurrentTimeLine) ?? false,
      showInDayView:
          prefs.getBool(AppPreferencesKeys.showDayCurrentTimeLine) ?? false,
    ),
    reminder: ReminderSettings(
      enabled: prefs.getBool(AppPreferencesKeys.reminderEnabled) ?? false,
      leadMinutes: prefs.getInt(AppPreferencesKeys.reminderLeadMinutes) ?? 10,
    ),
  );

  Future<void> _load() async {
    final SharedPreferences prefs;
    try {
      prefs = await _loadPrefs();
    } catch (_) {
      // 平台通道异常时静默保留默认值，不向根 Zone 抛出未捕获异常。
      return;
    }
    if (!mounted) return;
    final loaded = _decodeAll(prefs);
    final next = AppPreferences(
      themeMode:
          _dirty.contains(_PrefField.themeMode)
              ? state.themeMode
              : loaded.themeMode,
      coursePalette:
          _dirty.contains(_PrefField.coursePalette)
              ? state.coursePalette
              : loaded.coursePalette,
      hapticsEnabled:
          _dirty.contains(_PrefField.hapticsEnabled)
              ? state.hapticsEnabled
              : loaded.hapticsEnabled,
      currentTimeLine: CurrentTimeLineSettings(
        showInWeekView:
            _dirty.contains(_PrefField.weekTimeLine)
                ? state.currentTimeLine.showInWeekView
                : loaded.currentTimeLine.showInWeekView,
        showInDayView:
            _dirty.contains(_PrefField.dayTimeLine)
                ? state.currentTimeLine.showInDayView
                : loaded.currentTimeLine.showInDayView,
      ),
      reminder: ReminderSettings(
        enabled:
            _dirty.contains(_PrefField.reminderEnabled)
                ? state.reminder.enabled
                : loaded.reminder.enabled,
        leadMinutes:
            _dirty.contains(_PrefField.reminderLead)
                ? state.reminder.leadMinutes
                : loaded.reminder.leadMinutes,
      ),
    );
    if (!_dirty.contains(_PrefField.hapticsEnabled)) {
      AppHaptics.enabled = next.hapticsEnabled;
    }
    if (next != state) {
      state = next;
    }
  }

  Future<void> setThemeMode(ThemeMode mode) => _updateField(
    _PrefField.themeMode,
    (current) => current.copyWith(themeMode: mode),
    (prefs) => prefs.setInt(AppPreferencesKeys.themeMode, mode.index),
  );

  Future<void> setCoursePalette(CoursePaletteStyle style) => _updateField(
    _PrefField.coursePalette,
    (current) => current.copyWith(coursePalette: style),
    (prefs) => prefs.setString(AppPreferencesKeys.coursePalette, style.name),
  );

  Future<void> setHapticsEnabled(bool enabled) {
    if (!mounted) return Future.value();
    AppHaptics.enabled = enabled;
    return _updateField(
      _PrefField.hapticsEnabled,
      (current) => current.copyWith(hapticsEnabled: enabled),
      (prefs) => prefs.setBool(AppPreferencesKeys.hapticsEnabled, enabled),
    );
  }

  Future<void> setShowWeekCurrentTimeLine(bool enabled) => _updateField(
    _PrefField.weekTimeLine,
    (current) => current.copyWith(
      currentTimeLine: current.currentTimeLine.copyWith(
        showInWeekView: enabled,
      ),
    ),
    (prefs) =>
        prefs.setBool(AppPreferencesKeys.showWeekCurrentTimeLine, enabled),
  );

  Future<void> setShowDayCurrentTimeLine(bool enabled) => _updateField(
    _PrefField.dayTimeLine,
    (current) => current.copyWith(
      currentTimeLine: current.currentTimeLine.copyWith(showInDayView: enabled),
    ),
    (prefs) =>
        prefs.setBool(AppPreferencesKeys.showDayCurrentTimeLine, enabled),
  );

  Future<void> setReminderEnabled(bool enabled) => _updateField(
    _PrefField.reminderEnabled,
    (current) =>
        current.copyWith(reminder: current.reminder.copyWith(enabled: enabled)),
    (prefs) => prefs.setBool(AppPreferencesKeys.reminderEnabled, enabled),
  );

  Future<void> setReminderLeadMinutes(int minutes) => _updateField(
    _PrefField.reminderLead,
    (current) => current.copyWith(
      reminder: current.reminder.copyWith(leadMinutes: minutes),
    ),
    (prefs) => prefs.setInt(AppPreferencesKeys.reminderLeadMinutes, minutes),
  );

  Future<void> _updateField(
    _PrefField field,
    AppPreferences Function(AppPreferences current) update,
    Future<void> Function(SharedPreferences prefs) write,
  ) {
    if (!mounted) return Future.value();
    _dirty.add(field);
    state = update(state);
    final operation = _pendingWrite.then((_) async {
      final prefs = _initialPrefs ?? await _loadPrefs();
      await write(prefs);
    });
    // 错误仍由本次调用返回，但不阻塞后续合法切换写入。
    _pendingWrite = operation.catchError((Object _) {});
    return operation;
  }
}
