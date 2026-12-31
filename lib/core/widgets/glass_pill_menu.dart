import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/core/widgets/tactile_press.dart';

/// 悬浮胶囊菜单条目。
class GlassPillMenuItem<T> {
  final T value;
  final IconData icon;
  final String label;
  final bool destructive;
  final bool highlighted;

  /// 可选的彩色图标圆片底色（如标题菜单的添加/导入快捷入口）。
  final Color? iconBadgeColor;

  /// 是否由该胶囊原地直接长成新页面（为 true 时选中后立即交棒给页面生长转场，
  /// 不阻塞等待遮罩与其余胶囊收完，避免 180 ms 僵停及暗→亮→暗双闪）。
  final bool growsIntoPage;

  const GlassPillMenuItem({
    required this.value,
    required this.icon,
    required this.label,
    this.destructive = false,
    this.highlighted = false,
    this.iconBadgeColor,
    this.growsIntoPage = false,
  });
}

/// 胶囊菜单纯几何布局结果（供界面定位与单元测试共用）。
class PillMenuLayout {
  final bool fanUpward;
  final double pillHeight;
  final double pillGap;
  final List<Rect> itemRects;
  final List<Offset> originOffsets;

  const PillMenuLayout({
    required this.fanUpward,
    required this.pillHeight,
    required this.pillGap,
    required this.itemRects,
    required this.originOffsets,
  });

  int get itemCount => itemRects.length;

  /// 展开次序（0 = 最先出发，离触发元素最近）。
  int enterOrder(int index) => fanUpward ? (itemCount - 1 - index) : index;

  /// 收起次序（0 = 最先收回，离触发元素最远）。
  int exitOrder(int index) => fanUpward ? index : (itemCount - 1 - index);

  /// 展开错峰延迟（每颗 24 ms）。
  Duration enterDelay(int index) => AppMotion.pillEnterStagger * enterOrder(index);

  /// 收起错峰延迟（每颗 12 ms）。
  Duration exitDelay(int index) => AppMotion.pillExitStagger * exitOrder(index);

  /// 在进度 [progress]（0 = 锚点中心，1 = 目标位置）下第 [index] 颗胶囊的平移偏移。
  Offset translationAt(int index, double progress) =>
      originOffsets[index] * (1.0 - progress);

  /// 第 [index] 颗胶囊在进度 [progress] 下的实时视觉外框（含入场与悬停缩放）。
  /// 与 [_PillMenuLayoutDelegate] 的平移摆放及 [_SpringGlassPill] 的中心缩放一致。
  Rect visualRectAt(
    int index,
    double progress, {
    double hoverScale = 1.0,
  }) {
    final target = itemRects[index];
    final center = target.center + translationAt(index, progress);
    final enterScale = ui.lerpDouble(0.5, 1.0, progress)!.clamp(0.4, 1.15);
    final scale = enterScale * hoverScale;
    return Rect.fromCenter(
      center: center,
      width: target.width * scale,
      height: target.height * scale,
    );
  }
}

/// 胶囊页面生长转场起点底色（与统一液态玻璃 `capsule` 档位 [LiquidGlassTokens.morphAnchorColor] 对齐）。
Color glassPillSurfaceColor(Brightness brightness) {
  return resolveLiquidGlassTokens(
    variant: LiquidGlassVariant.capsule,
    brightness: brightness,
    mode: LiquidGlassRenderMode.frostedFallback,
  ).morphAnchorColor;
}

/// 胶囊当前真实绘制的不透明度：命中判定与画面渲染共用，避免「可见点不中 / 透明可误触」。
double _computeGlassPillOpacity({
  required double opacityProgress,
  required double spatialProgress,
  required bool reduceMotion,
  required bool closing,
  required bool selected,
  required bool handoffHidden,
}) {
  final baseOpacity = AppMotion.effectsCurve
      .transform(opacityProgress.clamp(0.0, 1.0))
      .clamp(0.0, 1.0);
  if (handoffHidden) return 0.0;
  if (reduceMotion || selected) return 1.0;
  if (closing) {
    final spatialFade = (spatialProgress / 0.35).clamp(0.0, 1.0);
    return math.min(baseOpacity, spatialFade).clamp(0.0, 1.0);
  }
  return baseOpacity;
}

/// 构建单颗胶囊内部内容（图标/彩色圆片 + 文本），供菜单项与页面生长起点淡出共用。
Widget buildGlassPillContent<T>(
  BuildContext context,
  GlassPillMenuItem<T> item, {
  bool hovered = false,
}) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final scheme = theme.colorScheme;
  final isGlass = LiquidGlassSurface.resolveModeOf(
        context,
        variant: LiquidGlassVariant.capsule,
      ) !=
      LiquidGlassRenderMode.accessibilitySolid;
  final fgColor = item.destructive
      ? scheme.error
      : (hovered
          ? (isDark ? Colors.white : scheme.onPrimaryContainer)
          : (item.highlighted ? scheme.primary : scheme.onSurface));

  final List<Shadow>? legibilityShadows = !isGlass
      ? null
      : (isDark
          ? [
              Shadow(
                color: Colors.black.withValues(alpha: 0.65),
                blurRadius: 6,
                offset: const Offset(0, 1),
              ),
            ]
          : [
              Shadow(
                color: Colors.white.withValues(alpha: 0.80),
                blurRadius: 5,
                offset: const Offset(0, 0.5),
              ),
            ]);

  final badgeColor = item.iconBadgeColor;
  final Widget leadingIcon;
  if (badgeColor != null) {
    final Color badgeFill;
    final Color badgeBorder;
    final Color iconColor;
    if (isGlass) {
      if (isDark) {
        badgeFill = Color.alphaBlend(
          badgeColor.withValues(alpha: hovered ? 0.34 : 0.28),
          const Color(0xFF0F172A).withValues(alpha: 0.52),
        );
        badgeBorder =
            Color.lerp(badgeColor, Colors.white, 0.30)!.withValues(alpha: 0.36);
        iconColor = Color.lerp(badgeColor, Colors.white, 0.38)!;
      } else {
        badgeFill = Color.alphaBlend(
          badgeColor.withValues(alpha: hovered ? 0.22 : 0.18),
          Colors.white.withValues(alpha: 0.72),
        );
        badgeBorder = badgeColor.withValues(alpha: 0.28);
        iconColor = Color.lerp(badgeColor, const Color(0xFF0F172A), 0.14)!;
      }
    } else {
      badgeFill = badgeColor.withValues(alpha: isDark ? 0.28 : 0.16);
      badgeBorder = badgeColor.withValues(alpha: isDark ? 0.42 : 0.30);
      iconColor = isDark
          ? Color.lerp(badgeColor, Colors.white, 0.36)!
          : Color.lerp(badgeColor, const Color(0xFF0F172A), 0.12)!;
    }
    leadingIcon = Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: badgeFill,
        shape: BoxShape.circle,
        border: Border.all(color: badgeBorder, width: 0.8),
      ),
      alignment: Alignment.center,
      child: Icon(
        item.icon,
        size: 18,
        color: iconColor,
      ),
    );
  } else {
    leadingIcon = Icon(
      item.icon,
      size: 20,
      color: fgColor,
      shadows: legibilityShadows,
    );
  }

  return Padding(
    padding: EdgeInsets.only(
      left: badgeColor != null ? 12 : 18,
      right: 20,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        leadingIcon,
        SizedBox(width: badgeColor != null ? 10 : 12),
        Flexible(
          child: Text(
            item.label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: fgColor,
              fontWeight: hovered || item.highlighted
                  ? FontWeight.w600
                  : FontWeight.w500,
              shadows: legibilityShadows,
            ),
          ),
        ),
      ],
    ),
  );
}

