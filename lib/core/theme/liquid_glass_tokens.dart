import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/theme/app_theme.dart';

/// 课表主页五类悬浮面的液态玻璃光学档位。
///
/// 按信息密度分级（规格 #19）：
/// - [capsule]：底部双段胶囊、右上搜索/设置胶囊、标题与卡片胶囊菜单（低模糊高通透 + 边缘透镜折射）；
/// - [regularRuler]：周标尺与悬浮气泡（`.regular` 护眼衬底 + 边缘曲率折射，保证多列彩块上 18 周刻度清晰）；
/// - [thickDetail]：课程详情卡片正文（高可读厚磨砂玻璃，禁用边缘透镜位移以免扭曲正文）。
enum LiquidGlassVariant {
  capsule,
  regularRuler,
  thickDetail;

  /// 是否允许在支持着色器滤镜的设备上启用胶囊边缘透镜折射。
  bool get usesLensRefraction => this != LiquidGlassVariant.thickDetail;
}

/// 液态玻璃运行期三级渲染模式。
enum LiquidGlassRenderMode {
  /// 高对比度 / 减弱透明度无障碍实色档（零实时模糊、不透明底面 + 清晰边框）。
  accessibilitySolid,

  /// Impeller 自定义 GLSL 片段着色器档（Capsule SDF 边缘折射 + 柔焦 + 提饱和）。
  liquidShader,

  /// 标准高斯磨砂降级档（非 Impeller、着色器未加载或 [LiquidGlassVariant.thickDetail]）。
  frostedFallback,
}

/// 解析当前环境与无障碍配置下的三级渲染模式。
///
/// 优先级：`highContrast || reduceTransparency` → [LiquidGlassRenderMode.accessibilitySolid]；
/// 否则当 `supportsShaderFilter && shaderLoaded && variant.usesLensRefraction` 时走
/// [LiquidGlassRenderMode.liquidShader]；其余场景平滑回退为 [LiquidGlassRenderMode.frostedFallback]。
LiquidGlassRenderMode resolveLiquidGlassRenderMode({
  required bool highContrast,
  bool reduceTransparency = false,
  required bool supportsShaderFilter,
  required bool shaderLoaded,
  LiquidGlassVariant variant = LiquidGlassVariant.capsule,
}) {
  if (highContrast || reduceTransparency) {
    return LiquidGlassRenderMode.accessibilitySolid;
  }
  if (supportsShaderFilter && shaderLoaded && variant.usesLensRefraction) {
    return LiquidGlassRenderMode.liquidShader;
  }
  return LiquidGlassRenderMode.frostedFallback;
}

/// 单个液态玻璃表面在特定 [variant]、[brightness] 与 [mode] 下解析出的不可变光学令牌。
@immutable
class LiquidGlassTokens {
  final LiquidGlassVariant variant;
  final Brightness brightness;
  final LiquidGlassRenderMode mode;
  final double blurSigma;
  final double saturation;
  final double baseAlpha;
  final double lensScale;
  final double bevelWidth;
  final double dispersion;
  final double specularIntensity;
  final double rimStrokeWidth;
  final Color centerTint;
  final Color edgeTint;
  final Color borderColor;
  final Color morphAnchorColor;
  final List<BoxShadow> shadows;

  const LiquidGlassTokens({
    required this.variant,
    required this.brightness,
    required this.mode,
    required this.blurSigma,
    required this.saturation,
    required this.baseAlpha,
    required this.lensScale,
    required this.bevelWidth,
    required this.dispersion,
    required this.specularIntensity,
    required this.rimStrokeWidth,
    required this.centerTint,
    required this.edgeTint,
    required this.borderColor,
    required this.morphAnchorColor,
    required this.shadows,
  });

  bool get isDark => brightness == Brightness.dark;

  /// 计算页面生长转场起点的不透明锚点底色：
  /// 无障碍实色档返回 [morphAnchorColor]，玻璃档把 [centerTint] 混合到 [opaqueBackdrop] 上。
  Color resolveMorphBackground(Color opaqueBackdrop) {
    if (mode == LiquidGlassRenderMode.accessibilitySolid) {
      return morphAnchorColor;
    }
    return Color.alphaBlend(centerTint, opaqueBackdrop);
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is LiquidGlassTokens &&
        other.variant == variant &&
        other.brightness == brightness &&
        other.mode == mode &&
        other.blurSigma == blurSigma &&
        other.saturation == saturation &&
        other.baseAlpha == baseAlpha &&
        other.lensScale == lensScale &&
        other.bevelWidth == bevelWidth &&
        other.dispersion == dispersion &&
        other.specularIntensity == specularIntensity &&
        other.rimStrokeWidth == rimStrokeWidth &&
        other.centerTint == centerTint &&
        other.edgeTint == edgeTint &&
        other.borderColor == borderColor &&
        other.morphAnchorColor == morphAnchorColor &&
        listEquals(other.shadows, shadows);
  }

