import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/theme/liquid_glass_tokens.dart';

export 'package:recess/core/theme/liquid_glass_tokens.dart';

/// 液态玻璃 GLSL 片段着色器资源路径（已在 `pubspec.yaml` 中注册）。
const String kLiquidGlassShaderAsset = 'shaders/liquid_glass.frag';

/// 单个液态玻璃表面在绘制当帧计算出的实时物理像素光学参数帧。
@immutable
class LiquidGlassShaderFrame {
  final Rect globalPhysicalRect;
  final double physicalRadius;
  final double physicalBevel;
  final double physicalLensScale;
  final double physicalBlurPx;
  final double saturation;
  final double physicalDispersion;
  final LiquidGlassVariant variant;
  final Brightness brightness;

  const LiquidGlassShaderFrame({
    required this.globalPhysicalRect,
    required this.physicalRadius,
    required this.physicalBevel,
    required this.physicalLensScale,
    required this.physicalBlurPx,
    required this.saturation,
    required this.physicalDispersion,
    required this.variant,
    required this.brightness,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LiquidGlassShaderFrame &&
        other.globalPhysicalRect == globalPhysicalRect &&
        other.physicalRadius == physicalRadius &&
        other.physicalBevel == physicalBevel &&
        other.physicalLensScale == physicalLensScale &&
        other.physicalBlurPx == physicalBlurPx &&
        other.saturation == saturation &&
        other.physicalDispersion == physicalDispersion &&
        other.variant == variant &&
        other.brightness == brightness;
  }

  @override
  int get hashCode => Object.hash(
        globalPhysicalRect,
        physicalRadius,
        physicalBevel,
        physicalLensScale,
        physicalBlurPx,
        saturation,
        physicalDispersion,
        variant,
        brightness,
      );
}

/// 液态玻璃着色器滤镜构建回调，供渲染能力接缝在非 Impeller 测试环境中注入。
typedef LiquidGlassShaderFilterBuilder = ui.ImageFilter Function(
  LiquidGlassShaderFrame frame,
);

/// 液态玻璃渲染能力配置（全仓唯一渲染能力注入接缝的数据载体）。
@immutable
class LiquidGlassCapability {
  /// 覆盖平台是否支持 `ui.ImageFilter.shader`；为 `null` 时读取运行期真实值。
  final bool? supportsShaderFilter;

  /// 覆盖「减弱透明度」无障碍状态，与 `MediaQuery.highContrastOf` 取逻辑或。
  final bool reduceTransparency;

  /// 可选高对比度覆盖值；为 `null` 时仅使用 `MediaQuery.highContrastOf`。
  final bool? highContrastOverride;

  /// 覆盖片段着色器是否已就绪；为 `null` 时读取共享异步加载状态。
  final bool? shaderReady;

  /// 可选自定义着色器滤镜构建器（测试环境在 `liquidShader` 路径替代 Impeller GPU 调用）。
  final LiquidGlassShaderFilterBuilder? shaderFilterBuilder;

  const LiquidGlassCapability({
    this.supportsShaderFilter,
    this.reduceTransparency = false,
    this.highContrastOverride,
    this.shaderReady,
    this.shaderFilterBuilder,
  });

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LiquidGlassCapability &&
        other.supportsShaderFilter == supportsShaderFilter &&
        other.reduceTransparency == reduceTransparency &&
        other.highContrastOverride == highContrastOverride &&
        other.shaderReady == shaderReady &&
        other.shaderFilterBuilder == shaderFilterBuilder;
  }

  @override
  int get hashCode => Object.hash(
        supportsShaderFilter,
        reduceTransparency,
        highContrastOverride,
        shaderReady,
        shaderFilterBuilder,
      );
}