/// 从选中的胶囊矩形构造页面生长转场起点锚点（供标题菜单与课程卡片长按菜单等入口共用）。
PageMorphAnchor buildGlassPillMorphAnchor<T>({
  required Rect pillRect,
  required GlassPillMenuItem<T> item,
  required Brightness brightness,
  BuildContext? context,
  Color? backgroundColor,
}) {
  final effectiveColor = backgroundColor ??
      (context != null
          ? LiquidGlassSurface.resolveTokensOf(
              context,
              variant: LiquidGlassVariant.capsule,
            ).morphAnchorColor
          : glassPillSurfaceColor(brightness));
  return PageMorphAnchor(
    rect: pillRect,
    backgroundColor: effectiveColor,
    borderRadius: pillRect.shortestSide / 2,
    centerContent: false,
    contentBuilder: (ctx) => Align(
      alignment: Alignment.centerLeft,
      child: buildGlassPillContent(ctx, item),
    ),
  );
}

/// 胶囊标准尺寸常量（规格 §4.5：高 52 dp、间隔 8 dp，与触发元素间距 10 dp）。
const double kGlassPillHeight = 52.0;
const double kGlassPillGap = 8.0;
const double kGlassPillAnchorGap = 10.0;

/// 计算胶囊菜单的展开方向、各颗贴合内容的目标矩形与从触发元素中心出发的初始偏移（纯函数）。
///
/// 传入 [itemWidths] 时每颗胶囊按自身内容宽度独立排布并朝触发元素一侧对齐
/// （右对齐共右缘、左对齐共左缘、居中各自居中）；未传时回退为 [maxMenuWidth]。
PillMenuLayout computePillMenuLayout({
  required Rect anchorRect,
  required Size screenSize,
  required EdgeInsets screenPadding,
  required int itemCount,
  List<double>? itemWidths,
  Alignment preferredHorizontalAlignment = Alignment.topLeft,
  bool preferUpward = false,
  double anchorGap = kGlassPillAnchorGap,
  double pillHeight = kGlassPillHeight,
  double pillGap = kGlassPillGap,
  double maxMenuWidth = 236.0,
  double horizontalMargin = 14.0,
  double verticalMargin = 12.0,
}) {
  if (itemCount <= 0) {
    return PillMenuLayout(
      fanUpward: preferUpward,
      pillHeight: pillHeight,
      pillGap: pillGap,
      itemRects: const [],
      originOffsets: const [],
    );
  }

  final minLeft = screenPadding.left + horizontalMargin;
  final maxRight = math.max(
    minLeft + 80.0,
    screenSize.width - screenPadding.right - horizontalMargin,
  );
  final availableWidth = math.max(80.0, maxRight - minLeft);

  final widths = List<double>.generate(itemCount, (i) {
    final raw = (itemWidths != null && i < itemWidths.length)
        ? itemWidths[i]
        : math.min(maxMenuWidth, availableWidth);
    return raw.clamp(48.0, availableWidth);
  }, growable: false);

  final widest = widths.reduce(math.max);
  final totalHeight = itemCount * pillHeight + (itemCount - 1) * pillGap;

  final spaceBelow =
      screenSize.height - screenPadding.bottom - anchorRect.bottom - anchorGap;
  final spaceAbove = anchorRect.top - screenPadding.top - anchorGap;

  final bool fanUpward;
  if (preferUpward) {
    fanUpward =
        spaceAbove >= totalHeight + verticalMargin || spaceAbove >= spaceBelow;
  } else {
    fanUpward =
        spaceBelow < totalHeight + verticalMargin && spaceAbove > spaceBelow;
  }

  final minTop = screenPadding.top + verticalMargin;
  final maxTop = math.max(
    minTop,
    screenSize.height - screenPadding.bottom - verticalMargin - totalHeight,
  );
  final rawTop = fanUpward
      ? anchorRect.top - anchorGap - totalHeight
      : anchorRect.bottom + anchorGap;
  final top = rawTop.clamp(minTop, maxTop);

  final sharedRight = anchorRect.right
      .clamp(math.min(minLeft + widest, maxRight), maxRight)
      .toDouble();
  final sharedLeft = anchorRect.left
      .clamp(minLeft, math.max(minLeft, maxRight - widest))
      .toDouble();

  final itemRects = List<Rect>.generate(itemCount, (i) {
    final w = widths[i];
    final double left;
    if (preferredHorizontalAlignment.x > 0.25) {
      left = (sharedRight - w)
          .clamp(minLeft, math.max(minLeft, maxRight - w))
          .toDouble();
    } else if (preferredHorizontalAlignment.x < -0.25) {
      left = sharedLeft
          .clamp(minLeft, math.max(minLeft, maxRight - w))
          .toDouble();
    } else {
      left = (anchorRect.center.dx - w / 2)
          .clamp(minLeft, math.max(minLeft, maxRight - w))
          .toDouble();
    }
    return Rect.fromLTWH(
      left,
      top + i * (pillHeight + pillGap),
      w,
      pillHeight,
    );
  }, growable: false);

  final originOffsets = List<Offset>.generate(
    itemCount,
    (i) => anchorRect.center - itemRects[i].center,
    growable: false,
  );

  return PillMenuLayout(
    fanUpward: fanUpward,
    pillHeight: pillHeight,
    pillGap: pillGap,
    itemRects: itemRects,
    originOffsets: originOffsets,
  );
}

/// 胶囊菜单会话句柄：允许触发端的 280 ms 长按识别器直接把同一根手指的移动与抬起
/// 传递给已打开的浮层，彻底告别全局指针路由；宿主销毁时也可同步强清理浮层。
///
/// - [result] 在选中项触发执行时完成：`growsIntoPage == true` 时 0 ms 立即完成交棒起页，
///   `growsIntoPage == false` 或取消时待收起完成再返回；
/// - [closed] 仅在浮层路由真正摘除后完成，供触发端恢复底层锚点与清空引用，避免双影叠加。
class GlassPillMenuSession<T> {
  final Future<T?> result;
  final Future<void> closed;
  final void Function(Offset globalPosition) _onScrubMove;
  final void Function(Offset globalPosition) _onScrubEnd;
  final VoidCallback _onScrubCancel;
  final VoidCallback _onDisposeImmediately;

  GlassPillMenuSession._({
    required this.result,
    required this.closed,
    required void Function(Offset globalPosition) onScrubMove,
    required void Function(Offset globalPosition) onScrubEnd,
    required VoidCallback onScrubCancel,
    required VoidCallback onDisposeImmediately,
  })  : _onScrubMove = onScrubMove,
        _onScrubEnd = onScrubEnd,
        _onScrubCancel = onScrubCancel,
        _onDisposeImmediately = onDisposeImmediately;

  /// 更新扫选手指的全局坐标。
  void updateScrub(Offset globalPosition) => _onScrubMove(globalPosition);

  /// 扫选手指抬起：落在胶囊上即执行，移出胶囊松手保持菜单展开。
  void endScrub(Offset globalPosition) => _onScrubEnd(globalPosition);

  /// 扫选手势取消：清除高亮并保持菜单状态安全。
  void cancelScrub() => _onScrubCancel();

