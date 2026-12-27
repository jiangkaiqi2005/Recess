import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/app_motion.dart';

/// 轻量按压弹簧脉冲控制器：用于无需改变按压态时施加平滑的负向初速度回弹
/// （例如已在当前周再次点击底栏「课表」提示可长按）。
class PressScaleController extends ChangeNotifier {
  double _pendingNudgeVelocity = 0.0;
  int _nudgeVersion = 0;

  double get _velocity => _pendingNudgeVelocity;
  int get _version => _nudgeVersion;

  /// 施加负向初速度脉冲并用 [AppMotion.pop] 弹回 1.0，全程连续无跳变。
  void nudge({double velocity = -2.6}) {
    _pendingNudgeVelocity = velocity;
    _nudgeVersion++;
    notifyListeners();
  }
}

/// 共享的声明式按压缩放弹簧：按下以 [AppMotion.track] 缩至 [pressedScale]，
/// 松手以 [AppMotion.pop] 继承实时速度弹回 1.0；静止时零 `Transform`、零活动 `Ticker`。
class PressScaleSpring extends StatefulWidget {
  final bool pressed;
  final double pressedScale;
  final PressScaleController? controller;
  final Widget child;

  const PressScaleSpring({
    super.key,
    required this.pressed,
    required this.child,
    this.pressedScale = 0.96,
    this.controller,
  });

  @override
  State<PressScaleSpring> createState() => _PressScaleSpringState();
}

class _PressScaleSpringState extends State<PressScaleSpring>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
    value: 1.0,
  );
  int _handledNudgeVersion = 0;

  @override
  void initState() {
    super.initState();
    _attachController(widget.controller);
    if (widget.pressed) {
      _anim.value = widget.pressedScale;
    }
  }

  @override
  void didUpdateWidget(covariant PressScaleSpring oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_onControllerNudge);
      _attachController(widget.controller);
    }
    if (widget.pressed != oldWidget.pressed ||
        (widget.pressed && widget.pressedScale != oldWidget.pressedScale)) {
      _driveTo(widget.pressed ? widget.pressedScale : 1.0);
    }
  }

  void _attachController(PressScaleController? controller) {
    if (controller == null) return;
    _handledNudgeVersion = controller._version;
    controller.addListener(_onControllerNudge);
  }

  void _onControllerNudge() {
    final ctrl = widget.controller;
    if (ctrl == null || ctrl._version == _handledNudgeVersion) return;
    _handledNudgeVersion = ctrl._version;
    if (!mounted || AppMotion.reduceMotion(context)) return;
    final impulseVelocity = math.min(_anim.velocity, 0.0) + ctrl._velocity;
    AppMotion.animateSpring(
      _anim,
      spring: AppMotion.pop,
      to: 1.0,
      velocity: impulseVelocity,
      reduceMotion: false,
    );
  }

  void _driveTo(double target) {
    final reduceMotion = AppMotion.reduceMotion(context);
    if (reduceMotion) {
      _anim.stop();
      _anim.value = 1.0;
      return;
    }
    if ((_anim.value - target).abs() < 0.001 && !_anim.isAnimating) {
      return;
    }
    AppMotion.animateSpring(
      _anim,
      spring: target < 1.0 ? AppMotion.track : AppMotion.pop,
      to: target,
      reduceMotion: false,
    );
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onControllerNudge);
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, child) {
        final scale = _anim.value;
        if ((scale - 1.0).abs() < 0.0005) return child!;
        return Transform.scale(scale: scale, child: child);
      },
      child: widget.child,
    );
  }
}

/// 实体按压回弹容器：手指按下微缩，滑动超过 [kTouchSlop] 或松手时以真实弹簧
/// [AppMotion.pop] 弹回并保留实时速度（点击默认静默）。
///
/// 按压缩放通过 [Listener] 感知指针起落，因此既可直接传 [onTap] 承接点击，
/// 也可只包裹现有 Material 按钮而不抢占手势竞技场。
class TactilePress extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double pressedScale;
  final bool enabled;

  const TactilePress({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.96,
    this.enabled = true,
  });

  @override
  State<TactilePress> createState() => _TactilePressState();
}

class _TactilePressState extends State<TactilePress> {
  bool _pressed = false;
  int? _activePointer;
  Offset? _downPosition;

  @override
  void didUpdateWidget(covariant TactilePress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _pressed = false;
      _activePointer = null;
      _downPosition = null;
    }
  }

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  void _handlePointerDown(PointerDownEvent event) {
    if (!mounted || !widget.enabled || _activePointer != null) return;
    _activePointer = event.pointer;
    _downPosition = event.position;
    _setPressed(true);
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!mounted || event.pointer != _activePointer || !_pressed) return;
    final start = _downPosition;
    if (start != null && (event.position - start).distance > kTouchSlop) {
      _activePointer = null;
      _downPosition = null;
      _setPressed(false);
    }
  }

  void _handlePointerEnd(PointerEvent event) {
    if (!mounted || event.pointer != _activePointer) return;
    _activePointer = null;
    _downPosition = null;
    _setPressed(false);
  }

  @override
  Widget build(BuildContext context) {
    Widget content = PressScaleSpring(
      pressed: widget.enabled && _pressed,
      pressedScale: widget.pressedScale,
      child: widget.child,
    );

    if (!widget.enabled) return content;

    if (widget.onTap != null) {
      content = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: content,
      );
    }

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerEnd,
      onPointerCancel: _handlePointerEnd,
      child: content,
    );
  }
}
