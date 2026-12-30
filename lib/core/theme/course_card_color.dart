import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:recess/core/constants/app_constants.dart';

final Map<int, Color> _customCourseColorCache = <int, Color>{};

/// 解析课程卡片在白字场景下的填充色：
/// - 所选方案色板与兼容旧色直接使用冻结的主题色值（见 `AppConstants.courseDisplayColor`）；
/// - 自定义 ARGB 保留白字可读性处理（压暗至对纯白对比度 ≥ 3:1，深色模式再适度压暗）并缓存结果。
Color courseCardColor(
  Color base,
  Brightness brightness, {
  CoursePaletteStyle paletteStyle = CoursePaletteStyle.classic,
}) {
  final value = base.toARGB32();
  if (AppConstants.coursePaletteIndex(value, style: paletteStyle) != null) {
    return Color(AppConstants.courseDisplayColor(
      value,
      dark: brightness == Brightness.dark,
      style: paletteStyle,
    ));
  }
  final cacheKey = (value << 1) | (brightness == Brightness.dark ? 1 : 0);
  final cached = _customCourseColorCache[cacheKey];
  if (cached != null) return cached;

  var hsl = HSLColor.fromColor(base);
  var color = base;
  while (_contrastWithWhite(color) < 3.0 && hsl.lightness > 0) {
    hsl = hsl.withLightness(math.max(0, hsl.lightness - 0.01));
    color = hsl.toColor();
  }
  if (brightness == Brightness.dark) {
    color = hsl.withLightness(hsl.lightness * 0.82).toColor();
  }
  if (_customCourseColorCache.length >= 64) {
    _customCourseColorCache.clear();
  }
  _customCourseColorCache[cacheKey] = color;
  return color;
}

double _contrastWithWhite(Color background) =>
    1.05 / (background.computeLuminance() + 0.05);
