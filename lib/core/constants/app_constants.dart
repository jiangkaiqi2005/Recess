/// 课程配色方案：经典原色（默认）或蓝染和色。
enum CoursePaletteStyle { classic, nippon }

/// 应用级常量与默认节次时间表（示例，可按学校自定义）。
class AppConstants {
  static const appName = 'recess';

  /// 课程默认色（冷暖平衡色板的蓝色，ARGB）。
  static const int defaultCourseColor = 0xFF4399F1;

  /// 一周七天的单字标签（一…日），`dayOfWeek` 1=周一 … 7=周日。
  /// 带“周”的写法由它派生：`'周${AppConstants.weekdayLabels[i]}'`。
  static const List<String> weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

  /// 默认节次 -> 开始时间（24h），用于时间轴展示。
  static const Map<int, String> sectionStartTimes = {
    1: '08:00',
    2: '08:55',
    3: '10:00',
    4: '10:55',
    5: '14:00',
    6: '14:55',
    7: '16:00',
    8: '16:55',
    9: '19:00',
    10: '19:55',
    11: '20:50',
    12: '21:45',
  };

  /// 一天最多支持 16 节；13-16 节默认不预设时间，可在设置中按学校作息填写。
  static const int maxSections = 16;

  /// 默认每节课时长（分钟）。
  static const int defaultSectionDuration = 45;

  /// 冷暖平衡、20% 柔化后的浅色色板，也是持久化的颜色标识。
  /// 编辑页色板、导入自动配色、ICS 解析配色共用这一份，保证全 App 一致。
  static const List<int> coursePalette = [
    0xFF4399F1,
    0xFF4BA89A,
    0xFFE3753F,
    0xFF7C83E7,
    0xFFE36679,
    0xFF46A4C1,
    0xFFB28C6D,
    0xFF53A88D,
  ];

  static const List<int> _courseDarkPalette = [
    0xFF217BD1,
    0xFF298B7E,
    0xFFC3581D,
    0xFF6266C7,
    0xFFC2485D,
    0xFF2287A3,
    0xFF947052,
    0xFF348B72,
  ];

  static const List<int> _legacyCoursePalette = [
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

  /// 蓝染和色浅色八色，也是蓝染模式下写入课程的颜色标识。
  static const List<int> _nipponCoursePalette = [
    0xFF40709D,
    0xFF9B5C4F,
    0xFF38776F,
    0xFF70659C,
    0xFF836935,
    0xFF995875,
    0xFF59744D,
    0xFF7E685A,
  ];

  static const List<int> _courseNipponDarkPalette = [
    0xFF446E96,
    0xFF955C50,
    0xFF3E746D,
    0xFF6D6595,
    0xFF7F683A,
    0xFF945972,
    0xFF59724E,
    0xFF7B675B,
  ];

  /// 经典十八色（旧十色 + 现行八色）到蓝染槽位的显式映射，仅显示时解析。
  static const Map<int, int> _nipponSlotByLegacyColor = {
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

  /// 编辑页色样列表：nippon 返回蓝染浅色八色，classic 返回经典八色。
  static List<int> courseSwatchPalette(CoursePaletteStyle style) =>
      switch (style) {
        CoursePaletteStyle.classic => coursePalette,
        CoursePaletteStyle.nippon => _nipponCoursePalette,
      };

  /// 新旧色板共用的索引；经典模式下旧十色仅在显示时按原索引循环映射到八色。
  /// 自定义颜色返回 null，不更改数据库或备份里的原始值。
  static int? coursePaletteIndex(
    int value, {
    CoursePaletteStyle style = CoursePaletteStyle.classic,
  }) {
    switch (style) {
      case CoursePaletteStyle.nippon:
        final index = _nipponCoursePalette.indexOf(value);
        return index >= 0 ? index : _nipponSlotByLegacyColor[value];
      case CoursePaletteStyle.classic:
        final index = coursePalette.indexOf(value);
        if (index >= 0) return index;
        final legacyIndex = _legacyCoursePalette.indexOf(value);
        return legacyIndex < 0 ? null : legacyIndex % coursePalette.length;
    }
  }

  /// 解析所选方案与主题下的最终显示色；冻结色值不再二次柔化，自定义颜色原样返回。
  static int courseDisplayColor(
    int value, {
    bool dark = false,
    CoursePaletteStyle style = CoursePaletteStyle.classic,
  }) {
    final index = coursePaletteIndex(value, style: style);
    if (index == null) return value;
    return switch (style) {
      CoursePaletteStyle.classic =>
        (dark ? _courseDarkPalette : coursePalette)[index],
      CoursePaletteStyle.nippon =>
        (dark ? _courseNipponDarkPalette : _nipponCoursePalette)[index],
    };
  }

  /// 按序取色：导入课表时给相邻课程分配不同的柔和色。
  static int courseAutoColor(int index) =>
      coursePalette[index % coursePalette.length];
}
