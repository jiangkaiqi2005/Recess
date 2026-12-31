import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 语义化的触觉反馈分级（6 语义，路由与映射见 `MainActivity.kt` / `NativeHaptics.kt`）。
///
/// 在 Android 上按厂商与马达能力统一调度（小米/ColorOS/Pixel 旗舰保留原生
/// `View.performHapticFeedback(..., FLAG_IGNORE_VIEW_SETTING)` 并在失败时自动兜底；
/// vivo/iQOO、华为、荣耀、三星与无预设效果机型直接经 `Vibrator` + 显式 `VibrationAttributes`
/// 通道稳定出振）；非 Android 或测试环境回退到 Flutter 内置 [HapticFeedback]。
enum HapticType {
  /// 极轻刻度：扫选、标尺、涂抹、翻周、步进、选择。
  tick('tick'),

  /// 轻按确认：底栏点击与拖动跨段、开关、点课程/整周课详情、顶栏设置与设置项点击。
  press('press'),

  /// 长按展开：长按打开菜单或底栏「课表」。
  open('open'),

  /// 抓起手感：长按课程卡片。
  grab('grab'),

  /// 操作成功：保存、导入、删除、复制成功。
  success('success'),

  /// 校验或操作失败。
  error('error');

  final String wireName;
  const HapticType(this.wireName);

  /// 强震动语义：播放后 80 ms 内屏蔽 `tick`，避免强震动被高频刻度打断。
  bool get isStrong =>
      this == HapticType.open ||
      this == HapticType.grab ||
      this == HapticType.success ||
      this == HapticType.error;
}

/// 触觉节流与冷却纯逻辑：
/// - `tick` 之间至少间隔 40 ms，多余丢弃；
/// - `open`、`grab`、`success`、`error` 之后 80 ms 内丢弃 `tick`。
class HapticThrottle {
  static const Duration tickMinInterval = Duration(milliseconds: 40);
  static const Duration strongCooldown = Duration(milliseconds: 80);

  DateTime? _lastTickAt;
  DateTime? _lastStrongAt;

  /// 判断在 [now] 时刻是否允许播放 [type]，允许时同步更新时间戳。
  bool shouldPlay(HapticType type, DateTime now) {
    if (type == HapticType.tick) {
      final lastStrong = _lastStrongAt;
      if (lastStrong != null) {
        final sinceStrong = now.difference(lastStrong);
        if (!sinceStrong.isNegative && sinceStrong < strongCooldown) {
          return false;
        }
      }
      final lastTick = _lastTickAt;
      if (lastTick != null) {
        final sinceTick = now.difference(lastTick);
        if (!sinceTick.isNegative && sinceTick < tickMinInterval) {
          return false;
        }
      }
      _lastTickAt = now;
      return true;
    }

    if (type.isStrong) {
      _lastStrongAt = now;
    }
    return true;
  }

  /// 清空记录，供测试隔离状态。
  void reset() {
    _lastTickAt = null;
    _lastStrongAt = null;
  }
}

/// 全应用统一触觉反馈入口。
class AppHaptics {
  AppHaptics._();

  /// 由 `hapticsEnabledProvider` 同步控制；关闭时全部静默。
  static bool enabled = true;

  static final HapticThrottle _throttle = HapticThrottle();

  /// 可注入时钟，供单测与组件测试精确验证节流与冷却窗口。
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Android 原生触觉通道（见 `MainActivity.kt`）。
  @visibleForTesting
  static MethodChannel channel = const MethodChannel(
    'io.github.jiangkaiqi2005.recess/haptics',
  );

  /// 重置静态状态（开关、节流器与时钟），供测试 `setUp`/`tearDown` 调用。
  @visibleForTesting
  static void resetForTest() {
    enabled = true;
    _throttle.reset();
    clock = DateTime.now;
  }

  static void tick() => unawaited(play(HapticType.tick));
  static void press() => unawaited(play(HapticType.press));
  static void open() => unawaited(play(HapticType.open));
  static void grab() => unawaited(play(HapticType.grab));
  static void success() => unawaited(play(HapticType.success));
  static void error() => unawaited(play(HapticType.error));

  static Future<void> play(HapticType type) async {
    if (!enabled) return;
    if (!_throttle.shouldPlay(type, clock())) return;
    try {
      final played = await channel.invokeMethod<bool>('play', {
        'type': type.wireName,
      });
      if (played == true) return;
    } on MissingPluginException {
      // 测试环境或非 Android 平台走下方 Flutter 回退。
    } on PlatformException {
      // 原生调用异常时走兜底回退，不影响主交互流程。
    }
    await _fallback(type);
  }

  static Future<void> _fallback(HapticType type) {
    switch (type) {
      case HapticType.tick:
        return HapticFeedback.selectionClick();
      case HapticType.press:
        return HapticFeedback.lightImpact();
      case HapticType.open:
      case HapticType.success:
        return HapticFeedback.mediumImpact();
      case HapticType.grab:
      case HapticType.error:
        return HapticFeedback.heavyImpact();
    }
  }
}
