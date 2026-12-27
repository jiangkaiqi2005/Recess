import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/app_motion.dart';

/// 把归一化进度 [t] 线性映射到子区间 `[start, end]` 并钳制在 `[0, 1]`。
double morphSegment(double t, double start, double end) {
  if (end <= start) return t >= end ? 1.0 : 0.0;
  return ((t - start) / (end - start)).clamp(0.0, 1.0);
}

/// 绕中心点缩放矩形 [rect]。
Rect scaleRectAroundCenter(Rect rect, double scale) {
  return Rect.fromCenter(
    center: rect.center,
    width: rect.width * scale,
    height: rect.height * scale,
  );
}

/// 判断锚点矩形 [rect] 是否仍在可视区域 [viewport] 内（至少露出 [minVisibleOverlap] dp）。
bool isRectVisibleInViewport(
  Rect rect,
  Rect viewport, {
  double minVisibleOverlap = 8.0,
}) {
  if (rect.isEmpty || viewport.isEmpty) return false;
  final intersection = rect.intersect(viewport);
  return intersection.width >= math.min(minVisibleOverlap, rect.width) &&
      intersection.height >= math.min(minVisibleOverlap, rect.height);
}

/// 采集 [key] 对应的全局矩形并校验其仍在 [viewport]（默认全屏）内可见；未挂载或不可见返回 `null`。
Rect? resolveVisibleGlobalRect(
  GlobalKey key,
  BuildContext context, {
  Rect? viewport,
  double minVisibleOverlap = 8.0,
}) {
  final box = key.currentContext?.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize || box.size.isEmpty) return null;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  final effectiveViewport =
      viewport ?? (Offset.zero & MediaQuery.sizeOf(context));
  return isRectVisibleInViewport(
    rect,
    effectiveViewport,
    minVisibleOverlap: minVisibleOverlap,
  )
      ? rect
      : null;
}

/// 页面生长转场单端锚点（起点或返回落点）的几何与外观描述。
class PageMorphAnchor {
  final Rect rect;
  final Color backgroundColor;

  /// 靠近该锚点时的圆角半径（圆形/胶囊为短边一半，课程卡片为 6 dp）。
  final double borderRadius;

  /// 锚点自身的内容（圆形图标按钮居中，胶囊/卡片内容贴左上角按原尺寸渲染）。
  final WidgetBuilder? contentBuilder;

  /// `true` 时居中显示（圆形按钮图标）；`false` 时贴左上角按 [rect] 尺寸摆放。
  final bool centerContent;

  const PageMorphAnchor({
    required this.rect,
    required this.backgroundColor,
    required this.borderRadius,
    this.contentBuilder,
    this.centerContent = false,
  });
}

/// 一次「按钮/胶囊/卡片长成页面」转场的完整配置。
class PageMorphSpec {
  final PageMorphAnchor origin;

  /// 返回时实时解析目标落点；返回 `null` 表示落点已不可见，退化为缩小到 0.92 并淡出。
  final PageMorphAnchor? Function() resolveReturnTarget;

  const PageMorphSpec({
    required this.origin,
    required this.resolveReturnTarget,
  });
}

/// 页面生长转场单帧纯几何与透明度参数（供渲染与单元测试共用）。
class PageMorphFrame {
  final Rect rect;
  final double radius;
  final Color containerColor;
  final double pageContentOpacity;
  final double anchorContentOpacity;
  final double scrimAlpha;
  final double shadowAlpha;
  final double overallOpacity;

  const PageMorphFrame({
    required this.rect,
    required this.radius,
    required this.containerColor,
    required this.pageContentOpacity,
    required this.anchorContentOpacity,
    required this.scrimAlpha,
    required this.shadowAlpha,
    required this.overallOpacity,
  });
}

/// 展开阶段圆角曲线：靠近起点时为 [originRadius]，先过渡到 [peakRadius]（28 dp），最后 20% 归零。
double computeMorphOpenRadius({
  required double t,
  required double originRadius,
  double peakRadius = 28.0,
}) {
  final c = t.clamp(0.0, 1.0);
  if (c < 0.8) {
    return ui.lerpDouble(originRadius, peakRadius, morphSegment(c, 0.0, 0.5))!;
  }
  return peakRadius * (1.0 - morphSegment(c, 0.8, 1.0));
}