/// 唯一可注入的液态玻璃渲染能力作用域。
///
/// 生产环境无需显式包裹，自动读取 `MediaQuery.highContrastOf(context)`、
/// `ui.ImageFilter.isShaderFilterSupported` 与懒加载的 `FragmentProgram`；
/// 组件测试可包裹子树以确定性覆盖 `liquidShader` / `frostedFallback` / `accessibilitySolid`。
class LiquidGlassCapabilityScope extends InheritedWidget {
  final LiquidGlassCapability capability;

  const LiquidGlassCapabilityScope({
    super.key,
    required this.capability,
    required super.child,
  });

  static LiquidGlassCapability? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<LiquidGlassCapabilityScope>()
        ?.capability;
  }

  @override
  bool updateShouldNotify(LiquidGlassCapabilityScope oldWidget) =>
      capability != oldWidget.capability;
}

/// 全局共享的 `liquid_glass.frag` 懒加载缓存：
/// 所有悬浮面复用同一个 [ui.FragmentProgram]，每个实例自行创建并释放各自的 [ui.FragmentShader]。
class _LiquidGlassShaderCache {
  static ui.FragmentProgram? _program;
  static bool _loadingStarted = false;
  static final ValueNotifier<bool> readyNotifier = ValueNotifier<bool>(false);

  static ui.FragmentProgram? get program => _program;
  static bool get isReady => _program != null;

  static void ensureLoaded() {
    if (_loadingStarted || _program != null) return;
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    _loadingStarted = true;
    ui.FragmentProgram.fromAsset(kLiquidGlassShaderAsset).then(
      (program) {
        _program = program;
        readyNotifier.value = true;
      },
      onError: (_) {
        // 着色器加载异常时静默维持 frostedFallback，永不影响主界面。
      },
    );
  }
}

/// 课表主页五类悬浮控件与浮层共用的统一液态玻璃表面组件。
///
/// - 依据设备能力与无障碍设置自动在 `liquidShader`、`frostedFallback` 与
///   `accessibilitySolid` 三档间切换；
/// - 零 `LayoutBuilder`、静止零活动 `Ticker`；
/// - 支持 `BackdropGroup`（[grouped]）以在同层多颗胶囊间复用单次 backdrop 采样；
/// - 支持 [backdropEnabled] 与 [intensity] 协同控制，隐藏或淡入淡出时保持子元素树稳定。
class LiquidGlassSurface extends StatefulWidget {
  final Widget child;
  final LiquidGlassVariant variant;
  final BorderRadius borderRadius;
  final Clip clipBehavior;

  /// 是否启用实时背景滤镜；关闭时保持子树结构不变以保护进行中的手势识别器。
  final bool backdropEnabled;

  /// 玻璃光学强度 `[0.0, 1.0]`；低于 `0.99` 时自动暂停实时 backdrop 采样以避开局部透明层隔离。
  final double intensity;

  /// 为 `true` 时绑定到最近祖先 [BackdropGroup] 共享 backdrop 纹理读取。
  final bool grouped;

  /// 显式指定 [BackdropKey]（优先级高于 [grouped]）。
  final BackdropKey? backdropKey;

  /// 可选的局部微着色叠加层（例如扫选高亮或危险项色调）。
  final Color? tintOverlay;

  /// 是否绘制玻璃外投影。
  final bool showShadow;

  /// 是否绘制双弧镜面高光倒角环与顶部柔光膜。
  final bool showSpecularRim;

  final EdgeInsetsGeometry? padding;

  const LiquidGlassSurface({
    super.key,
    required this.child,
    this.variant = LiquidGlassVariant.capsule,
    this.borderRadius = const BorderRadius.all(Radius.circular(28)),
    this.clipBehavior = Clip.antiAlias,
    this.backdropEnabled = true,
    this.intensity = 1.0,
    this.grouped = false,
    this.backdropKey,
    this.tintOverlay,
    this.showShadow = true,
    this.showSpecularRim = true,
    this.padding,
  });