  /// 同步强清理浮层、返回拦截与结果，供触发端 `dispose` 调用防止悬挂。
  void disposeImmediately() => _onDisposeImmediately();
}

/// 遮罩之上的清晰触发元素构建器；[progress] 由可中断弹簧控制器驱动（展开 `pop`、收起 `exit`）。
typedef FloatingAnchorBuilder = Widget Function(
  BuildContext context,
  double progress,
);

/// 路由级胶囊菜单宿主：把胶囊菜单挂载在当前页面路由子树内部（位于静态模糊捕获边界之上），
/// 既保留 280 ms 长按不松手直接扫选（不触发 `Navigator.push` 的 `_cancelActivePointers`），
/// 又保证 `growsIntoPage: true` 推入 `MorphPageRoute` 时新页面恒定绘制在菜单层与模糊底图之上。
class GlassPillMenuHost extends StatefulWidget {
  final Widget child;

  const GlassPillMenuHost({super.key, required this.child});

  static _GlassPillMenuHostState? _maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<_GlassPillMenuHostState>();

  /// 查询当前路由级宿主下是否存在未关闭的胶囊菜单（供系统返回键优先级仲裁）。
  static bool hasOpenMenu(BuildContext context) {
    if (context is StatefulElement &&
        context.state is _GlassPillMenuHostState) {
      return (context.state as _GlassPillMenuHostState)._hasOpenMenu;
    }
    return _maybeOf(context)?._hasOpenMenu ?? false;
  }

  @override
  State<GlassPillMenuHost> createState() => _GlassPillMenuHostState();
}

class _GlassPillMenuHostEntry {
  final Widget widget;
  final VoidCallback onHostDisposed;
  bool removed = false;

  _GlassPillMenuHostEntry({
    required this.widget,
    required this.onHostDisposed,
  });
}

class _GlassPillMenuHostState extends State<GlassPillMenuHost> {
  final List<_GlassPillMenuHostEntry> _entries = <_GlassPillMenuHostEntry>[];

  bool get _hasOpenMenu => _entries.any((e) => !e.removed);

  void _insert(_GlassPillMenuHostEntry entry) {
    if (!mounted || entry.removed) return;
    setState(() => _entries.add(entry));
  }

  void _remove(_GlassPillMenuHostEntry entry) {
    if (entry.removed) return;
    entry.removed = true;
    final didRemove = _entries.remove(entry);
    if (!didRemove || !mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() {});
  }

  @override
  void dispose() {
    final active = List<_GlassPillMenuHostEntry>.of(_entries);
    _entries.clear();
    for (final entry in active) {
      entry.removed = true;
      entry.onHostDisposed();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 始终保持固定 Stack 结构，避免增删菜单层时重挂载 widget.child 或触发课表重建。
    return Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        for (final entry in _entries) Positioned.fill(child: entry.widget),
      ],
    );
  }
}

/// 打开悬浮胶囊菜单并返回会话句柄（支持长按扫选、随时打断与同步强清理）。
///
/// - 存在 [GlassPillMenuHost] 时挂载于当前路由子树内部：不调用 `Navigator.push`，
///   保留 280 ms 长按不松手直接扫选；同时在 `growsIntoPage: true` 推入 `MorphPageRoute` 时，
///   新页面作为更高层路由天然绘制在菜单层与静态模糊底图之上。
/// - 通过 [ModalRoute.registerPopEntry] 拦截系统返回键，避免触发 `AppBar` 自动补返回箭头；
///   `growsIntoPage: true` 选中交棒时 0 ms 立即注销拦截，返回键直达新页面。
GlassPillMenuSession<T> openGlassPillMenu<T>({
  required BuildContext context,
  required Rect anchorRect,
  required List<GlassPillMenuItem<T>> items,
  Alignment preferredHorizontalAlignment = Alignment.topLeft,
  bool preferUpward = false,
  FloatingAnchorBuilder? floatingAnchorBuilder,
  ValueChanged<Rect>? onSelectedRect,
}) {
  if (items.isEmpty) {
    return GlassPillMenuSession<T>._(
      result: Future<T?>.value(null),
      closed: Future<void>.value(),
      onScrubMove: _noopOffset,
      onScrubEnd: _noopOffset,
      onScrubCancel: _noop,
      onDisposeImmediately: _noop,
    );
  }

  final host = GlassPillMenuHost._maybeOf(context);
  final overlay = host == null ? Overlay.of(context, rootOverlay: true) : null;
  final capturedThemes = InheritedTheme.capture(
    from: context,
    to: host != null ? host.context : overlay!.context,
  );
  final capturedTextStyle = DefaultTextStyle.of(context);
  final modalRoute = ModalRoute.of(context);
  // 在插入浮层前一次性截屏并离屏模糊，零 BackdropFilter，失败时静默退化为纯压暗。
  final blurController = StaticBlurBackdropHost.captureController(context);
  final resultCompleter = Completer<T?>();
  final closedCompleter = Completer<void>();
  final overlayKey = GlobalKey<_GlassPillMenuOverlayState<T>>();

  ModalBackPopEntry? popEntry;
  _GlassPillMenuHostEntry? hostEntry;
  OverlayEntry? rootEntry;
  var rootEntryInserted = false;
  var rootEntryRemoved = false;
  var rootEntryDisposed = false;
  var cleanedUp = false;

  void releasePopAndComplete(T? result) {
    final registered = popEntry;
    popEntry = null;
    if (registered != null) {
      modalRoute?.unregisterPopEntry(registered);
      registered.dispose();
    }
    if (!resultCompleter.isCompleted) {
      resultCompleter.complete(result);
    }
  }

  void completeClosed() {
    if (!closedCompleter.isCompleted) {
      closedCompleter.complete();
    }
  }

  void finish(T? result) {
    if (cleanedUp) return;
    cleanedUp = true;
    releasePopAndComplete(result);
    final mountedOverlay = overlayKey.currentState != null;
    final he = hostEntry;
    if (he != null && host != null) {
      host._remove(he);
    }
    final re = rootEntry;
    if (re != null) {
      if (rootEntryInserted && !rootEntryRemoved) {
        rootEntryRemoved = true;
        re.remove();
      }
      if (!rootEntryDisposed) {
        rootEntryDisposed = true;
        re.dispose();
      }
    }
    // 同帧取消（浮层 State 尚未挂载）时由这里回收静态模糊图；已挂载时由其 dispose 回收。
    if (!mountedOverlay) {
      blurController?.dispose();
    }
    completeClosed();
  }

  if (modalRoute != null) {
    popEntry = ModalBackPopEntry(
      onBack: () {
        final state = overlayKey.currentState;
        if (state != null) {
          state.dismissFromBack();
        } else {
          finish(null);
        }
      },
      initialCanPop: false,
    );
    modalRoute.registerPopEntry(popEntry!);
  }

  final menuWidget = capturedThemes.wrap(
    _GlassPillMenuOverlay<T>(
      key: overlayKey,
      anchorRect: anchorRect,
      items: items,
      preferredHorizontalAlignment: preferredHorizontalAlignment,
      preferUpward: preferUpward,
      floatingAnchorBuilder: floatingAnchorBuilder == null
          ? null
          : (anchorContext, progress) => DefaultTextStyle(
                style: capturedTextStyle.style,
                textAlign: capturedTextStyle.textAlign,
                softWrap: capturedTextStyle.softWrap,
                overflow: capturedTextStyle.overflow,
                maxLines: capturedTextStyle.maxLines,
                child: floatingAnchorBuilder(anchorContext, progress),
              ),
      blurController: blurController,
      // 仅挂载于路由级 GlassPillMenuHost 时在生长页下方继续收起其余胶囊；
      // 兜底根 Overlay 路径下起页项立刻摘除，确保非路由 OverlayEntry 永不压盖新页面。
      canAnimateHandoffBehindPage: host != null,
      onSelectedRect: onSelectedRect,
      onSelectionHandoff: releasePopAndComplete,
      onClosed: finish,
    ),
  );

  if (host != null) {
    hostEntry = _GlassPillMenuHostEntry(
      widget: menuWidget,
      onHostDisposed: () => finish(null),
    );
    host._insert(hostEntry);
  } else {
    rootEntry = OverlayEntry(builder: (_) => menuWidget);
    overlay!.insert(rootEntry);
    rootEntryInserted = true;
  }

  return GlassPillMenuSession<T>._(
    result: resultCompleter.future,
    closed: closedCompleter.future,
    onScrubMove: (pos) => overlayKey.currentState?.updateScrub(pos),
    onScrubEnd: (pos) => overlayKey.currentState?.endScrub(pos),
    onScrubCancel: () => overlayKey.currentState?.cancelScrub(),
    onDisposeImmediately: () => finish(null),
  );
}