/// 收起阶段圆角曲线：
/// - 从全屏（`startRadius < 0.5`）收起时走 0 -> 28 -> [targetRadius]；
/// - 从中途打断或预测式返回（`startRadius >= 0.5`）收起时从 [startRadius] 无缝过渡到 [targetRadius]，零跳变。
double computeMorphExitRadius({
  required double frac,
  required double startRadius,
  required double targetRadius,
  double peakRadius = 28.0,
}) {
  final f = frac.clamp(0.0, 1.0);
  if (startRadius < 0.5) {
    if (f >= 0.8) {
      return peakRadius * (1.0 - morphSegment(f, 0.8, 1.0));
    }
    return ui.lerpDouble(targetRadius, peakRadius, morphSegment(f, 0.0, 0.5))!;
  }
  return ui.lerpDouble(targetRadius, startRadius, morphSegment(f, 0.0, 0.65))!;
}

/// 计算打开阶段（0 -> 1）的一帧几何与视觉状态（纯函数）。
PageMorphFrame computePageMorphOpenFrame({
  required double t,
  required PageMorphAnchor origin,
  required Size screenSize,
  required Color pageBackgroundColor,
  required bool isDark,
}) {
  final c = t.clamp(0.0, 1.0);
  final full = Offset.zero & screenSize;
  final rect = Rect.lerp(origin.rect, full, c)!;
  final radius = computeMorphOpenRadius(t: c, originRadius: origin.borderRadius);
  final containerColor = Color.lerp(
    origin.backgroundColor,
    pageBackgroundColor,
    morphSegment(c, 0.0, 0.4),
  )!;
  final pageContentOpacity = morphSegment(c, 0.15, 0.55);
  final anchorContentOpacity = 1.0 - morphSegment(c, 0.0, 0.22);
  final scrimAlpha = 0.22 * morphSegment(c, 0.0, 0.7);
  final shadowAlpha =
      (isDark ? 0.34 : 0.18) * (1.0 - morphSegment(c, 0.8, 1.0));

  return PageMorphFrame(
    rect: rect,
    radius: radius,
    containerColor: containerColor,
    pageContentOpacity: pageContentOpacity,
    anchorContentOpacity: anchorContentOpacity,
    scrimAlpha: scrimAlpha,
    shadowAlpha: shadowAlpha,
    overallOpacity: 1.0,
  );
}

