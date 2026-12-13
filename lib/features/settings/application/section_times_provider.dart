import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/constants/app_constants.dart';
import '../domain/section_time.dart';
import '../domain/section_time_shift.dart';

// 保持现有调用方的模型导入路径兼容。
export '../domain/section_time.dart';

/// 节次时间预设模板。
class SectionTimeTemplate {
  final String name;
  final int duration;
  final Map<int, String> startTimes;

  const SectionTimeTemplate({
    required this.name,
    required this.duration,
    required this.startTimes,
  });

  Map<int, SectionTime> toTimes() => {
    for (var i = 1; i <= AppConstants.maxSections; i++)
      i: SectionTime(startTimes[i] ?? '', duration),
  };
}

const _standard = SectionTimeTemplate(
  name: '标准 45 分钟制',
  duration: AppConstants.defaultSectionDuration,
  startTimes: AppConstants.sectionStartTimes,
);

/// 常用节次时间模板。
const List<SectionTimeTemplate> sectionTimeTemplates = [
  _standard,
  SectionTimeTemplate(
    name: '90 分钟大节课制',
    duration: 90,
    startTimes: {
      1: '08:00',
      2: '09:45',
      3: '14:00',
      4: '15:45',
      5: '19:00',
      6: '20:45',
    },
  ),
  SectionTimeTemplate(
    name: '50 分钟制',
    duration: 50,
    startTimes: {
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
    },
  ),
];

/// 节次时间自定义 Provider。
/// 持久化到 SharedPreferences，未自定义时使用默认值。
final sectionTimesProvider =
    StateNotifierProvider<SectionTimesNotifier, Map<int, SectionTime>>((ref) {
      return SectionTimesNotifier();
    });

class SectionTimesNotifier extends StateNotifier<Map<int, SectionTime>> {
  static const _prefKey = 'custom_section_times_v2';
  static const _oldPrefKey = 'custom_section_times';
  late Future<void> _pendingChange;

  SectionTimesNotifier() : super(_standard.toTimes()) {
    _pendingChange = _init();
  }

  /// 把任意历史长度的配置补齐到当前节次上限，升级时保留用户已有设置。
  static Map<int, SectionTime> _normalizedMap(List<String> stored) {
    final map = _standard.toTimes();
    final count = stored.length.clamp(0, AppConstants.maxSections);
    for (var i = 0; i < count; i++) {
      final parts = stored[i].split(',');
      final start = parts.first;
      final duration =
          parts.length == 2
              ? int.tryParse(parts[1]) ?? AppConstants.defaultSectionDuration
              : AppConstants.defaultSectionDuration;
      map[i + 1] = SectionTime(start, duration);
    }
    return map;
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    // 旧版只保存开始时间。先保存新格式，成功后才能移除旧键。
    final oldData = prefs.getStringList(_oldPrefKey);
    if (oldData != null && oldData.isNotEmpty) {
      final map = _normalizedMap(oldData);
      if (mounted) state = map;
      await _persist(map);
      await prefs.remove(_oldPrefKey);
      return;
    }

    final stored = prefs.getStringList(_prefKey);
    if (stored != null && stored.isNotEmpty) {
      try {
        final map = _normalizedMap(stored);
        if (mounted) state = map;
        if (stored.length != AppConstants.maxSections) {
          await _persist(map);
        }
      } catch (e) {
        // Parsing failed — keep default state
        debugPrint('Failed to parse saved section times: $e');
      }
    }
  }

  Future<void> setSectionStart(int section, String time) => _update(() => {
    ...state,
    section: SectionTime(
      time, state[section]?.durationMinutes ?? AppConstants.defaultSectionDuration,
    ),
  });

  Future<void> setSectionDuration(int section, int minutes) => _update(() => {
    ...state,
    section: SectionTime(state[section]?.startTime ?? '', minutes),
  });

  Future<void> shiftFromFirstStart(String time) =>
      _update(() => shiftSectionTimes(state, time));

  Future<void> setAllTimes(Map<int, SectionTime> times) {
    // 入队时复制外部数据，避免等待期间调用方修改原 Map。
    final snapshot = Map<int, SectionTime>.of(times);
    return _update(() => snapshot);
  }

  Future<void> applyTemplate(SectionTimeTemplate template) =>
      _update(template.toTimes);

  /// 在队列中读取最新状态，保存完成后再通知课表、提醒与桌面小组件。
  Future<void> _update(Map<int, SectionTime> Function() build) {
    return _enqueueChange(() async {
      final updated = build();
      await _persist(updated);
      if (mounted) state = updated;
    });
  }

  /// 恢复默认时间表。
  Future<void> resetToDefault() {
    return _enqueueChange(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefKey);
      if (mounted) state = _standard.toTimes();
    });
  }

  /// 等待历史配置加载，并按调用顺序保存，避免慢写入覆盖后续编辑。
  Future<void> _enqueueChange(Future<void> Function() change) {
    final operation = _pendingChange.then((_) async {
      if (mounted) await change();
    });
    // 错误仍由本次调用返回，但不能阻塞之后的合法修改。
    _pendingChange = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _persist(Map<int, SectionTime> times) async {
    final prefs = await SharedPreferences.getInstance();
    final list = List.generate(AppConstants.maxSections, (i) {
      final t = times[i + 1];
      return t != null ? '${t.startTime},${t.durationMinutes}' : '';
    });
    await prefs.setStringList(_prefKey, list);
  }
}