/// 胶囊菜单触发器：支持「单击静默展开」和「280 ms 长按（`open` 震动）直接扫选」。
///
/// 使用 [RawGestureDetector] 装配自定义 280 ms [LongPressGestureRecognizer]，
/// 通过 [GlassPillMenuSession] 直接驱动已打开的浮层，不使用全局指针路由。
class GlassPillMenuTrigger<T> extends StatefulWidget {
  final List<GlassPillMenuItem<T>> Function(BuildContext context) itemBuilder;
  final ValueChanged<T> onSelected;
  final Alignment preferredHorizontalAlignment;
  final bool preferUpward;
  final String? tooltip;
  final double? pressedScale;
  final FloatingAnchorBuilder? floatingAnchorBuilder;
  final ValueChanged<Rect>? onSelectedRect;
  final Widget Function(BuildContext context, bool isOpen) builder;

  const GlassPillMenuTrigger({
    super.key,
    required this.itemBuilder,
    required this.onSelected,
    required this.builder,
    this.preferredHorizontalAlignment = Alignment.topLeft,
    this.preferUpward = false,
    this.tooltip,
    this.pressedScale,
    this.floatingAnchorBuilder,
    this.onSelectedRect,
  });

  @override
  State<GlassPillMenuTrigger<T>> createState() =>
      _GlassPillMenuTriggerState<T>();
}

class _GlassPillMenuTriggerState<T> extends State<GlassPillMenuTrigger<T>> {
  bool _isOpen = false;
  bool _handoffClosing = false;
  bool _pressed = false;
  Size? _openAnchorSize;
  GlassPillMenuSession<T>? _activeSession;

  @override
  void dispose() {
    _activeSession?.disposeImmediately();
    _activeSession = null;
    super.dispose();
  }

  Rect _anchorRect() {
    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) {
      return Rect.zero;
    }
    final topLeft = renderBox.localToGlobal(Offset.zero);
    return topLeft & renderBox.size;
  }

  void _setPressed(bool value) {
    if (!mounted || widget.pressedScale == null || _pressed == value) return;
    setState(() => _pressed = value);
  }

  GlassPillMenuSession<T>? _open({required bool fromLongPress}) {
    if (!mounted) return null;
    if (_isOpen) {
      if (!_handoffClosing) return _activeSession;
      // 极速退回后若上一轮交棒收尾尚未完成，立即强清再开启新菜单。
      _activeSession?.disposeImmediately();
      _activeSession = null;
      _handoffClosing = false;
      _isOpen = false;
      _openAnchorSize = null;
    }
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return null;

    final anchorRect = _anchorRect();
    if (fromLongPress) {
      AppHaptics.open();
    }

    // 先开启浮层以在隐藏锚点前完成静态模糊截屏，再切 _isOpen 隐藏底层锚点避免重复渲染。
    final session = openGlassPillMenu<T>(
      context: context,
      anchorRect: anchorRect,
      items: items,
      preferredHorizontalAlignment: widget.preferredHorizontalAlignment,
      preferUpward: widget.preferUpward,
      floatingAnchorBuilder: widget.floatingAnchorBuilder,
      onSelectedRect: widget.onSelectedRect,
    );
    setState(() {
      _pressed = false;
      _isOpen = true;
      _handoffClosing = false;
      _openAnchorSize = anchorRect.size;
    });
    _activeSession = session;
    unawaited(
      session.result.then((selected) {
        if (identical(_activeSession, session)) {
          _handoffClosing = true;
        }
        if (!mounted || selected == null) return;
        widget.onSelected(selected);
      }),
    );
    unawaited(
      session.closed.then((_) {
        if (!identical(_activeSession, session)) return;
        _activeSession = null;
        _handoffClosing = false;
        if (!mounted) return;
        setState(() {
          _isOpen = false;
          _openAnchorSize = null;
        });
      }),
    );
    return session;
  }

  @override
  Widget build(BuildContext context) {
    Widget content;
    if (_isOpen &&
        widget.floatingAnchorBuilder != null &&
        _openAnchorSize != null) {
      // 浮层在遮罩上方渲染清晰副本，底层保留等大占位避免重排与重复文本节点。
      content = SizedBox(
        width: _openAnchorSize!.width,
        height: _openAnchorSize!.height,
      );
    } else {
      content = widget.builder(context, _isOpen);
    }

    if (widget.pressedScale != null) {
      content = PressScaleSpring(
        pressed: _pressed && !_isOpen,
        pressedScale: widget.pressedScale!,
        child: content,
      );
    }

    Widget detector = RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: <Type, GestureRecognizerFactory>{
        TapGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
          TapGestureRecognizer.new,
          (instance) {
            instance.onTapDown = (_) {
              if (!_isOpen) _setPressed(true);
            };
            instance.onTapCancel = () => _setPressed(false);
            instance.onTapUp = (_) => _setPressed(false);
            instance.onTap = () => _open(fromLongPress: false);
          },
        ),
        LongPressGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
          () => LongPressGestureRecognizer(
            duration: AppMotion.longPressDuration,
          ),
          (instance) {
            instance.onLongPressStart = (_) {
              _open(fromLongPress: true);
            };
            instance.onLongPressMoveUpdate = (details) {
              _activeSession?.updateScrub(details.globalPosition);
            };
            instance.onLongPressEnd = (details) {
              _activeSession?.endScrub(details.globalPosition);
            };
            instance.onLongPressCancel = () {
              _setPressed(false);
              _activeSession?.cancelScrub();
            };
          },
        ),
      },
      child: content,
    );

    if (widget.tooltip != null) {
      detector = Tooltip(message: widget.tooltip!, child: detector);
    }
    return detector;
  }
}

/// 统一的路由返回键拦截器（经由 `ModalRoute.registerPopEntry` 注册，
/// 绝不向 `LocalHistoryEntry` 写入，确保 `AppBar` 不自动补返回箭头、标题零位移）。
class ModalBackPopEntry implements PopEntry<Object?> {
  final VoidCallback _onBack;

  ModalBackPopEntry({
    required VoidCallback onBack,
    bool initialCanPop = false,
  })  : _onBack = onBack,
        canPopNotifier = ValueNotifier<bool>(initialCanPop);

  @override
  final ValueNotifier<bool> canPopNotifier;