  @override
  int get hashCode => Object.hash(
        variant,
        brightness,
        mode,
        blurSigma,
        saturation,
        baseAlpha,
        lensScale,
        bevelWidth,
        dispersion,
        specularIntensity,
        rimStrokeWidth,
        centerTint,
        edgeTint,
        borderColor,
        morphAnchorColor,
        Object.hashAll(shadows),
      );
}

const List<BoxShadow> _lightGlassShadows = [
  BoxShadow(
    color: Color(0x260F172A),
    blurRadius: 30,
    offset: Offset(0, 12),
  ),
  BoxShadow(
    color: Color(0x140F172A),
    blurRadius: 8,
    offset: Offset(0, 3),
  ),
];

const List<BoxShadow> _darkGlassShadows = [
  BoxShadow(
    color: Color(0x8A000000),
    blurRadius: 34,
    offset: Offset(0, 14),
  ),
  BoxShadow(
    color: Color(0x4D000000),
    blurRadius: 10,
    offset: Offset(0, 4),
  ),
];

const List<BoxShadow> _lightSolidShadows = [
  BoxShadow(
    color: Color(0x1A0F172A),
    blurRadius: 20,
    offset: Offset(0, 6),
  ),
];

const List<BoxShadow> _darkSolidShadows = [
  BoxShadow(
    color: Color(0x5C000000),
    blurRadius: 22,
    offset: Offset(0, 8),
  ),
];

double _selectByModeAndTheme({
  required bool isShader,
  required bool isDark,
  required double shaderLight,
  required double shaderDark,
  required double frostedLight,
  required double frostedDark,
}) {
  if (isShader) return isDark ? shaderDark : shaderLight;
  return isDark ? frostedDark : frostedLight;
}