  /// 预热共享 GLSL 片段着色器缓存（非 Impeller 环境为空操作），避免首次长按或展开时异步就绪。
  static void prewarmShader() => _LiquidGlassShaderCache.ensureLoaded();

  /// 解析当前上下文与档位对应的运行期渲染模式。
  static LiquidGlassRenderMode resolveModeOf(
    BuildContext context, {
    LiquidGlassVariant variant = LiquidGlassVariant.capsule,
  }) {
    final capability = LiquidGlassCapabilityScope.maybeOf(context);
    final highContrast = (capability?.highContrastOverride ?? false) ||
        MediaQuery.highContrastOf(context);
    final reduceTransparency = capability?.reduceTransparency ?? false;
    final supportsShaderFilter = capability?.supportsShaderFilter ??
        ui.ImageFilter.isShaderFilterSupported;
    final shaderLoaded =
        capability?.shaderReady ?? _LiquidGlassShaderCache.isReady;
    return resolveLiquidGlassRenderMode(
      highContrast: highContrast,
      reduceTransparency: reduceTransparency,
      supportsShaderFilter: supportsShaderFilter,
      shaderLoaded: shaderLoaded,
      variant: variant,
    );
  }

  /// 解析当前上下文与档位对应的完整光学令牌。
  static LiquidGlassTokens resolveTokensOf(
    BuildContext context, {
    LiquidGlassVariant variant = LiquidGlassVariant.capsule,
  }) {
    final mode = resolveModeOf(context, variant: variant);
    final brightness = Theme.of(context).brightness;
    return resolveLiquidGlassTokens(
      variant: variant,
      brightness: brightness,
      mode: mode,
    );
  }

  @override
  State<LiquidGlassSurface> createState() => _LiquidGlassSurfaceState();
}