/// 计算返回/收起阶段的一帧几何与视觉状态（纯函数）。
///
/// 支持正常全屏返回、打开到一半中途打断反向（含起落点不同场景）、预测式返回松手提交，
/// 以及落点消失时退化为缩小到 0.92 并淡出；在 `t == startProgress` 处与上一帧完全重合（零跳变）。
PageMorphFrame computePageMorphExitFrame({
  required double t,
  required double startProgress,
  required Rect startRect,
  required double startRadius,
  required Color startColor,
  required PageMorphAnchor? target,
  required Size screenSize,
  required Color pageBackgroundColor,
  required bool isDark,
}) {
  final c = t.clamp(0.0, 1.0);
  final safeStart = startProgress > 0.001 ? startProgress : 1.0;
  final rawFrac = t / safeStart;
  final frac = rawFrac.clamp(0.0, 1.0);
  final scrimAlpha = 0.22 * morphSegment(c, 0.0, 0.7);

  if (target == null) {
    final scale = ui.lerpDouble(0.92, 1.0, frac)!;
    final rect = scaleRectAroundCenter(startRect, scale);
    final endRadius = math.max(startRadius, 24.0);
    final radius = ui.lerpDouble(endRadius, startRadius, frac)!;
    return PageMorphFrame(
      rect: rect,
      radius: radius,
      containerColor: startColor,
      pageContentOpacity: 1.0,
      anchorContentOpacity: 0.0,
      scrimAlpha: scrimAlpha,
      shadowAlpha: (isDark ? 0.34 : 0.18) * frac,
      overallOpacity: frac,
    );
  }

  final rect = Rect.lerp(target.rect, startRect, rawFrac.clamp(0.0, 1.05))!;
  final radius = computeMorphExitRadius(
    frac: frac,
    startRadius: startRadius,
    targetRadius: target.borderRadius,
  );
  final Color containerColor;
  if (safeStart >= 0.4) {
    containerColor = Color.lerp(
      target.backgroundColor,
      pageBackgroundColor,
      morphSegment(c, 0.0, 0.4),
    )!;
  } else {
    containerColor = Color.lerp(target.backgroundColor, startColor, frac)!;
  }
  final pageContentOpacity = morphSegment(c, 0.15, 0.55);
  final anchorContentOpacity = 1.0 - morphSegment(c, 0.0, 0.22);
  // 退出时 frac 从 1 递减到 0：首尾阴影均归零（起点接续静止全屏零阴影，落点归零避免 Overlay 摘除时单帧跳变），中段保留抬升阴影。
  final shadowAlpha = (isDark ? 0.34 : 0.18) *
      (startRadius < 0.5
          ? morphSegment(frac, 0.0, 0.2) *
              (1.0 - morphSegment(frac, 0.8, 1.0))
          : frac);

  return PageMorphFrame(
    rect: rect,
    radius: radius,
    containerColor: containerColor,
    pageContentOpacity: pageContentOpacity,
    anchorContentOpacity: anchorContentOpacity,
    scrimAlpha: scrimAlpha,
    shadowAlpha: shadowAlpha,
    overallOpacity: 1.0,
  );
}

/// 计算 Android 14+ 预测式返回手势进行中的页面状态（随进度缩放到 0.90 并出现 28 dp 圆角）。
PageMorphFrame computePredictiveBackFrame({
  required double progress,
  required Size screenSize,
  required Color pageBackgroundColor,
  required bool isDark,
  SwipeEdge? swipeEdge,
  double verticalDragDelta = 0.0,
}) {
  final p = progress.clamp(0.0, 1.0);
  final scale = ui.lerpDouble(1.0, 0.90, p)!;
  final width = screenSize.width * scale;
  final height = screenSize.height * scale;
  final xSign = swipeEdge == SwipeEdge.right ? -1.0 : 1.0;
  final dx = xSign * (screenSize.width * 0.03) * p;
  final dy = (verticalDragDelta * 0.12).clamp(-16.0, 16.0);
  final rect = Rect.fromCenter(
    center: Offset(screenSize.width / 2 + dx, screenSize.height / 2 + dy),
    width: width,
    height: height,
  );
  final radius = ui.lerpDouble(0.0, 28.0, Curves.easeOut.transform(p))!;
  return PageMorphFrame(
    rect: rect,
    radius: radius,
    containerColor: pageBackgroundColor,
    pageContentOpacity: 1.0,
    anchorContentOpacity: 0.0,
    scrimAlpha: 0.22 * (1.0 - 0.35 * p),
    shadowAlpha: (isDark ? 0.34 : 0.18) * p,
    overallOpacity: 1.0,
  );
}

class _StagedMorphEntry {
  final String path;
  final PageMorphSpec spec;

  const _StagedMorphEntry({required this.path, required this.spec});
}

/// 页面生长转场锚点协调器：与 `go_router` 的 `state.extra` 完全解耦。
///
/// 触发端在 `context.push(path, extra: ...)` 前调用 [stage] 登记起点与动态落点解析器；
/// 路由表的 `pageBuilder` 调用 [buildPage] 消费登记并返回 [MorphPage]；
/// 未登记时（例如二级页再前进、`/import/webview`、独立路由测试）一律回退 [MaterialPage]。
class PageMorphCoordinator {
  PageMorphCoordinator._();

  static _StagedMorphEntry? _pending;
  static final Map<LocalKey, PageMorphSpec> _activeByPageKey =
      <LocalKey, PageMorphSpec>{};