  @override
  void onPopInvoked(bool didPop) {}

  @override
  void onPopInvokedWithResult(bool didPop, Object? result) {
    if (!didPop) {
      _onBack();
    }
  }

  void dispose() => canPopNotifier.dispose();
}

/// 在首帧布局阶段由 `CustomMultiChildLayout` 写入每颗胶囊的精确测量结果，
/// 供命中检测与选中胶囊 `Rect` 捕获共享，避免二次布局闪动。
class _MeasuredLayoutBox {
  PillMenuLayout? layout;
}

class _PillMenuLayoutDelegate extends MultiChildLayoutDelegate {
  final Rect anchorRect;
  final EdgeInsets screenPadding;
  final int itemCount;
  final Alignment preferredHorizontalAlignment;
  final bool preferUpward;
  final List<Animation<double>> spatialAnimations;
  final bool reduceMotion;
  final _MeasuredLayoutBox layoutBox;

  _PillMenuLayoutDelegate({
    required this.anchorRect,
    required this.screenPadding,
    required this.itemCount,
    required this.preferredHorizontalAlignment,
    required this.preferUpward,
    required this.spatialAnimations,
    required this.reduceMotion,
    required this.layoutBox,
    required super.relayout,
  });

  @override
  void performLayout(Size size) {
    const horizontalMargin = 14.0;
    final maxWidth = math.max(
      80.0,
      size.width - screenPadding.left - screenPadding.right - horizontalMargin * 2,
    );
    final constraints = BoxConstraints(
      minWidth: 0,
      maxWidth: maxWidth,
      minHeight: kGlassPillHeight,
      maxHeight: kGlassPillHeight,
    );

    final widths = List<double>.filled(itemCount, 0.0);
    for (var i = 0; i < itemCount; i++) {
      widths[i] = layoutChild(i, constraints).width;
    }

    final layout = computePillMenuLayout(
      anchorRect: anchorRect,
      screenSize: size,
      screenPadding: screenPadding,
      itemCount: itemCount,
      itemWidths: widths,
      preferredHorizontalAlignment: preferredHorizontalAlignment,
      preferUpward: preferUpward,
      pillHeight: kGlassPillHeight,
      pillGap: kGlassPillGap,
      horizontalMargin: horizontalMargin,
    );
    layoutBox.layout = layout;

    for (var i = 0; i < itemCount; i++) {
      final p = reduceMotion ? 1.0 : spatialAnimations[i].value;
      final topLeft = layout.itemRects[i].topLeft + layout.translationAt(i, p);
      positionChild(i, topLeft);
    }
  }

  @override
  bool shouldRelayout(_PillMenuLayoutDelegate oldDelegate) =>
      anchorRect != oldDelegate.anchorRect ||
      screenPadding != oldDelegate.screenPadding ||
      itemCount != oldDelegate.itemCount ||
      preferredHorizontalAlignment != oldDelegate.preferredHorizontalAlignment ||
      preferUpward != oldDelegate.preferUpward ||
      reduceMotion != oldDelegate.reduceMotion;
}

class _GlassPillMenuOverlay<T> extends StatefulWidget {
  final Rect anchorRect;
  final List<GlassPillMenuItem<T>> items;
  final Alignment preferredHorizontalAlignment;
  final bool preferUpward;
  final FloatingAnchorBuilder? floatingAnchorBuilder;
  final StaticBlurSnapshotController? blurController;
  final bool canAnimateHandoffBehindPage;
  final ValueChanged<Rect>? onSelectedRect;
  final void Function(T? value) onSelectionHandoff;
  final void Function(T? value) onClosed;

  const _GlassPillMenuOverlay({
    super.key,
    required this.anchorRect,
    required this.items,
    required this.preferredHorizontalAlignment,
    required this.preferUpward,
    required this.floatingAnchorBuilder,
    required this.blurController,
    required this.canAnimateHandoffBehindPage,
    required this.onSelectedRect,
    required this.onSelectionHandoff,
    required this.onClosed,
  });

  @override
  State<_GlassPillMenuOverlay<T>> createState() =>
      _GlassPillMenuOverlayState<T>();
}