class _LiquidGlassSurfaceState extends State<LiquidGlassSurface> {
  bool _listeningToCache = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncShaderCacheListener();
  }

  @override
  void didUpdateWidget(covariant LiquidGlassSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.variant != widget.variant) {
      _syncShaderCacheListener();
    }
  }

  void _syncShaderCacheListener() {
    final capability = LiquidGlassCapabilityScope.maybeOf(context);
    final supportsShader = capability?.supportsShaderFilter ??
        ui.ImageFilter.isShaderFilterSupported;
    final needsCacheWatch = supportsShader &&
        capability?.shaderReady == null &&
        widget.variant.usesLensRefraction &&
        !_LiquidGlassShaderCache.isReady;

    if (needsCacheWatch) {
      if (!_listeningToCache) {
        _listeningToCache = true;
        _LiquidGlassShaderCache.readyNotifier.addListener(_onShaderReady);
      }
      _LiquidGlassShaderCache.ensureLoaded();
    } else if (_listeningToCache) {
      _listeningToCache = false;
      _LiquidGlassShaderCache.readyNotifier.removeListener(_onShaderReady);
    }
  }

  void _onShaderReady() {
    if (!mounted) return;
    if (_listeningToCache) {
      _listeningToCache = false;
      _LiquidGlassShaderCache.readyNotifier.removeListener(_onShaderReady);
    }
    setState(() {});
  }

  @override
  void dispose() {
    if (_listeningToCache) {
      _listeningToCache = false;
      _LiquidGlassShaderCache.readyNotifier.removeListener(_onShaderReady);
    }
    super.dispose();
  }

  double _resolveMaxCornerRadius(BorderRadius radius) {
    return math.max(
      math.max(radius.topLeft.x, radius.topRight.x),
      math.max(radius.bottomLeft.x, radius.bottomRight.x),
    );
  }

  List<BoxShadow>? _scaledShadows(List<BoxShadow> shadows, double intensity) {
    if (!widget.showShadow || intensity <= 0.001) return null;
    if (intensity >= 0.999) return shadows;
    return [
      for (final s in shadows)
        BoxShadow(
          color: s.color.withValues(alpha: (s.color.a * intensity).clamp(0.0, 1.0)),
          blurRadius: s.blurRadius,
          spreadRadius: s.spreadRadius,
          offset: s.offset,
          blurStyle: s.blurStyle,
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final capability = LiquidGlassCapabilityScope.maybeOf(context);
    final mode = LiquidGlassSurface.resolveModeOf(
      context,
      variant: widget.variant,
    );
    final brightness = Theme.of(context).brightness;
    final tokens = resolveLiquidGlassTokens(
      variant: widget.variant,
      brightness: brightness,
      mode: mode,
    );
    final intensity = widget.intensity.clamp(0.0, 1.0);
    final shadows = _scaledShadows(tokens.shadows, intensity);

    Widget content = widget.child;
    if (widget.padding != null) {
      content = Padding(padding: widget.padding!, child: content);
    }

    if (mode == LiquidGlassRenderMode.accessibilitySolid) {
      final solidColor = tokens.centerTint.withValues(
        alpha: (tokens.centerTint.a * intensity).clamp(0.0, 1.0),
      );
      final overlay = widget.tintOverlay;
      final solidFill = overlay != null
          ? Color.alphaBlend(
              overlay.withValues(alpha: (overlay.a * intensity).clamp(0.0, 1.0)),
              solidColor,
            )
          : solidColor;
      return Container(
        decoration: BoxDecoration(
          color: solidFill,
          borderRadius: widget.borderRadius,
          boxShadow: shadows,
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: widget.borderRadius,
          border: Border.all(
            color: tokens.borderColor.withValues(
              alpha: (tokens.borderColor.a * intensity).clamp(0.0, 1.0),
            ),
            width: tokens.rimStrokeWidth,
          ),
        ),
        child: ClipRRect(
          borderRadius: widget.borderRadius,
          clipBehavior: widget.clipBehavior,
          child: content,
        ),
      );
    }

    final effectiveBackdropEnabled = widget.backdropEnabled && intensity >= 0.99;
    final paintedGlass = CustomPaint(
      painter: _LiquidGlassFillPainter(
        tokens: tokens,
        borderRadius: widget.borderRadius,
        intensity: intensity,
        tintOverlay: widget.tintOverlay,
      ),
      foregroundPainter: widget.showSpecularRim
          ? _LiquidGlassSpecularRimPainter(
              tokens: tokens,
              borderRadius: widget.borderRadius,
              intensity: intensity,
            )
          : null,
      child: content,
    );

    final supportsShaderFilter = capability?.supportsShaderFilter ??
        ui.ImageFilter.isShaderFilterSupported;
    final useShaderPipeline =
        supportsShaderFilter && widget.variant.usesLensRefraction;

    final Widget filteredChild;
    if (useShaderPipeline) {
      final effectiveKey = widget.backdropKey ??
          (widget.grouped ? BackdropGroup.of(context)?.backdropKey : null);
      filteredChild = _LiquidGlassShaderBackdrop(
        enabled: effectiveBackdropEnabled,
        useShader: mode == LiquidGlassRenderMode.liquidShader,
        tokens: tokens,
        cornerRadius: _resolveMaxCornerRadius(widget.borderRadius),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        backdropKey: effectiveKey,
        program: _LiquidGlassShaderCache.program,
        shaderFilterBuilder: capability?.shaderFilterBuilder,
        child: paintedGlass,
      );
    } else {
      final blurConfig = ImageFilterConfig.blur(
        sigmaX: tokens.blurSigma,
        sigmaY: tokens.blurSigma,
        tileMode: ui.TileMode.clamp,
        bounded: true,
      );
      final filterConfig = (tokens.saturation - 1.0).abs() > 0.01
          ? ImageFilterConfig.compose(
              outer: ImageFilterConfig(
                ui.ColorFilter.matrix(
                  liquidGlassSaturationMatrix(tokens.saturation),
                ),
              ),
              inner: blurConfig,
            )
          : blurConfig;
      filteredChild = widget.grouped && widget.backdropKey == null
          ? BackdropFilter.grouped(
              filterConfig: filterConfig,
              enabled: effectiveBackdropEnabled,
              child: paintedGlass,
            )
          : BackdropFilter(
              filterConfig: filterConfig,
              backdropGroupKey: widget.backdropKey,
              enabled: effectiveBackdropEnabled,
              child: paintedGlass,
            );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        boxShadow: shadows,
      ),
      child: ClipRRect(
        borderRadius: widget.borderRadius,
        clipBehavior: widget.clipBehavior,
        child: filteredChild,
      ),
    );
  }
}