  /// 为即将推送的 [path] 登记一次性生长转场配置；若本帧未被消费则自动清理防串用。
  static void stage({
    required String path,
    required PageMorphSpec spec,
  }) {
    final entry = _StagedMorphEntry(path: path, spec: spec);
    _pending = entry;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(_pending, entry)) {
        _pending = null;
      }
    });
  }

  /// 为路由 [pageKey] 消费已登记的 [PageMorphSpec]；同一 [pageKey] 重建时复用已绑定配置。
  static PageMorphSpec? consume(String path, {required LocalKey pageKey}) {
    final existing = _activeByPageKey[pageKey];
    if (existing != null) return existing;

    final pending = _pending;
    if (pending != null && pending.path == path) {
      _pending = null;
      _activeByPageKey[pageKey] = pending.spec;
      return pending.spec;
    }
    return null;
  }

  /// 路由彻底销毁时释放对应 [pageKey] 的绑定记录。
  static void release(LocalKey pageKey) {
    _activeByPageKey.remove(pageKey);
  }

  /// 显式使当前所在 [MorphPageRoute] 的返回落点失效（例如编辑页删课或改了星期/节次/周次后立刻退出，
  /// 此时下层 Drift 流尚未重建课表网格，直接走 0.92 缩小淡出而不缩回过期旧位置）。
  static void invalidateCurrentReturnTarget(BuildContext context) {
    final route = ModalRoute.of(context);
    if (route is MorphPageRoute<dynamic>) {
      route.invalidateReturnTarget();
    }
  }

  /// 根据是否登记了生长锚点构建 [MorphPage] 或平台默认 [MaterialPage]。
  static Page<void> buildPage({
    required GoRouterState state,
    required Widget child,
  }) {
    final path =
        state.uri.path.isEmpty ? state.matchedLocation : state.uri.path;
    final spec = consume(path, pageKey: state.pageKey);
    if (spec == null) {
      return MaterialPage<void>(key: state.pageKey, child: child);
    }
    return MorphPage<void>(
      key: state.pageKey,
      spec: spec,
      onRouteDisposed: () => release(state.pageKey),
      child: child,
    );
  }

  /// 仅供测试在用例间重置静态状态。
  @visibleForTesting
  static void resetForTest() {
    _pending = null;
    _activeByPageKey.clear();
  }
}

/// 使用「按钮/胶囊/卡片长成页面」转场的自定义 [Page]。
class MorphPage<T> extends Page<T> {
  final PageMorphSpec spec;
  final Widget child;
  final VoidCallback? onRouteDisposed;

  const MorphPage({
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    required this.spec,
    required this.child,
    this.onRouteDisposed,
  });

  @override
  Route<T> createRoute(BuildContext context) {
    return MorphPageRoute<T>(page: this);
  }
}

class _LiveMorphFrameBox {
  Rect? rect;
  double radius = 0.0;
  Color? color;
}

class _MorphExitSession {
  final double startProgress;
  final Rect startRect;
  final double startRadius;
  final Color startColor;
  final PageMorphAnchor? target;

  const _MorphExitSession({
    required this.startProgress,
    required this.startRect,
    required this.startRadius,
    required this.startColor,
    required this.target,
  });
}

/// 由真实弹簧驱动、全程经由 [SnapshotWidget] 缩放且支持 Android 14+ 预测式返回的生长页面路由。
class MorphPageRoute<T> extends PageRoute<T> {
  final _LiveMorphFrameBox _liveFrame = _LiveMorphFrameBox();
  _MorphExitSession? _exitSession;
  ({Rect rect, double radius, Color color})? _pendingPredictiveCommit;
  bool _returnTargetInvalidated = false;

  MorphPageRoute({required MorphPage<T> page}) : super(settings: page);

  MorphPage<T> get _page => settings as MorphPage<T>;

  PageMorphSpec get spec => _page.spec;

  /// 标记当前路由的返回落点已失效，退出时强制走 0.92 缩小淡出。
  void invalidateReturnTarget() {
    _returnTargetInvalidated = true;
  }

  bool get _reduceMotion {
    final ctx = navigator?.context;
    return ctx != null && (MediaQuery.maybeDisableAnimationsOf(ctx) ?? false);
  }

