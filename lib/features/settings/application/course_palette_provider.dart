import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';

/// 课程配色方案：经典原色 / 蓝染和色。持久化到 SharedPreferences。
final coursePaletteStyleProvider =
    StateNotifierProvider<CoursePaletteStyleNotifier, CoursePaletteStyle>((
      ref,
    ) {
      return CoursePaletteStyleNotifier();
    });

class CoursePaletteStyleNotifier extends StateNotifier<CoursePaletteStyle> {
  static const _key = 'course_palette';

  bool _hasLocalChange = false;
  Future<void> _pendingWrite = Future.value();

  CoursePaletteStyleNotifier() : super(CoursePaletteStyle.classic) {
    _load();
  }

  static CoursePaletteStyle _parseStyle(String? raw) {
    for (final style in CoursePaletteStyle.values) {
      if (style.name == raw) return style;
    }
    return CoursePaletteStyle.classic;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || _hasLocalChange) return;
    final loaded = _parseStyle(prefs.getString(_key));
    if (loaded != state) {
      state = loaded;
    }
  }

  Future<void> setStyle(CoursePaletteStyle style) {
    if (!mounted) return Future.value();
    _hasLocalChange = true;
    state = style;
    final operation = _pendingWrite.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, style.name);
    });
    // 错误仍由本次调用返回，但不阻塞后续的合法切换写入。
    _pendingWrite = operation.catchError((Object _) {});
    return operation;
  }
}
