import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  }) {
    return CurrentTimeLineSettings(
      showInWeekView: showInWeekView ?? this.showInWeekView,
      showInDayView: showInDayView ?? this.showInDayView,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CurrentTimeLineSettings &&
          showInWeekView == other.showInWeekView &&
          showInDayView == other.showInDayView;

  @override
  int get hashCode => Object.hash(showInWeekView, showInDayView);
}

/// 课表当前时刻细线偏好 Provider，持久化到 SharedPreferences。
final currentTimeLineSettingsProvider = StateNotifierProvider<
    CurrentTimeLineSettingsNotifier, CurrentTimeLineSettings>((ref) {
  return CurrentTimeLineSettingsNotifier();
});

class CurrentTimeLineSettingsNotifier
    extends StateNotifier<CurrentTimeLineSettings> {
  static const String weekPrefKey = 'show_week_current_time_line';
  static const String dayPrefKey = 'show_day_current_time_line';

  bool _hasLocalWeekChange = false;
  bool _hasLocalDayChange = false;
  Future<void> _pendingWrite = Future.value();

  CurrentTimeLineSettingsNotifier() : super(const CurrentTimeLineSettings()) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final next = CurrentTimeLineSettings(
      showInWeekView: _hasLocalWeekChange
          ? state.showInWeekView
          : (prefs.getBool(weekPrefKey) ?? false),
      showInDayView: _hasLocalDayChange
          ? state.showInDayView
          : (prefs.getBool(dayPrefKey) ?? false),
    );
    if (next != state) {
      state = next;
    }
  }

  Future<void> setShowInWeekView(bool enabled) {
    if (!mounted) return Future.value();
    _hasLocalWeekChange = true;
    state = state.copyWith(showInWeekView: enabled);
    return _enqueueWrite(weekPrefKey, enabled);
  }

  Future<void> setShowInDayView(bool enabled) {
    if (!mounted) return Future.value();
    _hasLocalDayChange = true;
    state = state.copyWith(showInDayView: enabled);
    return _enqueueWrite(dayPrefKey, enabled);
  }

  Future<void> _enqueueWrite(String key, bool value) {
    final operation = _pendingWrite.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(key, value);
    });
    // 错误仍由本次调用返回，但不阻塞后续合法切换写入。
    _pendingWrite = operation.catchError((Object _) {});
    return operation;
  }
}