class _LiquidGlassShaderBackdrop extends SingleChildRenderObjectWidget {
  final bool enabled;
  final bool useShader;
  final LiquidGlassTokens tokens;
  final double cornerRadius;
  final double devicePixelRatio;
  final BackdropKey? backdropKey;
  final ui.FragmentProgram? program;
  final LiquidGlassShaderFilterBuilder? shaderFilterBuilder;

  const _LiquidGlassShaderBackdrop({
    required this.enabled,
    required this.useShader,
    required this.tokens,
    required this.cornerRadius,
    required this.devicePixelRatio,
    required this.backdropKey,
    required this.program,
    required this.shaderFilterBuilder,
    super.child,
  });

  @override
  _RenderLiquidGlassShaderBackdrop createRenderObject(BuildContext context) {
    return _RenderLiquidGlassShaderBackdrop(
      enabled: enabled,
      useShader: useShader,
      tokens: tokens,
      cornerRadius: cornerRadius,
      devicePixelRatio: devicePixelRatio,
      backdropKey: backdropKey,
      program: program,
      shaderFilterBuilder: shaderFilterBuilder,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderLiquidGlassShaderBackdrop renderObject,
  ) {
    renderObject
      ..enabled = enabled
      ..useShader = useShader
      ..tokens = tokens
      ..cornerRadius = cornerRadius
      ..devicePixelRatio = devicePixelRatio
      ..backdropKey = backdropKey
      ..program = program
      ..shaderFilterBuilder = shaderFilterBuilder;
  }
}

class _RenderLiquidGlassShaderBackdrop extends RenderProxyBox {
  bool _enabled;
  bool _useShader;
  LiquidGlassTokens _tokens;
  double _cornerRadius;
  double _devicePixelRatio;
  BackdropKey? _backdropKey;
  ui.FragmentProgram? _program;
  LiquidGlassShaderFilterBuilder? _shaderFilterBuilder;

  ui.FragmentShader? _fragmentShader;
  ui.ImageFilter? _cachedFilter;
  LiquidGlassShaderFrame? _lastFrame;
  bool _cachedWasShader = false;

  _RenderLiquidGlassShaderBackdrop({
    required bool enabled,
    required bool useShader,
    required LiquidGlassTokens tokens,
    required double cornerRadius,
    required double devicePixelRatio,
    required BackdropKey? backdropKey,
    required ui.FragmentProgram? program,
    required LiquidGlassShaderFilterBuilder? shaderFilterBuilder,
  })  : _enabled = enabled,
        _useShader = useShader,
        _tokens = tokens,
        _cornerRadius = cornerRadius,
        _devicePixelRatio = devicePixelRatio,
        _backdropKey = backdropKey,
        _program = program,
        _shaderFilterBuilder = shaderFilterBuilder;

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    markNeedsPaint();
  }

  set useShader(bool value) {
    if (_useShader == value) return;
    _useShader = value;
    _invalidateFilter();
    markNeedsPaint();
  }

  set tokens(LiquidGlassTokens value) {
    if (_tokens == value) return;
    _tokens = value;
    _invalidateFilter();
    markNeedsPaint();
  }

