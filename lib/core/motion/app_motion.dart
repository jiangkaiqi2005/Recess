import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Recess 统一动效物理令牌。
///
/// 全部空间位移、缩放与变形均由真实 [SpringSimulation] 驱动并保留当前速度，
/// 严禁把弹簧包装成固定时长的 [Curve]，确保任意时刻打断反向都不跳变。
class AppMotion {
  AppMotion._();

  /// 点击触发的位移与变形（360 ms，无过冲）。
  static final SpringDescription settle =
      SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.0,
  );

  /// 松手落位，继承手指速度并带轻微回弹（420 ms，bounce 0.32）。
  static final SpringDescription fling =
      SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 420),
    bounce: 0.32,
  );

  /// 翻周松手落位专用弹簧（360 ms，bounce 0.205）：800–1600 dp/s 力度下首次过冲约 1.1%–1.7% 页宽。
  ///
  /// 与单日缩放/回弹共用的 [fling] 分离，避免收敛翻周过冲时影响非翻周动画。
  static final SpringDescription pageFling =
      SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 360),
    bounce: 0.205,
  );

  /// 胶囊展开与按压松手（300 ms，bounce 0.12）。
  static final SpringDescription pop = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 300),
    bounce: 0.12,
  );

  /// 按钮长成整页（280 ms，无过冲）。
  static final SpringDescription grow = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 280),
    bounce: 0.0,
  );

  /// 收起与退场（200 ms，无过冲）。
  static final SpringDescription exit = SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 200),
    bounce: 0.0,
  );

  /// 跟手与按压平滑追踪（160 ms，无过冲）。
  static final SpringDescription track =
      SpringDescription.withDurationAndBounce(
    duration: const Duration(milliseconds: 160),
    bounce: 0.0,
  );

  /// 归一化 [0, 1] 弹簧的默认收敛容差：避免视觉已静止后空跑数百毫秒 Ticker。
  static const Tolerance normalizedTolerance = Tolerance(
    distance: 0.005,
    velocity: 0.10,
  );

  /// 收起弹簧的收敛容差：与 `exit` 搭配确保 3 颗胶囊在 60Hz 下也能于 200 ms 内收完停稳。
  static const Tolerance exitTolerance = Tolerance(
    distance: 0.038,
    velocity: 1.0,
  );

  /// 统一长按识别阈值（280 ms），用于标题菜单、`+`、课程卡片与底栏「课表」。
  static const Duration longPressDuration = Duration(milliseconds: 280);

  /// 遮罩压暗与触发元素形态过渡时长（~100 ms）。
  static const Duration scrimDuration = Duration(milliseconds: 100);

  /// 胶囊展开时透明度达到 1 的时长（90 ms）。
  static const Duration pillOpacityDuration = Duration(milliseconds: 90);

  /// 胶囊展开错峰间隔（近的先到）。
  static const Duration pillEnterStagger = Duration(milliseconds: 24);

  /// 胶囊收起错峰间隔（最远的先收）。
  static const Duration pillExitStagger = Duration(milliseconds: 12);

  /// 底部弹层（学期编辑、节次设置等次级页面）的进出场时长。
  static const Duration sheetEnterDuration = Duration(milliseconds: 320);
  static const Duration sheetExitDuration = Duration(milliseconds: 200);

  /// 非空间效果（透明度、压暗遮罩）过渡曲线，严格落在 [0, 1]。
  static const Curve effectsCurve = Curves.easeOutCubic;

  /// 遵循系统「移除动画」设置；开启后所有弹簧直接落到终值。
  static bool reduceMotion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  /// 以真实弹簧驱动无界 [AnimationController] 前往 [to]，自动继承当前位置与实时速度。
  ///
  /// - [reduceMotion] 开启时直接停在终值，不启动 [Ticker]。
  /// - 使用 `snapToEnd: true`，收敛后精确置位并停止 [Ticker]。
  static TickerFuture animateSpring(
    AnimationController controller, {
    required SpringDescription spring,
    required double to,
    double? velocity,
    bool reduceMotion = false,
    Tolerance tolerance = normalizedTolerance,
  }) {
    if (reduceMotion) {
      controller.stop();
      controller.value = to;
      return TickerFuture.complete();
    }
    final currentVelocity = velocity ?? controller.velocity;
    if ((controller.value - to).abs() <= tolerance.distance &&
        currentVelocity.abs() <= tolerance.velocity) {
      controller.stop();
      controller.value = to;
      return TickerFuture.complete();
    }
    final simulation = SpringSimulation(
      spring,
      controller.value,
      to,
      currentVelocity,
      snapToEnd: true,
      tolerance: tolerance,
    );
    return controller.animateWith(simulation);
  }
}

/// 持续可重设目标的真实 [SpringSimulation] 追踪器。
///
/// 相比反复调用 `AnimationController.animateWith`（每次调用都会停掉并重启 `Ticker`，
/// 导致每帧更新目标时 `elapsed` 归零而停滞），本追踪器在活跃期间保持单个 `Ticker`
/// 连续步进，改变目标时无缝继承当前位置与实时速度；收敛后立即停掉 `Ticker`，
/// 保证静止时零活动 `Ticker`。
class SpringTracker extends ChangeNotifier {
  final TickerProvider _vsync;
  SpringDescription spring;
  Tolerance tolerance;
  late final Ticker _ticker;

