import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/glass_pill_menu.dart';
import 'package:recess/features/schedule/domain/schedule_helpers.dart';

void main() {
  double maxOvershootRatio(
    SpringDescription spring, {
    double start = 0.0,
    double end = 1.0,
    double velocity = 0.0,
  }) {
    final sim = SpringSimulation(spring, start, end, velocity);
    final travel = (end - start).abs();
    var maxOvershoot = 0.0;
    for (var ms = 0; ms <= 1500; ms++) {
      final pos = sim.x(ms / 1000.0);
      final overshoot = end > start ? pos - end : end - pos;
      if (overshoot > maxOvershoot) maxOvershoot = overshoot;
    }
    return maxOvershoot / travel;
  }

  group('AppMotion 弹簧令牌', () {
    test('6 个弹簧令牌的响应时长与回弹参数符合最新规格 §5', () {
      expect(AppMotion.settle.duration.inMilliseconds, 360);
      expect(AppMotion.settle.bounce, closeTo(0.0, 0.001));

      expect(AppMotion.fling.duration.inMilliseconds, 420);
      expect(AppMotion.fling.bounce, closeTo(0.32, 0.001));

      expect(AppMotion.pop.duration.inMilliseconds, 300);
      expect(AppMotion.pop.bounce, closeTo(0.12, 0.001));

      expect(AppMotion.grow.duration.inMilliseconds, 280);
      expect(AppMotion.grow.bounce, closeTo(0.0, 0.001));

      expect(AppMotion.exit.duration.inMilliseconds, 200);
      expect(AppMotion.exit.bounce, closeTo(0.0, 0.001));

      expect(AppMotion.track.duration.inMilliseconds, 160);
      expect(AppMotion.track.bounce, closeTo(0.0, 0.001));

      expect(AppMotion.longPressDuration, const Duration(milliseconds: 280));
    });

    test('settle / grow / exit / track 点击、生长与收起类弹簧过冲小于 1%', () {
      expect(maxOvershootRatio(AppMotion.settle), lessThan(0.01));
      expect(maxOvershootRatio(AppMotion.grow), lessThan(0.01));
      expect(maxOvershootRatio(AppMotion.exit), lessThan(0.01));
      expect(maxOvershootRatio(AppMotion.track), lessThan(0.01));
    });

    test('fling 在正常翻周力度（800–1600 dp/s）下过冲落在 3%–6% 页宽范围内', () {
      // 模拟 360 dp 页宽：从起手点与拖出约 1/3 后两种常见起甩距离。
      for (final start in [0.0, 120.0]) {
        for (final velocity in [800.0, 1200.0, 1600.0]) {
          final sim = SpringSimulation(AppMotion.fling, start, 360.0, velocity);
          var peak = 360.0;
          for (var ms = 0; ms <= 1000; ms++) {
            peak = math.max(peak, sim.x(ms / 1000.0));
          }
          final overshootPct = (peak - 360.0) / 360.0;
          expect(
            overshootPct,
            inInclusiveRange(0.03, 0.06),
            reason:
                'start=$start velocity=$velocity overshoot=${overshootPct * 100}%',
          );
        }
      }
    });

    test('pageFling 在正常翻周力度（800–1600 dp/s）下过冲落在 1%–2% 页宽范围内', () {
      expect(AppMotion.pageFling.duration.inMilliseconds, 360);
      expect(AppMotion.pageFling.bounce, closeTo(0.205, 0.0001));

      // 与 fling 同一口径：360 dp 页宽，起手点与拖出 1/3 后两种常见起甩距离。
      for (final start in [0.0, 120.0]) {
        for (final velocity in [800.0, 1000.0, 1200.0, 1400.0, 1600.0]) {
          final sim =
              SpringSimulation(AppMotion.pageFling, start, 360.0, velocity);
          var peak = 360.0;
          for (var ms = 0; ms <= 1000; ms++) {
            peak = math.max(peak, sim.x(ms / 1000.0));
          }
          final overshootPct = (peak - 360.0) / 360.0;
          expect(
            overshootPct,
            inInclusiveRange(0.01, 0.02),
            reason:
                'start=$start velocity=$velocity overshoot=${overshootPct * 100}%',
          );
          expect(sim.x(1.0), closeTo(360.0, 0.05));
        }
      }
    });

    test('pop 与 exit 搭配对应容差时 3 颗胶囊展开 <= 340 ms，收起 <= 200 ms', () {
      final popSim = SpringSimulation(
        AppMotion.pop,
        0.0,
        1.0,
        0.0,
        snapToEnd: true,
        tolerance: AppMotion.normalizedTolerance,
      );
      var popMs = 0;
      while (!popSim.isDone(popMs / 1000.0) && popMs < 1000) {
        popMs++;
      }
      expect(
        popMs + AppMotion.pillEnterStagger.inMilliseconds * 2,
        lessThanOrEqualTo(340),
      );

      final exitSim = SpringSimulation(
        AppMotion.exit,
        1.0,
        0.0,
        0.0,
        snapToEnd: true,
        tolerance: AppMotion.exitTolerance,
      );
      var exitMs = 0;
      while (!exitSim.isDone(exitMs / 1000.0) && exitMs < 1000) {
        exitMs++;
      }
      expect(
        exitMs + AppMotion.pillExitStagger.inMilliseconds * 2,
        lessThanOrEqualTo(200),
      );
    });
  });

  group('computePillMenuLayout 胶囊菜单纯几何布局', () {
    test('顶栏标题向下左对齐展开：高 52 dp 间隔 8 dp，贴合各自宽度并共左缘，首帧中心在锚点中心', () {
      const anchor = Rect.fromLTWH(16, 44, 120, 44);
      final layout = computePillMenuLayout(
        anchorRect: anchor,
        screenSize: const Size(360, 800),
        screenPadding: const EdgeInsets.only(top: 24, bottom: 16),
        itemCount: 3,
        itemWidths: const [132, 210, 118],
        preferredHorizontalAlignment: Alignment.topLeft,
        preferUpward: false,
      );

      expect(layout.fanUpward, isFalse);
      expect(layout.pillHeight, 52.0);
      expect(layout.pillGap, 8.0);
      expect(layout.itemRects.length, 3);
      expect(layout.itemRects[0].height, 52.0);
      expect(layout.itemRects[1].top - layout.itemRects[0].bottom, 8.0);

      // 各颗保留自身内容宽度且共同左对齐。
      expect(layout.itemRects.map((r) => r.width).toList(), [132, 210, 118]);
      for (final rect in layout.itemRects) {
        expect(rect.left, closeTo(16.0, 0.01));
      }

      // 首帧（progress = 0）每颗胶囊视觉中心与触发元素中心距离为 0 dp。
      for (var i = 0; i < 3; i++) {
        final startCenter =
            layout.itemRects[i].center + layout.translationAt(i, 0.0);
        expect((startCenter - anchor.center).distance, lessThan(0.01));
      }

      // 向下展开：索引 0 最近先到（0 ms），索引 2 最远后到（48 ms）；收起反之。
      expect(layout.enterOrder(0), 0);
      expect(layout.enterOrder(2), 2);
      expect(layout.enterDelay(2), const Duration(milliseconds: 48));
      expect(layout.exitOrder(2), 0);
      expect(layout.exitOrder(0), 2);
      expect(layout.exitDelay(0), const Duration(milliseconds: 24));
    });

    test('底栏 + 向上右对齐展开：各颗贴合内容宽度并共右缘，最近项先飞出、最远项先收回', () {
      const anchor = Rect.fromLTWH(260, 720, 56, 56);
      final layout = computePillMenuLayout(
        anchorRect: anchor,
        screenSize: const Size(360, 800),
        screenPadding: const EdgeInsets.only(top: 24, bottom: 16),
        itemCount: 3,
        itemWidths: const [136, 178, 132],
        preferredHorizontalAlignment: Alignment.topRight,
        preferUpward: true,
      );

      expect(layout.fanUpward, isTrue);
      expect(layout.itemRects.last.bottom, lessThan(anchor.top));
      expect(layout.itemRects.map((r) => r.width).toList(), [136, 178, 132]);
      for (final rect in layout.itemRects) {
        expect(rect.right, closeTo(anchor.right, 0.01));
      }

      expect(layout.enterOrder(2), 0);
      expect(layout.enterOrder(1), 1);
      expect(layout.enterOrder(0), 2);
      expect(layout.exitOrder(0), 0);
      expect(layout.exitOrder(2), 2);
    });

    test('长按顶部第 1 节课程卡片上方空间不足时自动回退向下展开', () {
      const topCard = Rect.fromLTWH(40, 90, 44, 100);
      final layout = computePillMenuLayout(
        anchorRect: topCard,
        screenSize: const Size(360, 800),
        screenPadding: const EdgeInsets.only(top: 24, bottom: 16),
        itemCount: 3,
        preferredHorizontalAlignment: Alignment.topLeft,
        preferUpward: true,
      );

      expect(layout.fanUpward, isFalse);
      expect(layout.itemRects.first.top, greaterThan(topCard.bottom));
    });
  });

  group('课表标题滚动、回本周箭头与远距离跳周纯函数', () {
    test('computeWeekTitleRoll 连续页码与数字滚动插值误差为 0', () {
      final settled = computeWeekTitleRoll(page: 2.0, totalWeeks: 18);
      expect(settled.isSettled, isTrue);
      expect(settled.settledWeek, 3);
      expect(settled.continuousWeek, 3.0);

      final half = computeWeekTitleRoll(page: 2.5, totalWeeks: 18);
      expect(half.isSettled, isFalse);
      expect(half.lowerWeek, 3);
      expect(half.upperWeek, 4);
      expect(half.fraction, closeTo(0.5, 0.0001));
      expect(half.continuousWeek, closeTo(3.5, 0.0001));

      // 越界回弹被钳制在合法周次内。
      final under = computeWeekTitleRoll(page: -0.15, totalWeeks: 18);
      expect(under.settledWeek, 1);
      final over = computeWeekTitleRoll(page: 17.2, totalWeeks: 18);
      expect(over.settledWeek, 18);
    });

    test('backToCurrentDirection 正确区分无当前周、同周与左右箭头方向', () {
      expect(
        backToCurrentDirection(currentWeek: null, selectedWeek: 1),
        BackToCurrentDirection.none,
      );
      expect(
        backToCurrentDirection(currentWeek: 5, selectedWeek: 5),
        BackToCurrentDirection.none,
      );
      expect(
        backToCurrentDirection(currentWeek: 5, selectedWeek: 8),
        BackToCurrentDirection.left,
      );
      expect(
        backToCurrentDirection(currentWeek: 5, selectedWeek: 2),
        BackToCurrentDirection.right,
      );
    });

    test('computeFarWeekJumpStartPage 距离 <= 2 返回 null，远距离跳到目标相邻 2 页', () {
      expect(
        computeFarWeekJumpStartPage(currentPage: 2.0, targetPage: 2),
        isNull,
      );
      expect(
        computeFarWeekJumpStartPage(currentPage: 2.0, targetPage: 3),
        isNull,
      );
      expect(
        computeFarWeekJumpStartPage(currentPage: 2.0, targetPage: 4),
        isNull,
      );
      expect(
        computeFarWeekJumpStartPage(currentPage: 4.0, targetPage: 2),
        isNull,
      );

      expect(computeFarWeekJumpStartPage(currentPage: 16.0, targetPage: 2), 4);
      expect(computeFarWeekJumpStartPage(currentPage: 1.0, targetPage: 14), 12);
    });

    test('computeDockIndicatorGeometry 正常区间等宽滑行，两端甩动过冲外侧贴边、内侧最多收 6 dp',
        () {
      final atZero = computeDockIndicatorGeometry(progress: 0.0);
      expect(atZero.left, 4.0);
      expect(atZero.width, 92.0);
      expect(atZero.right, 96.0);

      final atHalf = computeDockIndicatorGeometry(progress: 0.5);
      expect(atHalf.left, 50.0);
      expect(atHalf.width, 92.0);

      final atOne = computeDockIndicatorGeometry(progress: 1.0);
      expect(atOne.left, 96.0);
      expect(atOne.width, 92.0);
      expect(atOne.right, 188.0);

      // 向左过冲：左侧外缘贴住 4 dp 不动，右侧内缘往里收。
      final leftSmall = computeDockIndicatorGeometry(progress: -0.05);
      expect(leftSmall.left, 4.0);
      expect(leftSmall.width, closeTo(92.0 - 4.6, 0.01));
      expect(leftSmall.right, closeTo(96.0 - 4.6, 0.01));

      // 向左大幅过冲：最多收 6 dp，外侧仍贴住 4 dp。
      final leftCap = computeDockIndicatorGeometry(progress: -0.25);
      expect(leftCap.left, 4.0);
      expect(leftCap.width, 86.0);
      expect(leftCap.right, 90.0);

      // 向右过冲：右侧外缘贴住 188 dp 不动，左侧内缘往里收。
      final rightSmall = computeDockIndicatorGeometry(progress: 1.05);
      expect(rightSmall.right, closeTo(188.0, 0.01));
      expect(rightSmall.width, closeTo(92.0 - 4.6, 0.01));
      expect(rightSmall.left, closeTo(96.0 + 4.6, 0.01));

      // 向右大幅过冲：最多收 6 dp，外侧仍贴住 188 dp。
      final rightCap = computeDockIndicatorGeometry(progress: 1.3);
      expect(rightCap.right, closeTo(188.0, 0.01));
      expect(rightCap.width, 86.0);
      expect(rightCap.left, 102.0);
    });
  });

  group('SpringTracker 连续重设目标弹簧追踪器', () {
    testWidgets('每 16 ms 连续改变目标时不会重置 Ticker 而停滞，收敛后自动停掉 Ticker',
        (tester) async {
      final tracker = SpringTracker(
        vsync: tester,
        spring: AppMotion.track,
        initialValue: 17.0,
      );
      addTearDown(tracker.dispose);

      // 连续 20 帧每帧更新目标（模拟高频手势拖动），值必须持续向目标推进而非冻结在 17.0。
      for (var i = 1; i <= 20; i++) {
        tracker.animateTo(17.0 - i * 0.5);
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tracker.value, lessThan(12.0));
      expect(tracker.isAnimating, isTrue);

      // 停止改变目标后自然收敛到终值 7.0，并立刻停掉 Ticker（静止零活动 Ticker）。
      await tester.pumpAndSettle();
      expect(tracker.value, closeTo(7.0, 0.001));
      expect(tracker.velocity, 0.0);
      expect(tracker.isAnimating, isFalse);
    });

    testWidgets('reduceMotion 为 true 时直接落到终值且不启动 Ticker', (tester) async {
      final tracker = SpringTracker(
        vsync: tester,
        spring: AppMotion.track,
        initialValue: 1.0,
      );
      addTearDown(tracker.dispose);

      tracker.animateTo(12.0, reduceMotion: true);
      expect(tracker.value, 12.0);
      expect(tracker.isAnimating, isFalse);
    });

    testWidgets('SpringValueBuilder 动态切换 spring 参数时立即生效', (tester) async {
      double latest = 0.0;
      Widget buildApp(double target, SpringDescription spring) => MaterialApp(
            home: SpringValueBuilder(
              target: target,
              spring: spring,
              builder: (_, value, __) {
                latest = value;
                return const SizedBox.shrink();
              },
            ),
          );

      // 慢弹簧（settle 360 ms）起步。
      await tester.pumpWidget(buildApp(0.0, AppMotion.settle));
      await tester.pumpWidget(buildApp(10.0, AppMotion.settle));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 64));
      final slowProgress = latest;

      // 重置并用更快的 track（160 ms）切换后应明显更快推进。
      await tester.pumpWidget(buildApp(0.0, AppMotion.settle));
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildApp(10.0, AppMotion.track));
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 64));
      expect(latest, greaterThan(slowProgress));
      await tester.pumpAndSettle();
      expect(latest, closeTo(10.0, 0.001));
    });
  });
}