  @override
  bool get opaque => true;

  @override
  bool get maintainState => true;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => _reduceMotion
      ? const Duration(milliseconds: 120)
      : const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration => _reduceMotion
      ? const Duration(milliseconds: 120)
      : const Duration(milliseconds: 200);

  // 下层课表页面保持静止、仅压暗，不参与缩放或位移。
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) => false;

  // 从本页继续前进至三级页面（如设置 -> 学期管理）走平台默认转场。
  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) => true;

  @override
  Simulation? createSimulation({required bool forward}) {
    if (_reduceMotion) return null;
    final ctrl = controller!;
    if (forward) {
      _exitSession = null;
      return SpringSimulation(
        AppMotion.grow,
        ctrl.value,
        1.0,
        ctrl.velocity,
        snapToEnd: true,
        tolerance: AppMotion.normalizedTolerance,
      );
    }

    final predictive = _pendingPredictiveCommit;
    _pendingPredictiveCommit = null;

    final ctx = navigator?.context;
    final screenSize =
        ctx != null ? MediaQuery.sizeOf(ctx) : const Size(360, 800);
    final pageBg = ctx != null
        ? Theme.of(ctx).scaffoldBackgroundColor
        : Colors.white;

    final double startProgress;
    final Rect startRect;
    final double startRadius;
    final Color startColor;
    final double initialVelocity;

    if (predictive != null) {
      startProgress = 1.0;
      startRect = predictive.rect;
      startRadius = predictive.radius;
      startColor = predictive.color;
      initialVelocity = 0.0;
    } else {
      startProgress = ctrl.value;
      startRect = _liveFrame.rect ?? (Offset.zero & screenSize);
      startRadius = _liveFrame.radius;
      startColor = _liveFrame.color ?? pageBg;
      initialVelocity = ctrl.velocity;
    }

    _exitSession = _MorphExitSession(
      startProgress: startProgress,
      startRect: startRect,
      startRadius: startRadius,
      startColor: startColor,
      target: _returnTargetInvalidated ? null : spec.resolveReturnTarget(),
    );

    return SpringSimulation(
      AppMotion.exit,
      ctrl.value,
      0.0,
      initialVelocity,
      snapToEnd: true,
      // 整页大距离收起使用精细容差，避免末帧跳吸。
      tolerance: AppMotion.normalizedTolerance,
    );
  }

  /// 预测式返回开始：临时关闭底层不透明裁剪以露出下层课表。
  void _revealUnderneathForPredictiveBack() {
    if (overlayEntries.isNotEmpty) {
      overlayEntries.first.opaque = false;
    }
  }

  /// 预测式返回取消并弹回全屏后恢复不透明优化。
  void _restoreOpaqueIfSettled() {
    if (isCurrent && (animation?.isCompleted ?? false)) {
      if (overlayEntries.isNotEmpty) {
        overlayEntries.first.opaque = opaque;
      }
    }
  }

  /// 预测式返回提交：记录当前缩小后的精确矩形与圆角，直接衔接 `exit` 弹簧缩回落点。
  void _commitPredictiveBack({
    required Rect fromRect,
    required double fromRadius,
    required Color fromColor,
  }) {
    if (!isCurrent) return;
    _pendingPredictiveCommit = (
      rect: fromRect,
      radius: fromRadius,
      color: fromColor,
    );
    navigator?.pop();
  }

  @override
  void dispose() {
    _page.onRouteDisposed?.call();
    super.dispose();
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: _page.child,
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return _MorphPageTransition<T>(
      route: this,
      animation: animation,
      child: child,
    );
  }
}

class _MorphPageTransition<T> extends StatefulWidget {
  final MorphPageRoute<T> route;
  final Animation<double> animation;
  final Widget child;

  const _MorphPageTransition({
    required this.route,
    required this.animation,
    required this.child,
  });

  @override
  State<_MorphPageTransition<T>> createState() => _MorphPageTransitionState<T>();
}