  set cornerRadius(double value) {
    if (_cornerRadius == value) return;
    _cornerRadius = value;
    _invalidateFilter();
    markNeedsPaint();
  }

  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    _invalidateFilter();
    markNeedsPaint();
  }

  set backdropKey(BackdropKey? value) {
    if (_backdropKey == value) return;
    _backdropKey = value;
    markNeedsPaint();
  }

  set program(ui.FragmentProgram? value) {
    if (identical(_program, value)) return;
    _program = value;
    _disposeShader();
    _invalidateFilter();
    markNeedsPaint();
  }

  set shaderFilterBuilder(LiquidGlassShaderFilterBuilder? value) {
    if (_shaderFilterBuilder == value) return;
    _shaderFilterBuilder = value;
    if (value != null) {
      _disposeShader();
    }
    _invalidateFilter();
    markNeedsPaint();
  }

  void _disposeShader() {
    _fragmentShader?.dispose();
    _fragmentShader = null;
  }

  void _invalidateFilter() {
    _cachedFilter = null;
    _lastFrame = null;
  }

  @override
  BackdropFilterLayer? get layer => super.layer as BackdropFilterLayer?;

  @override
  bool get alwaysNeedsCompositing => child != null;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_enabled || child == null || size.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }

    final globalLogical =
        MatrixUtils.transformRect(getTransformTo(null), Offset.zero & size);
    if (globalLogical.isEmpty) {
      layer = null;
      super.paint(context, offset);
      return;
    }

    final dpr = _devicePixelRatio;
    final geoScale = math
        .min(globalLogical.width / size.width, globalLogical.height / size.height)
        .clamp(0.05, 4.0);
    final physicalRect = Rect.fromLTWH(
      globalLogical.left * dpr,
      globalLogical.top * dpr,
      globalLogical.width * dpr,
      globalLogical.height * dpr,
    );
    final maxPhysRadius =
        math.min(physicalRect.width, physicalRect.height) * 0.5;
    final physicalRadius =
        math.min(_cornerRadius * geoScale * dpr, maxPhysRadius);
    final frame = LiquidGlassShaderFrame(
      globalPhysicalRect: physicalRect,
      physicalRadius: physicalRadius,
      physicalBevel: _tokens.bevelWidth * geoScale * dpr,
      physicalLensScale: _tokens.lensScale * geoScale * dpr,
      physicalBlurPx: _tokens.blurSigma * dpr,
      saturation: _tokens.saturation,
      physicalDispersion: _tokens.dispersion * geoScale * dpr,
      variant: _tokens.variant,
      brightness: _tokens.brightness,
    );

    final filter = _resolveFilter(frame);
    assert(needsCompositing);
    layer ??= BackdropFilterLayer();
    layer!
      ..filter = filter
      ..blendMode = BlendMode.srcOver
      ..backdropKey = _backdropKey;
    context.pushLayer(layer!, super.paint, offset);
    assert(() {
      layer!.debugCreator = debugCreator;
      return true;
    }());
  }

  ui.ImageFilter _buildFrostedFallbackFilter() {
    final blur = ui.ImageFilter.blur(
      sigmaX: _tokens.blurSigma,
      sigmaY: _tokens.blurSigma,
      tileMode: ui.TileMode.clamp,
    );
    if ((_tokens.saturation - 1.0).abs() > 0.01) {
      return ui.ImageFilter.compose(
        outer: ui.ColorFilter.matrix(
          liquidGlassSaturationMatrix(_tokens.saturation),
        ),
        inner: blur,
      );
    }
    return blur;
  }

  ui.ImageFilter _resolveFilter(LiquidGlassShaderFrame frame) {
    if (_cachedFilter != null &&
        _cachedWasShader == _useShader &&
        (!_useShader || _lastFrame == frame)) {
      return _cachedFilter!;
    }
    if (!_useShader) {
      _cachedFilter = _buildFrostedFallbackFilter();
      _cachedWasShader = false;
      _lastFrame = null;
      return _cachedFilter!;
    }
    if (_shaderFilterBuilder != null) {
      _cachedFilter = _shaderFilterBuilder!(frame);
      _cachedWasShader = true;
      _lastFrame = frame;
      return _cachedFilter!;
    }
    final program = _program;
    if (program != null && ui.ImageFilter.isShaderFilterSupported) {
      // 复用单一长生命周期 FragmentShader：避免每帧重复分配，同时避免提前 dispose 导致
      // 待合成的 _FragmentShaderImageFilter 在 addToScene 时触发 native FML_CHECK。
      final shader = _fragmentShader ??= program.fragmentShader();
      shader
        ..setFloat(2, frame.globalPhysicalRect.left)
        ..setFloat(3, frame.globalPhysicalRect.top)
        ..setFloat(4, frame.globalPhysicalRect.width)
        ..setFloat(5, frame.globalPhysicalRect.height)
        ..setFloat(6, frame.physicalRadius)
        ..setFloat(7, frame.physicalBevel)
        ..setFloat(8, frame.physicalLensScale)
        ..setFloat(9, frame.physicalBlurPx)
        ..setFloat(10, frame.saturation)
        ..setFloat(11, frame.physicalDispersion);
      _cachedFilter = ui.ImageFilter.shader(
        shader,
        filterQuality: ui.FilterQuality.low,
      );
      _cachedWasShader = true;
      _lastFrame = frame;
      return _cachedFilter!;
    }
    _cachedFilter = _buildFrostedFallbackFilter();
    _cachedWasShader = false;
    _lastFrame = frame;
    return _cachedFilter!;
  }

  @override
  void dispose() {
    layer = null;
    _disposeShader();
    _cachedFilter = null;
    _lastFrame = null;
    super.dispose();
  }
}