/// 按表面档位、明暗主题与运行期渲染模式解析完整光学令牌。
LiquidGlassTokens resolveLiquidGlassTokens({
  required LiquidGlassVariant variant,
  required Brightness brightness,
  required LiquidGlassRenderMode mode,
}) {
  final isDark = brightness == Brightness.dark;
  final solidSurface = isDark ? AppColors.surfaceDark : AppColors.surfaceLight;

  if (mode == LiquidGlassRenderMode.accessibilitySolid) {
    return LiquidGlassTokens(
      variant: variant,
      brightness: brightness,
      mode: mode,
      blurSigma: 0.0,
      saturation: 1.0,
      baseAlpha: 1.0,
      lensScale: 0.0,
      bevelWidth: 0.0,
      dispersion: 0.0,
      specularIntensity: 0.0,
      rimStrokeWidth: 1.25,
      centerTint: solidSurface,
      edgeTint: solidSurface,
      borderColor: isDark ? AppColors.outlineDark : AppColors.outlineLight,
      morphAnchorColor: solidSurface,
      shadows: isDark ? _darkSolidShadows : _lightSolidShadows,
    );
  }

  final isShader = mode == LiquidGlassRenderMode.liquidShader &&
      variant.usesLensRefraction;
  final shadows = isDark ? _darkGlassShadows : _lightGlassShadows;
  final refractingSpecular = _selectByModeAndTheme(
    isShader: isShader,
    isDark: isDark,
    shaderLight: 1.0,
    shaderDark: 0.88,
    frostedLight: 0.90,
    frostedDark: 0.72,
  );
  final refractingRimWidth = _selectByModeAndTheme(
    isShader: isShader,
    isDark: isDark,
    shaderLight: 1.5,
    shaderDark: 1.4,
    frostedLight: 1.25,
    frostedDark: 1.25,
  );

  switch (variant) {
    case LiquidGlassVariant.capsule:
      final baseAlpha = _selectByModeAndTheme(
        isShader: isShader,
        isDark: isDark,
        shaderLight: 0.42,
        shaderDark: 0.34,
        frostedLight: 0.62,
        frostedDark: 0.56,
      );
      final borderAlpha = _selectByModeAndTheme(
        isShader: isShader,
        isDark: isDark,
        shaderLight: 0.76,
        shaderDark: 0.28,
        frostedLight: 0.58,
        frostedDark: 0.16,
      );
      final centerBase =
          isDark ? const Color(0xFF223048) : const Color(0xFFFFFFFF);
      final edgeBase =
          isDark ? const Color(0xFF101826) : const Color(0xFFF4F8FF);
      return LiquidGlassTokens(
        variant: variant,
        brightness: brightness,
        mode: mode,
        blurSigma: isShader ? 1.8 : 10.0,
        saturation: 1.70,
        baseAlpha: baseAlpha,
        lensScale: isShader ? 18.0 : 0.0,
        bevelWidth: isShader ? 15.0 : 0.0,
        dispersion: isShader ? 0.8 : 0.0,
        specularIntensity: refractingSpecular,
        rimStrokeWidth: refractingRimWidth,
        centerTint: centerBase.withValues(alpha: baseAlpha * 0.84),
        edgeTint: edgeBase.withValues(alpha: baseAlpha * 0.44),
        borderColor: Colors.white.withValues(alpha: borderAlpha),
        morphAnchorColor: solidSurface,
        shadows: shadows,
      );

    case LiquidGlassVariant.regularRuler:
      final baseAlpha = _selectByModeAndTheme(
        isShader: isShader,
        isDark: isDark,
        shaderLight: 0.68,
        shaderDark: 0.72,
        frostedLight: 0.74,
        frostedDark: 0.76,
      );
      final borderAlpha = _selectByModeAndTheme(
        isShader: isShader,
        isDark: isDark,
        shaderLight: 0.72,
        shaderDark: 0.26,
        frostedLight: 0.55,
        frostedDark: 0.16,
      );
      final centerBase =
          isDark ? const Color(0xFF162032) : const Color(0xFFFFFFFF);
      final edgeBase =
          isDark ? const Color(0xFF0E1522) : const Color(0xFFF4F8FF);
      return LiquidGlassTokens(
        variant: variant,
        brightness: brightness,
        mode: mode,
        blurSigma: isShader ? 2.0 : 12.0,
        saturation: 1.70,
        baseAlpha: baseAlpha,
        lensScale: isShader ? 16.0 : 0.0,
        bevelWidth: isShader ? 14.0 : 0.0,
        dispersion: isShader ? 0.6 : 0.0,
        specularIntensity: refractingSpecular,
        rimStrokeWidth: refractingRimWidth,
        centerTint: centerBase.withValues(alpha: baseAlpha),
        edgeTint: edgeBase.withValues(alpha: isDark ? 0.56 : 0.48),
        borderColor: Colors.white.withValues(alpha: borderAlpha),
        morphAnchorColor: solidSurface,
        shadows: shadows,
      );

    case LiquidGlassVariant.thickDetail:
      final baseAlpha = isDark ? 0.83 : 0.85;
      final fillBase =
          isDark ? const Color(0xFF121A28) : const Color(0xFFFCFEFF);
      return LiquidGlassTokens(
        variant: variant,
        brightness: brightness,
        mode: mode,
        blurSigma: 12.0,
        saturation: 1.75,
        baseAlpha: baseAlpha,
        lensScale: 0.0,
        bevelWidth: 0.0,
        dispersion: 0.0,
        specularIntensity: isDark ? 0.78 : 0.95,
        rimStrokeWidth: 1.35,
        centerTint: fillBase.withValues(alpha: baseAlpha),
        edgeTint: fillBase.withValues(alpha: (baseAlpha - 0.04).clamp(0.0, 1.0)),
        borderColor: Colors.white.withValues(alpha: isDark ? 0.18 : 0.64),
        morphAnchorColor: solidSurface,
        shadows: shadows,
      );
  }
}

/// 统一液态玻璃前景文字/图标可读性柔光阴影（无障碍实色档返回 `null`）。
List<Shadow>? liquidGlassForegroundShadows({
  required Brightness brightness,
  required bool isGlass,
  double blurRadius = 6.0,
  double alphaScale = 1.0,
}) {
  if (!isGlass || alphaScale <= 0.001) return null;
  final isDark = brightness == Brightness.dark;
  final alpha = ((isDark ? 0.72 : 0.86) * alphaScale).clamp(0.0, 1.0);
  return [
    Shadow(
      color: (isDark ? Colors.black : Colors.white).withValues(alpha: alpha),
      blurRadius: blurRadius,
      offset: Offset(0, isDark ? 1.0 : 0.5),
    ),
  ];
}

/// 生成基于 Rec.709 亮度保持的 4×5 饱和度矩阵，供磨砂降级档 `ColorFilter.matrix` 使用。
List<double> liquidGlassSaturationMatrix(double saturation) {
  const r = 0.2126;
  const g = 0.7152;
  const b = 0.0722;
  final inv = 1.0 - saturation;
  final sr = inv * r;
  final sg = inv * g;
  final sb = inv * b;
  return <double>[
    sr + saturation, sg, sb, 0, 0,
    sr, sg + saturation, sb, 0, 0,
    sr, sg, sb + saturation, 0, 0,
    0, 0, 0, 1, 0,
  ];
}