class _GlassPillMenuOverlayState<T> extends State<_GlassPillMenuOverlay<T>>
    with TickerProviderStateMixin {
  late final AnimationController _scrimController = AnimationController(
    vsync: this,
    duration: AppMotion.scrimDuration,
    reverseDuration: AppMotion.scrimDuration,
  );
  // 触发元素清晰副本的独立弹簧（+ 旋转 45° 变色、卡片 1.03 倍浮起）。
  late final AnimationController _anchorController =
      AnimationController.unbounded(vsync: this, value: 0.0);
  late final List<AnimationController> _pillControllers = List.generate(
    widget.items.length,
    (_) => AnimationController.unbounded(vsync: this, value: 0.0),
    growable: false,
  );
  late final List<AnimationController> _opacityControllers = List.generate(
    widget.items.length,
    (_) => AnimationController(
      vsync: this,
      duration: AppMotion.pillOpacityDuration,
      reverseDuration: const Duration(milliseconds: 145),
    ),
    growable: false,
  );
  late final List<AnimationController> _hoverControllers = List.generate(
    widget.items.length,
    (_) => AnimationController.unbounded(vsync: this, value: 1.0),
    growable: false,
  );
  late final List<GlobalKey> _itemKeys = List.generate(
    widget.items.length,
    (_) => GlobalKey(),
    growable: false,
  );
  // 使用 VSync 帧时钟驱动 stagger，保证与弹簧动画同步、遵守 timeDilation 并在空闲时零活动 Ticker。
  Ticker? _staggerTicker;
  final List<_ScheduledStagger> _pendingStaggers = <_ScheduledStagger>[];
  late final Listenable _spatialRelayout = Listenable.merge(_pillControllers);

  // 所有同屏胶囊共享同一稳定的 BackdropKey，避免悬停重绘重建键并合并单次 backdrop 纹理读取。
  final BackdropKey _pillsBackdropKey = BackdropKey();
  final _MeasuredLayoutBox _measuredLayoutBox = _MeasuredLayoutBox();
  PillMenuLayout? _fallbackLayout;
  int? _hoveredIndex;
  int? _selectedIndex;
  int? _activePointerId;
  int? _downPillIndex;
  Offset? _downPosition;
  bool _downOnBarrier = false;
  bool _downOnAnchor = false;
  bool _closing = false;
  bool _handoffToPage = false;
  bool _started = false;

  PillMenuLayout get _activeLayout =>
      _measuredLayoutBox.layout ?? _fallbackLayout!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final media = MediaQuery.of(context);
    _fallbackLayout = computePillMenuLayout(
      anchorRect: widget.anchorRect,
      screenSize: media.size,
      screenPadding: media.padding,
      itemCount: widget.items.length,
      preferredHorizontalAlignment: widget.preferredHorizontalAlignment,
      preferUpward: widget.preferUpward,
    );
    if (_started) return;
    _started = true;
    _startEnter();
  }

  @override
  void dispose() {
    _cancelAllStaggers();
    _staggerTicker?.dispose();
    _staggerTicker = null;
    _scrimController.dispose();
    _anchorController.dispose();
    for (var i = 0; i < widget.items.length; i++) {
      _pillControllers[i].dispose();
      _opacityControllers[i].dispose();
      _hoverControllers[i].dispose();
    }
    widget.blurController?.dispose();
    // 兜底释放 PopEntry 与 Completer，防止浮层外部销毁时泄漏。
    widget.onClosed(null);
    super.dispose();
  }

  void _cancelAllStaggers() {
    _pendingStaggers.clear();
    _staggerTicker?.stop();
  }

  void _scheduleStaggers(List<_ScheduledStagger> tasks) {
    _cancelAllStaggers();
    for (final task in tasks) {
      if (task.delay <= Duration.zero) {
        task.callback(Duration.zero);
      } else {
        _pendingStaggers.add(task);
      }
    }
    if (_pendingStaggers.isEmpty) return;
    _staggerTicker ??= createTicker(_onStaggerTick);
    if (!_staggerTicker!.isActive) {
      _staggerTicker!.start();
    }
  }

  void _onStaggerTick(Duration elapsed) {
    if (!mounted) {
      _cancelAllStaggers();
      return;
    }
    for (var i = _pendingStaggers.length - 1; i >= 0; i--) {
      if (elapsed >= _pendingStaggers[i].delay) {
        final task = _pendingStaggers.removeAt(i);
        task.callback(elapsed - task.delay);
      }
    }
    if (_pendingStaggers.isEmpty) {
      _staggerTicker?.stop();
    }
  }

  void _startEnter() {
    final layout = _activeLayout;
    final reduceMotion = AppMotion.reduceMotion(context);
    if (reduceMotion) {
      _scrimController.value = 1.0;
      _anchorController.value = 1.0;
      for (var i = 0; i < widget.items.length; i++) {
        _pillControllers[i].value = 1.0;
        _opacityControllers[i].value = 1.0;
      }
      return;
    }

    _scrimController.forward();
    AppMotion.animateSpring(
      _anchorController,
      spring: AppMotion.pop,
      to: 1.0,
      tolerance: AppMotion.normalizedTolerance,
    );
    final tasks = <_ScheduledStagger>[
      for (var i = 0; i < widget.items.length; i++)
        _ScheduledStagger(layout.enterDelay(i), (_) {
          if (!mounted || _closing) return;
          _launchPillEnter(i);
        }),
    ];
    _scheduleStaggers(tasks);
  }

  void _launchPillEnter(int index) {
    AppMotion.animateSpring(
      _pillControllers[index],
      spring: AppMotion.pop,
      to: 1.0,
      tolerance: AppMotion.normalizedTolerance,
    );
    _opacityControllers[index].forward();
  }

  void dismissFromBack() => _dismiss(null);

  void updateScrub(Offset globalPosition) {
    if (_closing) return;
    _updateHovered(globalPosition, playTick: true);
  }

  void endScrub(Offset globalPosition) {
    if (_closing) return;
    final hit = _hitTest(globalPosition);
    if (hit != null) {
      _select(hit);
    } else {
      // 移出胶囊后松手保持菜单展开，交由点空白 / × / 返回键关闭。
      _setHovered(null);
    }
  }

  void cancelScrub() {
    if (_closing) return;
    _setHovered(null);
  }

  /// 胶囊当前帧实际画在屏幕上的全局矩形（跟随弹簧平移与缩放），供命中测试使用。
  Rect? _pillVisualGlobalRect(int index) {
    final layout = _measuredLayoutBox.layout ?? _fallbackLayout;
    if (layout == null) return null;
    final reduceMotion = AppMotion.reduceMotion(context);
    final p = reduceMotion ? 1.0 : _pillControllers[index].value;
    final hoverScale = reduceMotion ? 1.0 : _hoverControllers[index].value;
    final localRect = layout.visualRectAt(
      index,
      p,
      hoverScale: hoverScale,
    );
    final overlayBox = context.findRenderObject() as RenderBox?;
    if (overlayBox != null && overlayBox.hasSize) {
      return localRect.shift(overlayBox.localToGlobal(Offset.zero));
    }
    return localRect;
  }

  /// 选中胶囊交棒给页面生长转场的锚点：跟随当前动画中心，保留未缩放的测量宽高（高 52 dp）。
  Rect? _pillGlobalRect(int index) {
    final visual = _pillVisualGlobalRect(index);
    if (visual == null) return null;
    final layout = _measuredLayoutBox.layout ?? _fallbackLayout;
    if (layout == null) return visual;
    final target = layout.itemRects[index];
    return Rect.fromCenter(
      center: visual.center,
      width: target.width,
      height: target.height,
    );
  }

  double _pillOpacity(int index) {
    final reduceMotion = AppMotion.reduceMotion(context);
    return _computeGlassPillOpacity(
      opacityProgress: _opacityControllers[index].value,
      spatialProgress: reduceMotion ? 1.0 : _pillControllers[index].value,
      reduceMotion: reduceMotion,
      closing: _closing,
      selected: _selectedIndex == index,
      handoffHidden: _handoffToPage && _selectedIndex == index,
    );
  }

  int? _hitTest(Offset globalPos) {
    // 浮起触发副本绘制在胶囊列表之上，锚点矩形内的触点归锚点自身处理。
    if (widget.anchorRect.contains(globalPos)) return null;
    var bestIndex = -1;
    var bestDistanceSq = double.infinity;
    for (var i = 0; i < widget.items.length; i++) {
      if (_pillOpacity(i) <= 0.05) continue;
      final rect = _pillVisualGlobalRect(i);
      if (rect == null || !rect.inflate(4).contains(globalPos)) continue;
      // 飞行途中胶囊彼此重叠时，选中心离触点最近的一颗，避免误选边缘擦到的相邻项。
      final distanceSq = (rect.center - globalPos).distanceSquared;
      if (distanceSq < bestDistanceSq) {
        bestDistanceSq = distanceSq;
        bestIndex = i;
      }
    }
    return bestIndex < 0 ? null : bestIndex;
  }

  void _setHovered(int? next) {
    final prev = _hoveredIndex;
    if (prev == next) return;
    final reduceMotion = mounted && AppMotion.reduceMotion(context);
    if (prev != null) {
      AppMotion.animateSpring(
        _hoverControllers[prev],
        spring: AppMotion.pop,
        to: 1.0,
        reduceMotion: reduceMotion,
      );
    }
    if (next != null) {
      AppMotion.animateSpring(
        _hoverControllers[next],
        spring: AppMotion.pop,
        to: 1.04,
        reduceMotion: reduceMotion,
      );
    }
    if (mounted) {
      setState(() => _hoveredIndex = next);
    } else {
      _hoveredIndex = next;
    }
  }

  void _updateHovered(Offset globalPos, {required bool playTick}) {
    final hit = _hitTest(globalPos);
    if (hit == _hoveredIndex) return;
    if (hit != null && playTick) {
      AppHaptics.tick();
    }
    _setHovered(hit);
  }

  void _select(int index) {
    if (_closing) return;
    final item = widget.items[index];
    final selectedRect = _pillGlobalRect(index);
    if (selectedRect != null) {
      widget.onSelectedRect?.call(selectedRect);
    }
    _setHovered(null);
    if (item.growsIntoPage) {
      // 起页项：立刻注销返回拦截并回调起页（0 ms 衔接给 MorphPageRoute）。
      // 位于 GlassPillMenuHost 内时，选中胶囊隐藏、其余胶囊与遮罩在生长页下方迅速收起；
      // 无宿主兜底时立刻摘除，避免非路由 OverlayEntry 压盖生长中的新页面。
      if (!mounted ||
          AppMotion.reduceMotion(context) ||
          !widget.canAnimateHandoffBehindPage) {
        _closing = true;
        _selectedIndex = index;
        _activePointerId = null;
        _downPillIndex = null;
        _downPosition = null;
        _cancelAllStaggers();
        widget.onClosed(item.value);
        return;
      }
      widget.onSelectionHandoff(item.value);
      _dismiss(item.value, selectedIndex: index, handoffToPage: true);
      return;
    }
    // 非起页项：选中胶囊不再单独悬停半空，随其余胶囊一起平滑收起再执行。
    _dismiss(item.value);
  }

  Future<void> _dismiss(
    T? value, {
    int? selectedIndex,
    bool handoffToPage = false,
  }) async {
    if (_closing) return;
    _closing = true;
    _selectedIndex = selectedIndex;
    _handoffToPage = handoffToPage;
    _activePointerId = null;
    _downPillIndex = null;
    _downPosition = null;
    _cancelAllStaggers();

    if (!mounted || AppMotion.reduceMotion(context)) {
      widget.onClosed(value);
      return;
    }
    setState(() {});

    final layout = _activeLayout;
    final wasMidEnter = _pillControllers.any(
      (c) => c.isAnimating || (c.value > 0.001 && c.value < 0.92),
    );
    final pending = <Future<void>>[];

    final scrimDone = Completer<void>();
    if (handoffToPage) {
      // 交棒起页时迅速淡出菜单的静态模糊与压暗（90 ms），与 MorphPageRoute 的 22% 压暗
      // 平滑衔接，避免双重压暗叠加过暗或暗→亮→暗双闪。
      _scrimController
          .animateTo(
            0.0,
            duration: const Duration(milliseconds: 90),
            curve: Curves.easeOut,
          )
          .whenCompleteOrCancel(() {
            if (!scrimDone.isCompleted) scrimDone.complete();
          });
    } else {
      _scrimController.reverse().whenCompleteOrCancel(() {
        if (!scrimDone.isCompleted) scrimDone.complete();
      });
    }
    pending.add(scrimDone.future);

    final anchorDone = Completer<void>();
    AppMotion.animateSpring(
      _anchorController,
      spring: AppMotion.exit,
      to: 0.0,
      tolerance: AppMotion.exitTolerance,
    ).whenCompleteOrCancel(() {
      if (!anchorDone.isCompleted) anchorDone.complete();
    });
    pending.add(anchorDone.future);

    // 收集需要收起的胶囊（选中项停在原地，其余按离触发元素由远到近收起）。
    final collapsingIndices = <int>[
      for (var i = 0; i < widget.items.length; i++)
        if (i != selectedIndex) i,
    ]..sort((a, b) => layout.exitOrder(a).compareTo(layout.exitOrder(b)));

    final exitTasks = <_ScheduledStagger>[];
    for (var order = 0; order < collapsingIndices.length; order++) {
      final index = collapsingIndices[order];
      final controller = _pillControllers[index];
      // 还没出发的胶囊直接停在 0，不额外启动弹簧。
      if (controller.value <= 0.001 && !controller.isAnimating) {
        _opacityControllers[index].stop();
        _opacityControllers[index].value = 0.0;
        continue;
      }

      final done = Completer<void>();
      pending.add(done.future);

      void startCollapse(Duration lateBy) {
        if (!mounted) {
          if (!done.isCompleted) done.complete();
          return;
        }
        // 补偿帧量化与子 Ticker 首帧延后（最多 1 帧），确保 3 颗胶囊在 60 Hz 下稳定 <= 200 ms 收完。
        var startValue = controller.value;
        var startVelocity = controller.velocity;
        if (lateBy > Duration.zero) {
          final dt = (lateBy.inMicroseconds / Duration.microsecondsPerSecond)
              .clamp(0.0, 0.024);
          final probe = SpringSimulation(
            AppMotion.exit,
            startValue,
            0.0,
            startVelocity,
          );
          startValue = probe.x(dt);
          startVelocity = probe.dx(dt);
          controller.value = startValue;
        }
        AppMotion.animateSpring(
          controller,
          spring: AppMotion.exit,
          to: 0.0,
          velocity: startVelocity,
          tolerance: AppMotion.exitTolerance,
        ).whenCompleteOrCancel(() {
          if (!done.isCompleted) done.complete();
        });
        _opacityControllers[index].reverse();
      }

      // 展开到一半时立即从当前位置与速度反向，避免已起飞的胶囊在等待 stagger 时继续外冲。
      final delay = wasMidEnter
          ? Duration.zero
          : AppMotion.pillExitStagger * order;
      exitTasks.add(_ScheduledStagger(delay, startCollapse));
    }
    _scheduleStaggers(exitTasks);

    await Future.wait(pending);
    // finish 自身幂等，即便期间已 unmount 仍确保 PopEntry 与 OverlayEntry 被彻底回收。
    widget.onClosed(value);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final reduceMotion = AppMotion.reduceMotion(context);

    return IgnorePointer(
      key: const Key('glass-pill-menu-overlay'),
      ignoring: _closing,
      child: Material(
        type: MaterialType.transparency,
        child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          if (!mounted || _closing || _activePointerId != null) return;
          _activePointerId = event.pointer;
          _downPosition = event.position;
          _downPillIndex = null;
          final hit = _hitTest(event.position);
          if (hit != null) {
            _downOnAnchor = false;
            _downOnBarrier = false;
            _downPillIndex = hit;
            _setHovered(hit);
          } else if (widget.anchorRect.inflate(4).contains(event.position)) {
            _downOnAnchor = true;
            _downOnBarrier = false;
          } else {
            _downOnAnchor = false;
            _downOnBarrier = true;
          }
        },
        onPointerMove: (event) {
          if (!mounted || _closing || event.pointer != _activePointerId) return;
          // 从空白遮罩按下后拖动不进入扫选态，避免拖过胶囊松手误触。
          if (_downOnBarrier) return;
          if (_downOnAnchor &&
              !widget.anchorRect.inflate(8).contains(event.position)) {
            _downOnAnchor = false;
          }
          _updateHovered(event.position, playTick: true);
        },
        onPointerUp: (event) {
          if (!mounted || _closing || event.pointer != _activePointerId) return;
          final wasBarrier = _downOnBarrier;
          final wasAnchor = _downOnAnchor;
          final downPillIndex = _downPillIndex;
          final downPosition = _downPosition;
          _activePointerId = null;
          _downOnAnchor = false;
          _downOnBarrier = false;
          _downPillIndex = null;
          _downPosition = null;
          if (wasBarrier) {
            _dismiss(null);
            return;
          }
          // 短点锁定在按下时的胶囊（与 TapGestureRecognizer 一致）：即使胶囊在
          // 按下→抬起之间继续飞行，也不会因松手位置重新命中落空或落到相邻胶囊。
          final isTap = downPosition == null ||
              (event.position - downPosition).distance <= kTouchSlop;
          final hit = isTap && downPillIndex != null
              ? downPillIndex
              : _hitTest(event.position);
          if (hit != null) {
            _select(hit);
          } else if (wasAnchor &&
              widget.anchorRect.inflate(8).contains(event.position)) {
            _dismiss(null);
          } else {
            // 从胶囊拖出到空白处松手：保持菜单展开。
            _setHovered(null);
          }
        },
        onPointerCancel: (event) {
          if (!mounted || event.pointer != _activePointerId) return;
          _activePointerId = null;
          _downOnAnchor = false;
          _downOnBarrier = false;
          _downPillIndex = null;
          _downPosition = null;
          _setHovered(null);
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. ~100 ms 静态模糊 + 压暗遮罩（浅色 17%、深色 40%，零 BackdropFilter）。
            AnimatedBuilder(
              animation: _scrimController,
              builder: (context, _) {
                final t = AppMotion.effectsCurve.transform(
                  _scrimController.value.clamp(0.0, 1.0),
                );
                return StaticBlurBackdrop(
                  snapshotController: widget.blurController,
                  blurOpacity: t,
                  scrimProgress: t,
                );
              },
            ),

            // 2. 贴合各自内容宽度（高 52 dp、间隔 8 dp）且首帧从触发中心起飞的液态玻璃胶囊列表，
            //    经共享 BackdropGroup 合并单次 backdrop 采样以控制多胶囊渲染开销。
            Positioned.fill(
              child: BackdropGroup(
                backdropKey: _pillsBackdropKey,
                child: CustomMultiChildLayout(
                  delegate: _PillMenuLayoutDelegate(
                    anchorRect: widget.anchorRect,
                    screenPadding: media.padding,
                    itemCount: widget.items.length,
                    preferredHorizontalAlignment:
                        widget.preferredHorizontalAlignment,
                    preferUpward: widget.preferUpward,
                    spatialAnimations: _pillControllers,
                    reduceMotion: reduceMotion,
                    layoutBox: _measuredLayoutBox,
                    relayout: _spatialRelayout,
                  ),
                  children: [
                    for (var i = 0; i < widget.items.length; i++)
                      LayoutId(
                        id: i,
                        child: _SpringGlassPill<T>(
                          pillItemKey: ValueKey('glass-pill-item-$i'),
                          pillBoxKey: _itemKeys[i],
                          item: widget.items[i],
                          spatialAnimation: _pillControllers[i],
                          opacityAnimation: _opacityControllers[i],
                          hoverAnimation: _hoverControllers[i],
                          hovered: _hoveredIndex == i,
                          selected: _selectedIndex == i,
                          handoffHidden: _handoffToPage && _selectedIndex == i,
                          closing: _closing,
                          reduceMotion: reduceMotion,
                          onSemanticTap: () => _select(i),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // 3. 遮罩之上保留触发元素清晰副本，由可中断弹簧驱动（+ 旋 45° 成 ×、卡片 1.03x 浮起）。
            if (widget.floatingAnchorBuilder != null)
              Positioned.fromRect(
                rect: widget.anchorRect,
                child: Semantics(
                  onTap: () => _dismiss(null),
                  child: AnimatedBuilder(
                    animation: _anchorController,
                    builder: (context, _) {
                      final progress =
                          reduceMotion ? 1.0 : _anchorController.value;
                      return widget.floatingAnchorBuilder!(context, progress);
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    );
  }
}

class _SpringGlassPill<T> extends StatelessWidget {
  final Key pillItemKey;
  final GlobalKey pillBoxKey;
  final GlassPillMenuItem<T> item;
  final Animation<double> spatialAnimation;
  final Animation<double> opacityAnimation;
  final Animation<double> hoverAnimation;
  final bool hovered;
  final bool selected;
  final bool handoffHidden;
  final bool closing;
  final bool reduceMotion;
  final VoidCallback onSemanticTap;

  const _SpringGlassPill({
    required this.pillItemKey,
    required this.pillBoxKey,
    required this.item,
    required this.spatialAnimation,
    required this.opacityAnimation,
    required this.hoverAnimation,
    required this.hovered,
    required this.selected,
    required this.handoffHidden,
    required this.closing,
    required this.reduceMotion,
    required this.onSemanticTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final glassMode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: LiquidGlassVariant.capsule,
    );
    final isGlass = glassMode != LiquidGlassRenderMode.accessibilitySolid;
    final pillRadius = BorderRadius.circular(kGlassPillHeight / 2);

    final Color? hoverTintOverlay = !hovered
        ? null
        : (item.destructive
            ? scheme.error.withValues(
                alpha: isDark ? 0.30 : (isGlass ? 0.16 : 0.14),
              )
            : (isDark
                ? scheme.primary.withValues(alpha: 0.30)
                : (isGlass
                    ? scheme.primary.withValues(alpha: 0.16)
                    : scheme.primaryContainer.withValues(alpha: 0.88))));

    final BoxDecoration? hoveredDecoration = !hovered
        ? null
        : (isGlass
            ? BoxDecoration(
                borderRadius: pillRadius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: isDark ? 0.18 : 0.42),
                    Colors.transparent,
                  ],
                ),
                border: Border.all(
                  color: item.destructive
                      ? scheme.error.withValues(alpha: isDark ? 0.65 : 0.55)
                      : (isDark
                          ? Colors.white.withValues(alpha: 0.40)
                          : scheme.primary.withValues(alpha: 0.45)),
                  width: 1.1,
                ),
              )
            : BoxDecoration(
                borderRadius: pillRadius,
                border: Border.all(
                  color: item.destructive
                      ? scheme.error.withValues(alpha: 0.72)
                      : scheme.primary.withValues(alpha: 0.72),
                  width: 1.25,
                ),
              ));

    // 保留高度 52 dp 的内层 Container 承载内容与悬停高光边（使用 foregroundDecoration 避免
    // 悬停切边框时引入布局内边距抖动），并在动画帧间复用以零重建子内容。
    final pillContent = Container(
      height: kGlassPillHeight,
      foregroundDecoration: hoveredDecoration,
      child: buildGlassPillContent(context, item, hovered: hovered),
    );

    final merged = Listenable.merge([
      spatialAnimation,
      opacityAnimation,
      hoverAnimation,
    ]);

    return AnimatedBuilder(
      animation: merged,
      builder: (context, child) {
        final p = reduceMotion ? 1.0 : spatialAnimation.value;
        final hoverScale = reduceMotion ? 1.0 : hoverAnimation.value;
        final enterScale = ui.lerpDouble(0.5, 1.0, p)!.clamp(0.4, 1.15);
        final scale = enterScale * hoverScale;

        final opacity = _computeGlassPillOpacity(
          opacityProgress: opacityAnimation.value,
          spatialProgress: p,
          reduceMotion: reduceMotion,
          closing: closing,
          selected: selected,
          handoffHidden: handoffHidden,
        );
        // 入场淡入或退场重叠期间暂停实时 backdrop 采样，避开局部 Opacity saveLayer 隔离
        // 与 BackdropGroup 同键重叠；停稳展开（alpha == 255 且已分离）后自动开启实时液态玻璃。
        final backdropActive = !closing &&
            ui.Color.getAlphaFromOpacity(opacity) == 255 &&
            p >= 0.82;

        return Opacity(
          opacity: opacity,
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.center,
            child: KeyedSubtree(
              key: pillItemKey,
              child: Semantics(
                container: true,
                button: true,
                excludeSemantics: true,
                label: item.label,
                onTap: onSemanticTap,
                child: SizedBox(
                  key: pillBoxKey,
                  height: kGlassPillHeight,
                  child: LiquidGlassSurface(
                    variant: LiquidGlassVariant.capsule,
                    borderRadius: pillRadius,
                    grouped: true,
                    backdropEnabled: backdropActive,
                    tintOverlay: hoverTintOverlay,
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      child: pillContent,
    );
  }
}

class _ScheduledStagger {
  final Duration delay;
  final void Function(Duration lateBy) callback;

  const _ScheduledStagger(this.delay, this.callback);
}

void _noop() {}
void _noopOffset(Offset _) {}