class _LiquidGlassFillPainter extends CustomPainter {
  final LiquidGlassTokens tokens;
  final BorderRadius borderRadius;
  final double intensity;
  final Color? tintOverlay;

  const _LiquidGlassFillPainter({
    required this.tokens,
    required this.borderRadius,
    required this.intensity,
    required this.tintOverlay,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || intensity <= 0.001) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect);

    // 1. 中心向边缘柔和过渡的自适应半透底色（对齐原型 radial-gradient 配方）。
    final centerColor = tokens.centerTint.withValues(
      alpha: (tokens.centerTint.a * intensity).clamp(0.0, 1.0),
    );
    final edgeColor = tokens.edgeTint.withValues(
      alpha: (tokens.edgeTint.a * intensity).clamp(0.0, 1.0),
    );
    final radialPaint = Paint()
      ..shader = RadialGradient(
        center: Alignment.center,
        radius: 0.95,
        colors: [centerColor, edgeColor],
      ).createShader(rect);
    canvas.drawRRect(rrect, radialPaint);

    // 2. 顶部受光漫反射薄膜（仅在镜面强度 > 0 时绘制）。
    final spec = (tokens.specularIntensity * intensity).clamp(0.0, 1.2);
    if (spec > 0.01) {
      final isDark = tokens.isDark;
      final washColors = isDark
          ? [
              Colors.white.withValues(alpha: (0.16 * spec).clamp(0.0, 1.0)),
              Colors.white.withValues(alpha: (0.02 * spec).clamp(0.0, 1.0)),
              Colors.transparent,
              const Color(0xFF8AAEFF)
                  .withValues(alpha: (0.10 * spec).clamp(0.0, 1.0)),
            ]
          : [
              Colors.white.withValues(alpha: (0.42 * spec).clamp(0.0, 1.0)),
              Colors.white.withValues(alpha: (0.08 * spec).clamp(0.0, 1.0)),
              Colors.transparent,
              Colors.white.withValues(alpha: (0.16 * spec).clamp(0.0, 1.0)),
            ];
      final washPaint = Paint()
        ..shader = LinearGradient(
          begin: const Alignment(-0.08, -1.0),
          end: const Alignment(0.08, 1.0),
          stops: const [0.0, 0.36, 0.64, 1.0],
          colors: washColors,
        ).createShader(rect);
      canvas.drawRRect(rrect, washPaint);
    }

