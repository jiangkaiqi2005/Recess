import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/features/settings/application/app_preferences_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    AppHaptics.resetForTest();
  });

  tearDown(() {
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('HapticThrottle 纯逻辑', () {
    test('tick 之间严格间隔 40 ms：39 ms 丢弃，40 ms 放行', () {
      final throttle = HapticThrottle();
      final t0 = DateTime(2026, 12, 25, 10, 0, 0);

      expect(throttle.shouldPlay(HapticType.tick, t0), isTrue);
      expect(
        throttle.shouldPlay(
          HapticType.tick,
          t0.add(const Duration(milliseconds: 39)),
        ),
        isFalse,
      );
      expect(
        throttle.shouldPlay(
          HapticType.tick,
          t0.add(const Duration(milliseconds: 40)),
        ),
        isTrue,
      );
      // 下一次仍按最近成功播放的 tick 计算 40 ms 窗口。
      expect(
        throttle.shouldPlay(
          HapticType.tick,
          t0.add(const Duration(milliseconds: 79)),
        ),
        isFalse,
      );
      expect(
        throttle.shouldPlay(
          HapticType.tick,
          t0.add(const Duration(milliseconds: 80)),
        ),
        isTrue,
      );
    });

    for (final strong in [
      HapticType.open,
      HapticType.grab,
      HapticType.success,
      HapticType.error,
    ]) {
      test('${strong.wireName} 后 80 ms 内屏蔽 tick：79 ms 丢弃，80 ms 放行', () {
        final throttle = HapticThrottle();
        final t0 = DateTime(2026, 12, 25, 10, 0, 0);

        expect(throttle.shouldPlay(strong, t0), isTrue);
        expect(
          throttle.shouldPlay(
            HapticType.tick,
            t0.add(const Duration(milliseconds: 0)),
          ),
          isFalse,
        );
        expect(
          throttle.shouldPlay(
            HapticType.tick,
            t0.add(const Duration(milliseconds: 79)),
          ),
          isFalse,
        );
        expect(
          throttle.shouldPlay(
            HapticType.tick,
            t0.add(const Duration(milliseconds: 80)),
          ),
          isTrue,
        );
      });
    }

    test('press 不触发 80 ms 强震冷却，强震本身也不被屏蔽', () {
      final throttle = HapticThrottle();
      final t0 = DateTime(2026, 12, 25, 10, 0, 0);

      expect(throttle.shouldPlay(HapticType.press, t0), isTrue);
      expect(
        throttle.shouldPlay(
          HapticType.tick,
          t0.add(const Duration(milliseconds: 10)),
        ),
        isTrue,
      );
      expect(
        throttle.shouldPlay(
          HapticType.success,
          t0.add(const Duration(milliseconds: 20)),
        ),
        isTrue,
      );
      expect(
        throttle.shouldPlay(
          HapticType.error,
          t0.add(const Duration(milliseconds: 30)),
        ),
        isTrue,
      );
    });
  });

  test('通过原生触觉通道按 6 语义分发，关闭开关时完全静默', () async {
    var currentTime = DateTime(2026, 12, 25, 12, 0, 0);
    AppHaptics.clock = () => currentTime;
    final nativeCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
      expect(call.method, 'play');
      nativeCalls.add((call.arguments as Map)['type'] as String);
      return true;
    });

    for (final type in HapticType.values) {
      await AppHaptics.play(type);
      currentTime = currentTime.add(const Duration(milliseconds: 100));
    }
    expect(nativeCalls, [
      'tick',
      'press',
      'open',
      'grab',
      'success',
      'error',
    ]);

    nativeCalls.clear();
    AppHaptics.enabled = false;
    await AppHaptics.play(HapticType.success);
    expect(nativeCalls, isEmpty);
  });

  test('AppHaptics.play 集成节流与强震冷却窗口', () async {
    var currentTime = DateTime(2026, 12, 25, 12, 0, 0);
    AppHaptics.clock = () => currentTime;
    final nativeCalls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
      nativeCalls.add((call.arguments as Map)['type'] as String);
      return true;
    });

    await AppHaptics.play(HapticType.tick);
    currentTime = currentTime.add(const Duration(milliseconds: 39));
    await AppHaptics.play(HapticType.tick); // 丢弃
    currentTime = currentTime.add(const Duration(milliseconds: 1));
    await AppHaptics.play(HapticType.tick); // 满 40 ms 放行

    await AppHaptics.play(HapticType.open);
    currentTime = currentTime.add(const Duration(milliseconds: 79));
    await AppHaptics.play(HapticType.tick); // 冷却期内丢弃
    currentTime = currentTime.add(const Duration(milliseconds: 1));
    await AppHaptics.play(HapticType.tick); // 满 80 ms 放行

    expect(nativeCalls, ['tick', 'tick', 'open', 'tick']);
  });

  test('原生通道不可用或返回 false 时透明回退至 Flutter HapticFeedback', () async {
    var currentTime = DateTime(2026, 12, 25, 12, 0, 0);
    AppHaptics.clock = () => currentTime;
    final fallbackCalls = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async => false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        fallbackCalls.add(call.arguments);
      }
      return null;
    });

    for (final type in HapticType.values) {
      await AppHaptics.play(type);
      currentTime = currentTime.add(const Duration(milliseconds: 100));
    }

    expect(fallbackCalls, [
      'HapticFeedbackType.selectionClick', // tick
      'HapticFeedbackType.lightImpact', // press
      'HapticFeedbackType.mediumImpact', // open
      'HapticFeedbackType.heavyImpact', // grab
      'HapticFeedbackType.mediumImpact', // success
      'HapticFeedbackType.heavyImpact', // error
    ]);
  });

  test('hapticsEnabledProvider 持久化并同步 AppHaptics.enabled', () async {
    SharedPreferences.setMockInitialValues({'haptics_enabled': false});
    final container = ProviderContainer();
    addTearDown(container.dispose);

    container.read(hapticsEnabledProvider);
    await Future<void>.delayed(Duration.zero);

    expect(container.read(hapticsEnabledProvider), isFalse);
    expect(AppHaptics.enabled, isFalse);

    await container.read(appPreferencesProvider.notifier).setHapticsEnabled(true);
    expect(container.read(hapticsEnabledProvider), isTrue);
    expect(AppHaptics.enabled, isTrue);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('haptics_enabled'), isTrue);
  });
}