class _MorphPageTransitionState<T> extends State<_MorphPageTransition<T>>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final SnapshotController _snapshotController = SnapshotController(
    allowSnapshotting: false,
  );
  late final AnimationController _backCancelController =
      AnimationController.unbounded(vsync: this, value: 0.0)
        ..addListener(_onBackCancelTick);

  bool _inBackGesture = false;
  bool _cancelingBack = false;
  bool _userGestureActive = false;
  int _cancelGeneration = 0;
  double _backProgress = 0.0;
  SwipeEdge? _backSwipeEdge;
  double? _backStartTouchY;
  double? _backCurrentTouchY;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.animation.addListener(_syncSnapshotState);
    widget.animation.addStatusListener(_onAnimationStatusChanged);
  }

  @override
  void didUpdateWidget(covariant _MorphPageTransition<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeListener(_syncSnapshotState);
      oldWidget.animation.removeStatusListener(_onAnimationStatusChanged);
      widget.animation.addListener(_syncSnapshotState);
      widget.animation.addStatusListener(_onAnimationStatusChanged);
    }
  }

  @override
  void dispose() {
    _cancelGeneration++;
    WidgetsBinding.instance.removeObserver(this);
    widget.animation.removeListener(_syncSnapshotState);
    widget.animation.removeStatusListener(_onAnimationStatusChanged);
    _backCancelController.removeListener(_onBackCancelTick);
    _backCancelController.dispose();
    _inBackGesture = false;
    _cancelingBack = false;
    _ensureUserGestureStopped();
    _snapshotController.dispose();
    super.dispose();
  }

  void _ensureUserGestureStarted() {
    if (_userGestureActive) return;
    _userGestureActive = true;
    widget.route.navigator?.didStartUserGesture();
  }

  void _ensureUserGestureStopped() {
    if (!_userGestureActive) return;
    _userGestureActive = false;
    widget.route.navigator?.didStopUserGesture();
  }

  void _onAnimationStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.reverse &&
        (_inBackGesture || _cancelingBack)) {
      // 回弹或手势期间被程序 pop 打断：立即终止预测式回弹，避免劫持正常退场。
      _cancelGeneration++;
      _backCancelController.stop();
      _inBackGesture = false;
      _cancelingBack = false;
      _backProgress = 0.0;
      _backStartTouchY = null;
      _backCurrentTouchY = null;
      _ensureUserGestureStopped();
    }
    _syncSnapshotState();
  }

  void _onBackCancelTick() {
    if (!mounted) return;
    setState(() {
      _backProgress = _backCancelController.value.clamp(0.0, 1.0);
    });
  }

  void _syncSnapshotState() {
    if (!mounted) return;
    final reduceMotion = AppMotion.reduceMotion(context);
    if (reduceMotion) {
      _snapshotController.allowSnapshotting = false;
      return;
    }
    final status = widget.animation.status;
    final bool shouldSnapshot;
    if (_inBackGesture || _cancelingBack) {
      shouldSnapshot = true;
    } else if (status == AnimationStatus.reverse) {
      shouldSnapshot = true;
    } else if (status == AnimationStatus.forward &&
        widget.animation.value >= 0.12) {
      shouldSnapshot = true;
    } else {
      shouldSnapshot = false;
    }
    _snapshotController.allowSnapshotting = shouldSnapshot;
  }

  // ---- Android 14+ 预测式返回回调（严格尊重 PopScope / popDisposition）----

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (!mounted || backEvent.isButtonEvent) return false;
    if (!widget.route.isCurrent || !widget.route.popGestureEnabled) {
      return false;
    }
    if (AppMotion.reduceMotion(context)) return false;

    _cancelGeneration++;
    _backCancelController.stop();
    _cancelingBack = false;
    _inBackGesture = true;
    _backProgress = backEvent.progress.clamp(0.0, 1.0);
    _backSwipeEdge = backEvent.swipeEdge;
    _backStartTouchY = backEvent.touchOffset?.dy;
    _backCurrentTouchY = backEvent.touchOffset?.dy;
    _snapshotController.allowSnapshotting = true;
    widget.route._revealUnderneathForPredictiveBack();
    _ensureUserGestureStarted();
    setState(() {});
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!mounted || !_inBackGesture) return;
    if (!widget.route.isCurrent) {
      _abortBackGesture();
      return;
    }
    setState(() {
      _backProgress = backEvent.progress.clamp(0.0, 1.0);
      _backSwipeEdge = backEvent.swipeEdge;
      _backCurrentTouchY = backEvent.touchOffset?.dy;
    });
  }

  @override
  void handleCommitBackGesture() {
    if (!mounted || !_inBackGesture) return;
    if (!widget.route.isCurrent) {
      _abortBackGesture();
      return;
    }
    _cancelGeneration++;
    final screenSize = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final frame = _currentPredictiveFrame(screenSize, theme);
    _inBackGesture = false;
    _cancelingBack = false;
    _backProgress = 0.0;
    _backStartTouchY = null;
    _backCurrentTouchY = null;
    _ensureUserGestureStopped();
    _snapshotController.allowSnapshotting = true;
    widget.route._commitPredictiveBack(
      fromRect: frame.rect,
      fromRadius: frame.radius,
      fromColor: frame.containerColor,
    );
  }

  @override
  void handleCancelBackGesture() {
    if (!mounted || !_inBackGesture) return;
    if (!widget.route.isCurrent) {
      _abortBackGesture();
      return;
    }
    final gen = ++_cancelGeneration;
    _inBackGesture = false;
    _cancelingBack = true;
    _backCancelController.value = _backProgress;
    AppMotion.animateSpring(
      _backCancelController,
      spring: AppMotion.exit,
      to: 0.0,
      velocity: 0.0,
      tolerance: AppMotion.normalizedTolerance,
    ).whenCompleteOrCancel(() {
      if (!mounted || gen != _cancelGeneration) return;
      _cancelingBack = false;
      _backProgress = 0.0;
      _backStartTouchY = null;
      _backCurrentTouchY = null;
      _ensureUserGestureStopped();
      widget.route._restoreOpaqueIfSettled();
      _syncSnapshotState();
      setState(() {});
    });
  }

  void _abortBackGesture() {
    _cancelGeneration++;
    _backCancelController.stop();
    _inBackGesture = false;
    _cancelingBack = false;
    _backProgress = 0.0;
    _backStartTouchY = null;
    _backCurrentTouchY = null;
    _ensureUserGestureStopped();
    widget.route._restoreOpaqueIfSettled();
    _syncSnapshotState();
    if (mounted) setState(() {});
  }

  PageMorphFrame _currentPredictiveFrame(Size screenSize, ThemeData theme) {
    final dyDelta = (_backCurrentTouchY != null && _backStartTouchY != null)
        ? (_backCurrentTouchY! - _backStartTouchY!)
        : 0.0;
    return computePredictiveBackFrame(
      progress: _backProgress,
      screenSize: screenSize,
      pageBackgroundColor: theme.scaffoldBackgroundColor,
      isDark: theme.brightness == Brightness.dark,
      swipeEdge: _backSwipeEdge,
      verticalDragDelta: dyDelta,
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = AppMotion.reduceMotion(context);
    final snapshotChild = SnapshotWidget(
      key: const Key('page-morph-snapshot'),
      controller: _snapshotController,
      mode: SnapshotMode.permissive,
      child: widget.child,
    );

    if (reduceMotion) {
      return FadeTransition(
        opacity: widget.animation,
        child: snapshotChild,
      );
    }

    final screenSize = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final pageBg = theme.scaffoldBackgroundColor;
    final fullRect = Offset.zero & screenSize;

    return AnimatedBuilder(
      animation: widget.animation,
      builder: (context, child) {
        final status = widget.animation.status;
        final isPredictive = _inBackGesture || _cancelingBack;
        final isSettled = status == AnimationStatus.completed && !isPredictive;

        final PageMorphFrame frame;
        final PageMorphAnchor? activeAnchor;

        if (isSettled) {
          frame = PageMorphFrame(
            rect: fullRect,
            radius: 0.0,
            containerColor: Colors.transparent,
            pageContentOpacity: 1.0,
            anchorContentOpacity: 0.0,
            scrimAlpha: 0.0,
            shadowAlpha: 0.0,
            overallOpacity: 1.0,
          );
          activeAnchor = null;
        } else if (isPredictive) {
          frame = _currentPredictiveFrame(screenSize, theme);
          activeAnchor = null;
        } else if (status == AnimationStatus.reverse &&
            widget.route._exitSession != null) {
          final exit = widget.route._exitSession!;
          frame = computePageMorphExitFrame(
            t: widget.animation.value,
            startProgress: exit.startProgress,
            startRect: exit.startRect,
            startRadius: exit.startRadius,
            startColor: exit.startColor,
            target: exit.target,
            screenSize: screenSize,
            pageBackgroundColor: pageBg,
            isDark: isDark,
          );
          activeAnchor = exit.target;
        } else {
          frame = computePageMorphOpenFrame(
            t: widget.animation.value,
            origin: widget.route.spec.origin,
            screenSize: screenSize,
            pageBackgroundColor: pageBg,
            isDark: isDark,
          );
          activeAnchor = widget.route.spec.origin;
        }

        // 实时记录渲染几何，供中途打断反向时零跳变衔接。
        widget.route._liveFrame
          ..rect = frame.rect
          ..radius = frame.radius
          ..color = isSettled ? pageBg : frame.containerColor;

        final widthScale = screenSize.width > 0
            ? (frame.rect.width / screenSize.width).clamp(0.01, 2.0)
            : 1.0;

        // 保持固定子树结构，确保静止态与动画态切换时子页面 State 永不重建。
        return Stack(
          fit: StackFit.expand,
          children: [
            if (frame.scrimAlpha > 0.002)
              Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(
                    color: Colors.black.withValues(alpha: frame.scrimAlpha),
                  ),
                ),
              ),
            Positioned.fromRect(
              rect: frame.rect,
              child: Opacity(
                opacity: frame.overallOpacity.clamp(0.0, 1.0),
                child: DecoratedBox(
                  key: const Key('page-morph-container'),
                  decoration: BoxDecoration(
                    borderRadius: frame.radius > 0.01
                        ? BorderRadius.circular(frame.radius)
                        : null,
                    boxShadow: frame.shadowAlpha > 0.002
                        ? [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: frame.shadowAlpha),
                              blurRadius: 30,
                              offset: const Offset(0, 10),
                            ),
                          ]
                        : null,
                  ),
                  child: ClipRRect(
                    borderRadius: frame.radius > 0.01
                        ? BorderRadius.circular(frame.radius)
                        : BorderRadius.zero,
                    clipBehavior: isSettled ? Clip.none : Clip.antiAlias,
                    child: ColoredBox(
                      color: frame.containerColor,
                      child: Stack(
                        clipBehavior: isSettled ? Clip.none : Clip.hardEdge,
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            width: screenSize.width,
                            height: screenSize.height,
                            child: Transform.scale(
                              scale: isSettled ? 1.0 : widthScale,
                              alignment: Alignment.topLeft,
                              child: Opacity(
                                opacity: frame.pageContentOpacity
                                    .clamp(0.0, 1.0),
                                child: IgnorePointer(
                                  ignoring: !isSettled,
                                  child: child!,
                                ),
                              ),
                            ),
                          ),
                          if (activeAnchor != null &&
                              activeAnchor.contentBuilder != null &&
                              frame.anchorContentOpacity > 0.002)
                            if (activeAnchor.centerContent)
                              Positioned.fill(
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: frame.anchorContentOpacity
                                        .clamp(0.0, 1.0),
                                    child: Center(
                                      child:
                                          activeAnchor.contentBuilder!(context),
                                    ),
                                  ),
                                ),
                              )
                            else
                              Positioned(
                                left: 0,
                                top: 0,
                                width: activeAnchor.rect.width,
                                height: activeAnchor.rect.height,
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: frame.anchorContentOpacity
                                        .clamp(0.0, 1.0),
                                    child:
                                        activeAnchor.contentBuilder!(context),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
      child: snapshotChild,
    );
  }
}