    // 3. 可选交互微着色叠加层（扫选高亮 / 危险项提示等）。
    final overlay = tintOverlay;
    if (overlay != null && overlay.a > 0.001) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = overlay.withValues(
            alpha: (overlay.a * intensity).clamp(0.0, 1.0),
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_LiquidGlassFillPainter oldDelegate) {
    return tokens != oldDelegate.tokens ||
        borderRadius != oldDelegate.borderRadius ||
        intensity != oldDelegate.intensity ||
        tintOverlay != oldDelegate.tintOverlay;
  }
}

class _LiquidGlassSpecularRimPainter extends CustomPainter {
  final LiquidGlassTokens tokens;
  final BorderRadius borderRadius;
  final double intensity;

  const _LiquidGlassSpecularRimPainter({
    required this.tokens,
    required this.borderRadius,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || intensity <= 0.001) return;
    final spec = (tokens.specularIntensity * intensity).clamp(0.0, 1.2);
    if (spec <= 0.01) return;

    final rect = Offset.zero & size;
    final isDark = tokens.isDark;
    final strokeWidth = tokens.rimStrokeWidth;
    final outerRRect = borderRadius.toRRect(rect).deflate(strokeWidth * 0.5);

    // 1. 双弧方向性镜面高光倒角环（模拟 135° 光源的对角强高光弧 + 冷蓝散射弧）。
    final rimColors = isDark
        ? [
            Colors.white.withValues(alpha: (0.64 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.08 * spec).clamp(0.0, 1.0)),
            const Color(0xFF8AAEFF)
                .withValues(alpha: (0.38 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.44 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.06 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.64 * spec).clamp(0.0, 1.0)),
          ]
        : [
            Colors.white.withValues(alpha: (0.96 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.22 * spec).clamp(0.0, 1.0)),
            const Color(0xFFAFD2FF)
                .withValues(alpha: (0.42 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.90 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.16 * spec).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: (0.96 * spec).clamp(0.0, 1.0)),
          ];

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..shader = SweepGradient(
        center: Alignment.center,
        stops: const [0.0, 0.18, 0.35, 0.55, 0.76, 1.0],
        colors: rimColors,
        // 对齐原型 135° 主入射角（左上角与右下角形成双弧高光）。
        transform: const GradientRotation(-math.pi * 0.75),
      ).createShader(rect);
    canvas.drawRRect(outerRRect, rimPaint);

    // 2. 极细内沿微高光（强化顶部受光厚度与底部柔反光）。
    final innerRRect = borderRadius.toRRect(rect).deflate(strokeWidth + 0.5);
    final innerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.75
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.45, 1.0],
        colors: isDark
            ? [
                Colors.white.withValues(alpha: (0.28 * spec).clamp(0.0, 1.0)),
                Colors.transparent,
                const Color(0xFF8AAEFF)
                    .withValues(alpha: (0.16 * spec).clamp(0.0, 1.0)),
              ]
            : [
                Colors.white.withValues(alpha: (0.68 * spec).clamp(0.0, 1.0)),
                Colors.transparent,
                Colors.white.withValues(alpha: (0.26 * spec).clamp(0.0, 1.0)),
              ],
      ).createShader(rect);
    canvas.drawRRect(innerRRect, innerPaint);
  }

  @override
  bool shouldRepaint(_LiquidGlassSpecularRimPainter oldDelegate) {
    return tokens != oldDelegate.tokens ||
        borderRadius != oldDelegate.borderRadius ||
        intensity != oldDelegate.intensity;
  }
}
