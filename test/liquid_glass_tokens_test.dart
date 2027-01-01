import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/theme/liquid_glass_tokens.dart';

void main() {
  group('resolveLiquidGlassRenderMode', () {
    test('高对比度或减弱透明度始终优先降级为 accessibilitySolid', () {
      for (final variant in LiquidGlassVariant.values) {
        expect(
          resolveLiquidGlassRenderMode(
            highContrast: true,
            reduceTransparency: false,
            supportsShaderFilter: true,
            shaderLoaded: true,
            variant: variant,
          ),
          LiquidGlassRenderMode.accessibilitySolid,
        );
        expect(
          resolveLiquidGlassRenderMode(
            highContrast: false,
            reduceTransparency: true,
            supportsShaderFilter: true,
            shaderLoaded: true,
            variant: variant,
          ),
          LiquidGlassRenderMode.accessibilitySolid,
        );
        expect(
          resolveLiquidGlassRenderMode(
            highContrast: true,
            reduceTransparency: true,
            supportsShaderFilter: false,
            shaderLoaded: false,
            variant: variant,
          ),
          LiquidGlassRenderMode.accessibilitySolid,
        );
      }
    });

    test('支持着色器滤镜且着色器已加载时，capsule 与 regularRuler 解析为 liquidShader', () {
      expect(
        resolveLiquidGlassRenderMode(
          highContrast: false,
          supportsShaderFilter: true,
          shaderLoaded: true,
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.liquidShader,
      );
      expect(
        resolveLiquidGlassRenderMode(
          highContrast: false,
          supportsShaderFilter: true,
          shaderLoaded: true,
          variant: LiquidGlassVariant.regularRuler,
        ),
        LiquidGlassRenderMode.liquidShader,
      );
    });

    test('thickDetail 不对密集正文做边缘透镜折射，即使支持着色器也走 frostedFallback', () {
      expect(LiquidGlassVariant.thickDetail.usesLensRefraction, isFalse);
      expect(LiquidGlassVariant.capsule.usesLensRefraction, isTrue);
      expect(LiquidGlassVariant.regularRuler.usesLensRefraction, isTrue);
      expect(
        resolveLiquidGlassRenderMode(
          highContrast: false,
          supportsShaderFilter: true,
          shaderLoaded: true,
          variant: LiquidGlassVariant.thickDetail,
        ),
        LiquidGlassRenderMode.frostedFallback,
      );
    });

    test('非 Impeller 或着色器尚未加载时平滑降级为 frostedFallback', () {
      expect(
        resolveLiquidGlassRenderMode(
          highContrast: false,
          supportsShaderFilter: false,
          shaderLoaded: true,
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.frostedFallback,
      );
      expect(
        resolveLiquidGlassRenderMode(
          highContrast: false,
          supportsShaderFilter: true,
          shaderLoaded: false,
          variant: LiquidGlassVariant.capsule,
        ),
        LiquidGlassRenderMode.frostedFallback,
      );
      expect(
        resolveLiquidGlassRenderMode(
          highContrast: false,
          supportsShaderFilter: false,
          shaderLoaded: false,
          variant: LiquidGlassVariant.regularRuler,
        ),
        LiquidGlassRenderMode.frostedFallback,
      );
    });
  });

  group('resolveLiquidGlassTokens', () {
    test('capsule 液态折射档对齐规格 #19 浅深主题光学基准', () {
      final light = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.capsule,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.liquidShader,
      );
      expect(light.blurSigma, inInclusiveRange(1.5, 2.0));
      expect(light.saturation, closeTo(1.70, 0.01));
      expect(light.baseAlpha, closeTo(0.42, 0.04));
      expect(light.lensScale, inInclusiveRange(16.0, 22.0));
      expect(light.bevelWidth, greaterThan(0.0));
      expect(light.specularIntensity, closeTo(1.0, 0.01));

      final dark = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.capsule,
        brightness: Brightness.dark,
        mode: LiquidGlassRenderMode.liquidShader,
      );
      expect(dark.blurSigma, inInclusiveRange(1.5, 2.0));
      expect(dark.saturation, closeTo(1.70, 0.01));
      expect(dark.baseAlpha, closeTo(0.34, 0.04));
      expect(dark.lensScale, inInclusiveRange(16.0, 22.0));
      expect(dark.specularIntensity, closeTo(0.88, 0.02));
    });

    test('regularRuler 在浅深主题下提供更高护眼衬底不透明度并保留边缘折射', () {
      final light = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.regularRuler,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.liquidShader,
      );
      final dark = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.regularRuler,
        brightness: Brightness.dark,
        mode: LiquidGlassRenderMode.liquidShader,
      );

      expect(light.baseAlpha, closeTo(0.68, 0.04));
      expect(dark.baseAlpha, closeTo(0.72, 0.04));
      expect(light.lensScale, greaterThan(0.0));
      expect(dark.lensScale, greaterThan(0.0));
      expect(light.specularIntensity, greaterThan(0.8));
      expect(dark.specularIntensity, greaterThan(0.7));
    });

    test('thickDetail 采用高可读厚磨砂玻璃（82%-88%、sigma ~12、零折射畸变）', () {
      final light = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.thickDetail,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.frostedFallback,
      );
      final dark = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.thickDetail,
        brightness: Brightness.dark,
        mode: LiquidGlassRenderMode.frostedFallback,
      );

      expect(light.baseAlpha, inInclusiveRange(0.82, 0.88));
      expect(dark.baseAlpha, inInclusiveRange(0.82, 0.88));
      expect(light.blurSigma, closeTo(12.0, 1.0));
      expect(dark.blurSigma, closeTo(12.0, 1.0));
      expect(light.lensScale, 0.0);
      expect(dark.lensScale, 0.0);
      expect(light.specularIntensity, greaterThan(0.0));
      expect(dark.specularIntensity, greaterThan(0.0));
    });

    test('frostedFallback 禁用透镜位移但保留模糊、提饱和与镜面高光', () {
      final light = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.capsule,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.frostedFallback,
      );
      final dark = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.capsule,
        brightness: Brightness.dark,
        mode: LiquidGlassRenderMode.frostedFallback,
      );

      expect(light.lensScale, 0.0);
      expect(dark.lensScale, 0.0);
      expect(light.blurSigma, greaterThanOrEqualTo(8.0));
      expect(dark.blurSigma, greaterThanOrEqualTo(8.0));
      expect(light.saturation, greaterThan(1.0));
      expect(dark.saturation, greaterThan(1.0));
      expect(light.specularIntensity, greaterThan(0.0));
    });

    test('accessibilitySolid 返回不透明表面、零模糊、零折射与清晰边框', () {
      for (final variant in LiquidGlassVariant.values) {
        for (final brightness in Brightness.values) {
          final tokens = resolveLiquidGlassTokens(
            variant: variant,
            brightness: brightness,
            mode: LiquidGlassRenderMode.accessibilitySolid,
          );
          expect(tokens.blurSigma, 0.0);
          expect(tokens.lensScale, 0.0);
          expect(tokens.saturation, 1.0);
          expect(tokens.baseAlpha, 1.0);
          expect(tokens.specularIntensity, 0.0);
          expect(tokens.centerTint.a, closeTo(1.0, 0.001));
          expect(tokens.borderColor.a, greaterThan(0.5));
        }
      }
    });
  });

  group('liquidGlassSaturationMatrix', () {
    test('saturation=1.0 时为单位矩阵，且任意饱和度保持白/灰阶亮度不变', () {
      final identity = liquidGlassSaturationMatrix(1.0);
      expect(identity.length, 20);
      expect(identity[0], closeTo(1.0, 1e-6));
      expect(identity[6], closeTo(1.0, 1e-6));
      expect(identity[12], closeTo(1.0, 1e-6));
      expect(identity[18], closeTo(1.0, 1e-6));
      expect(identity[1], closeTo(0.0, 1e-6));
      expect(identity[5], closeTo(0.0, 1e-6));

      final boosted = liquidGlassSaturationMatrix(1.70);
      // 每一 RGB 行的系数之和应为 1.0，保证中性灰/纯白不偏色。
      expect(boosted[0] + boosted[1] + boosted[2], closeTo(1.0, 1e-6));
      expect(boosted[5] + boosted[6] + boosted[7], closeTo(1.0, 1e-6));
      expect(boosted[10] + boosted[11] + boosted[12], closeTo(1.0, 1e-6));
    });
  });

  group('LiquidGlassTokens 值相等与共用辅助', () {
    test('LiquidGlassTokens.== 与 hashCode 纳入 shadows 字段', () {
      final base = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.capsule,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.liquidShader,
      );
      final sameShadows = LiquidGlassTokens(
        variant: base.variant,
        brightness: base.brightness,
        mode: base.mode,
        blurSigma: base.blurSigma,
        saturation: base.saturation,
        baseAlpha: base.baseAlpha,
        lensScale: base.lensScale,
        bevelWidth: base.bevelWidth,
        dispersion: base.dispersion,
        specularIntensity: base.specularIntensity,
        rimStrokeWidth: base.rimStrokeWidth,
        centerTint: base.centerTint,
        edgeTint: base.edgeTint,
        borderColor: base.borderColor,
        morphAnchorColor: base.morphAnchorColor,
        shadows: List<BoxShadow>.from(base.shadows),
      );
      final diffShadows = LiquidGlassTokens(
        variant: base.variant,
        brightness: base.brightness,
        mode: base.mode,
        blurSigma: base.blurSigma,
        saturation: base.saturation,
        baseAlpha: base.baseAlpha,
        lensScale: base.lensScale,
        bevelWidth: base.bevelWidth,
        dispersion: base.dispersion,
        specularIntensity: base.specularIntensity,
        rimStrokeWidth: base.rimStrokeWidth,
        centerTint: base.centerTint,
        edgeTint: base.edgeTint,
        borderColor: base.borderColor,
        morphAnchorColor: base.morphAnchorColor,
        shadows: const [
          BoxShadow(color: Color(0x44000000), blurRadius: 8),
        ],
      );

      expect(sameShadows, equals(base));
      expect(sameShadows.hashCode, equals(base.hashCode));
      expect(diffShadows, isNot(equals(base)));
    });

    test('resolveMorphBackground 在玻璃档混色、在无障碍实色档返回 morphAnchorColor', () {
      const backdrop = Color(0xFFF6F7FB);
      final glass = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.thickDetail,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.frostedFallback,
      );
      expect(
        glass.resolveMorphBackground(backdrop),
        Color.alphaBlend(glass.centerTint, backdrop),
      );

      final solid = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.thickDetail,
        brightness: Brightness.light,
        mode: LiquidGlassRenderMode.accessibilitySolid,
      );
      expect(solid.resolveMorphBackground(backdrop), solid.morphAnchorColor);
    });

    test('liquidGlassForegroundShadows 在玻璃态按明暗生成阴影，实色或 0 透明返回 null', () {
      expect(
        liquidGlassForegroundShadows(
          brightness: Brightness.light,
          isGlass: false,
        ),
        isNull,
      );
      expect(
        liquidGlassForegroundShadows(
          brightness: Brightness.dark,
          isGlass: true,
          alphaScale: 0.0,
        ),
        isNull,
      );
      final light = liquidGlassForegroundShadows(
        brightness: Brightness.light,
        isGlass: true,
        blurRadius: 4.0,
      )!;
      final dark = liquidGlassForegroundShadows(
        brightness: Brightness.dark,
        isGlass: true,
        blurRadius: 4.0,
      )!;
      expect(light.single.blurRadius, 4.0);
      expect(dark.single.blurRadius, 4.0);
      expect(light.single.color.r, greaterThan(0.9));
      expect(dark.single.color.r, lessThan(0.1));
    });
  });
}