  double _value;
  double _velocity = 0.0;
  double _target;
  SpringSimulation? _simulation;
  Duration? _lastElapsed;
  double _simOriginSeconds = 0.0;

  SpringTracker({
    required TickerProvider vsync,
    required this.spring,
    double initialValue = 0.0,
    this.tolerance = AppMotion.normalizedTolerance,
  })  : _vsync = vsync,
        _value = initialValue,
        _target = initialValue {
    _ticker = _vsync.createTicker(_handleTick);
  }

  double get value => _value;
  double get velocity => _velocity;
  double get target => _target;
  bool get isAnimating => _ticker.isActive;

  /// 立刻落到 [value] 并停止 `Ticker`（静止零活动 `Ticker`，速度清零）。
  void jumpTo(double value) {
    _stopTicker();
    _value = value;
    _target = value;
    _velocity = 0.0;
    notifyListeners();
  }

  /// 停止追踪并停在当前位置，速度清零。
  void stop() {
    _stopTicker();
    _target = _value;
    _velocity = 0.0;
  }

  /// 将弹簧目标更新为 [to]；活跃期不重启 `Ticker`，无缝继承当前位置与实时速度。
  void animateTo(
    double to, {
    double? velocity,
    bool reduceMotion = false,
  }) {
    if (reduceMotion) {
      jumpTo(to);
      return;
    }
    final nextVelocity = velocity ?? _velocity;
    if ((_value - to).abs() <= tolerance.distance &&
        nextVelocity.abs() <= tolerance.velocity) {
      jumpTo(to);
      return;
    }
    _target = to;
    _velocity = nextVelocity;
    _simulation = SpringSimulation(
      spring,
      _value,
      to,
      nextVelocity,
      snapToEnd: true,
      tolerance: tolerance,
    );
    if (_ticker.isActive) {
      // 保持当前 Ticker 连续走时：下一帧按真实间隔推进，避免连续拖动手势每帧重置 elapsed=0。
      _simOriginSeconds = (_lastElapsed?.inMicroseconds ?? 0) /
          Duration.microsecondsPerSecond;
    } else {
      _lastElapsed = null;
      _simOriginSeconds = 0.0;
      _ticker.start();
    }
  }

  void _handleTick(Duration elapsed) {
    final sim = _simulation;
    if (sim == null) {
      _stopTicker();
      return;
    }
    final elapsedSeconds =
        elapsed.inMicroseconds / Duration.microsecondsPerSecond;
    final prevElapsed = _lastElapsed;
    _lastElapsed = elapsed;
    final t = prevElapsed == null
        ? 0.0
        : math.max(0.0, elapsedSeconds - _simOriginSeconds);
    _value = sim.x(t);
    _velocity = sim.dx(t);
    if (sim.isDone(t)) {
      _value = _target;
      _velocity = 0.0;
      _stopTicker();
    }
    notifyListeners();
  }

  void _stopTicker() {
    _simulation = null;
    _lastElapsed = null;
    _simOriginSeconds = 0.0;
    if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }
}

/// 可随时打断的声明式单值弹簧容器。
///
/// 持有当前值与实时速度；当 [target] 变化时从当前状态无缝衔接新目标，
/// 即使连续逐帧变更目标也不重启 `Ticker`，静止时零活动 [Ticker]，
/// 系统「移除动画」开启时直接跳到终值。
class SpringValueBuilder extends StatefulWidget {
  final double target;
  final SpringDescription spring;
  final Tolerance tolerance;
  final Widget? child;
  final Widget Function(BuildContext context, double value, Widget? child)
      builder;

  const SpringValueBuilder({
    super.key,
    required this.target,
    required this.spring,
    required this.builder,
    this.tolerance = AppMotion.normalizedTolerance,
    this.child,
  });

  @override
  State<SpringValueBuilder> createState() => _SpringValueBuilderState();
}

class _SpringValueBuilderState extends State<SpringValueBuilder>
    with SingleTickerProviderStateMixin {
  late final SpringTracker _tracker = SpringTracker(
    vsync: this,
    spring: widget.spring,
    initialValue: widget.target,
    tolerance: widget.tolerance,
  );

  @override
  void didUpdateWidget(covariant SpringValueBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    final paramsChanged = widget.spring != oldWidget.spring ||
        widget.tolerance != oldWidget.tolerance;
    if (paramsChanged) {
      _tracker.spring = widget.spring;
      _tracker.tolerance = widget.tolerance;
    }
    if (widget.target != oldWidget.target ||
        (paramsChanged && _tracker.isAnimating)) {
      _tracker.animateTo(
        widget.target,
        reduceMotion: AppMotion.reduceMotion(context),
      );
    }
  }

  @override
  void dispose() {
    _tracker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _tracker,
      builder: (context, child) =>
          widget.builder(context, _tracker.value, child),
      child: widget.child,
    );
  }
}
