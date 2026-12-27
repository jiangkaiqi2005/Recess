import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';

/// 触感反馈总开关（默认开启），持久化到 SharedPreferences 并同步到 [AppHaptics]。
final hapticsEnabledProvider =
    StateNotifierProvider<HapticsSettingsNotifier, bool>((ref) {
  return HapticsSettingsNotifier();
});

class HapticsSettingsNotifier extends StateNotifier<bool> {
  static const _key = 'haptics_enabled';

  HapticsSettingsNotifier() : super(true) {
    AppHaptics.enabled = true;
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getBool(_key);
    if (saved != null && mounted) {
      state = saved;
      AppHaptics.enabled = saved;
    }
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    AppHaptics.enabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, enabled);
  }
}
