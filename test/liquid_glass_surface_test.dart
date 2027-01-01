import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/widgets/liquid_glass_surface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('liquid_glass.frag 着色器可被 impellerc 编译加载并接受全部槽位 2..11 浮点参数',
      () async {
    final program = await ui.FragmentProgram.fromAsset(kLiquidGlassShaderAsset);
    final shader = program.fragmentShader();
    addTearDown(shader.dispose);

    // 槽位 0..1 由 Impeller 自动填充 u_size，自定义 uniform 从槽位 2 起连续排列。
    shader
      ..setFloat(2, 100.0) // u_rect_x
      ..setFloat(3, 600.0) // u_rect_y
      ..setFloat(4, 576.0) // u_rect_w
      ..setFloat(5, 168.0) // u_rect_h
      ..setFloat(6, 84.0) // u_radius
      ..setFloat(7, 45.0) // u_bevel
      ..setFloat(8, 54.0) // u_lens_scale
      ..setFloat(9, 5.4) // u_blur_px
      ..setFloat(10, 1.70) // u_saturation
      ..setFloat(11, 2.4); // u_dispersion
  });

  testWidgets('默认测试环境（非 Impeller）走 frostedFallback 且零 LayoutBuilder、零残留 Ticker',
      (tester) async {
    LiquidGlassRenderMode? resolved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 192,
              height: 56,
              child: LiquidGlassSurface(
                variant: LiquidGlassVariant.capsule,
                borderRadius: BorderRadius.circular(28),
                child: Builder(
                  builder: (context) {
                    resolved = LiquidGlassSurface.resolveModeOf(
                      context,
                      variant: LiquidGlassVariant.capsule,
                    );
                    return const Center(child: Text('胶囊'));
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(resolved, LiquidGlassRenderMode.frostedFallback);
    final backdrop = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
    expect(backdrop.enabled, isTrue);
    expect(
      find.descendant(
        of: find.byType(LiquidGlassSurface),
        matching: find.byType(LayoutBuilder),
      ),
      findsNothing,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('backdropEnabled 切换保持子 State 存活不销毁，且 intensity < 1 时自动停用实时模糊',
      (tester) async {
    var initCount = 0;
    Widget buildHarness({required bool enabled, double intensity = 1.0}) {
      return MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 192,
              height: 56,
              child: LiquidGlassSurface(
                backdropEnabled: enabled,
                intensity: intensity,
                child: _CountingChild(onInit: () => initCount++),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildHarness(enabled: true));
    expect(initCount, 1);
    expect(
      tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
      isTrue,
    );

    // 切换 backdropEnabled 为 false（例如底栏在周标尺展开时隐藏）必须保留子元素状态！
    await tester.pumpWidget(buildHarness(enabled: false));
    expect(initCount, 1);
    expect(
      tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
      isFalse,
    );

    // intensity < 0.99 时避免局部透明层隔离 BackdropFilter，自动停用实时采样。
    await tester.pumpWidget(buildHarness(enabled: true, intensity: 0.5));
    expect(initCount, 1);
    expect(
      tester.widget<BackdropFilter>(find.byType(BackdropFilter)).enabled,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('grouped=true 在 BackdropGroup 下共享同一 BackdropKey', (tester) async {
    final sharedKey = BackdropKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BackdropGroup(
            backdropKey: sharedKey,
            child: const Column(
              children: [
                SizedBox(
                  width: 120,
                  height: 48,
                  child: LiquidGlassSurface(
                    grouped: true,
                    child: SizedBox.expand(),
                  ),
                ),
                SizedBox(
                  width: 140,
                  height: 48,
                  child: LiquidGlassSurface(
                    grouped: true,
                    child: SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final renderObjects = tester
        .renderObjectList<RenderBackdropFilter>(find.byType(BackdropFilter))
        .toList();
    expect(renderObjects, hasLength(2));
    expect(renderObjects[0].backdropKey, same(sharedKey));
    expect(renderObjects[1].backdropKey, same(sharedKey));
  });

  testWidgets('高对比度或 reduceTransparency 时降级为 accessibilitySolid 且零 BackdropFilter',
      (tester) async {
    for (final viaMediaQuery in [true, false]) {
      LiquidGlassRenderMode? resolved;
      Widget child = Scaffold(
        body: Center(
          child: SizedBox(
            width: 192,
            height: 56,
            child: LiquidGlassSurface(
              child: Builder(
                builder: (context) {
                  resolved = LiquidGlassSurface.resolveModeOf(context);
                  return const Center(child: Text('实色降级'));
                },
              ),
            ),
          ),
        ),
      );

      if (viaMediaQuery) {
        child = MediaQuery(
          data: const MediaQueryData(highContrast: true),
          child: child,
        );
      } else {
        child = LiquidGlassCapabilityScope(
          capability: const LiquidGlassCapability(
            supportsShaderFilter: true,
            shaderReady: true,
            reduceTransparency: true,
          ),
          child: child,
        );
      }

      await tester.pumpWidget(MaterialApp(home: child));
      await tester.pumpAndSettle();

      expect(resolved, LiquidGlassRenderMode.accessibilitySolid);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('liquidShader 路径经能力接缝按实时物理屏幕矩形与变换计算 SDF 参数，thickDetail 自动跳过折射',
      (tester) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(720, 1600);
    addTearDown(tester.view.reset);

    final captured = <LiquidGlassShaderFrame>[];
    LiquidGlassRenderMode? capsuleMode;
    LiquidGlassRenderMode? detailMode;

    await tester.pumpWidget(
      LiquidGlassCapabilityScope(
        capability: LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          shaderFilterBuilder: (frame) {
            captured.add(frame);
            return ui.ImageFilter.blur(
              sigmaX: frame.physicalBlurPx,
              sigmaY: frame.physicalBlurPx,
            );
          },
        ),
        child: MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 84,
                  top: 600,
                  width: 192,
                  height: 56,
                  child: LiquidGlassSurface(
                    variant: LiquidGlassVariant.capsule,
                    borderRadius: BorderRadius.circular(28),
                    child: Builder(
                      builder: (context) {
                        capsuleMode = LiquidGlassSurface.resolveModeOf(
                          context,
                          variant: LiquidGlassVariant.capsule,
                        );
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ),
                Positioned(
                  left: 20,
                  top: 100,
                  width: 320,
                  height: 200,
                  child: LiquidGlassSurface(
                    variant: LiquidGlassVariant.thickDetail,
                    borderRadius: BorderRadius.circular(24),
                    child: Builder(
                      builder: (context) {
                        detailMode = LiquidGlassSurface.resolveModeOf(
                          context,
                          variant: LiquidGlassVariant.thickDetail,
                        );
                        return const SizedBox.expand();
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(capsuleMode, LiquidGlassRenderMode.liquidShader);
    expect(detailMode, LiquidGlassRenderMode.frostedFallback);
    // 只有 capsule 调用着色器回调，thickDetail 走 frostedFallback。
    expect(captured, isNotEmpty);
    final frame = captured.last;
    expect(frame.variant, LiquidGlassVariant.capsule);
    expect(frame.globalPhysicalRect.left, closeTo(168.0, 0.5));
    expect(frame.globalPhysicalRect.top, closeTo(1200.0, 0.5));
    expect(frame.globalPhysicalRect.width, closeTo(384.0, 0.5));
    expect(frame.globalPhysicalRect.height, closeTo(112.0, 0.5));
    expect(frame.physicalRadius, closeTo(56.0, 0.5));
    expect(frame.physicalLensScale, greaterThan(0.0));
    expect(frame.saturation, closeTo(1.70, 0.01));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('liquidShader 在 Transform.scale 动画与 BackdropGroup 下同步缩放物理矩形并绑定共享 BackdropKey',
      (tester) async {
    tester.view.devicePixelRatio = 2.0;
    tester.view.physicalSize = const Size(720, 1600);
    addTearDown(tester.view.reset);

    final sharedKey = BackdropKey();
    final captured = <LiquidGlassShaderFrame>[];

    await tester.pumpWidget(
      LiquidGlassCapabilityScope(
        capability: LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          shaderFilterBuilder: (frame) {
            captured.add(frame);
            return ui.ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5);
          },
        ),
        child: MaterialApp(
          home: Scaffold(
            body: BackdropGroup(
              backdropKey: sharedKey,
              child: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 50, top: 100),
                  child: Transform.scale(
                    scale: 0.5,
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: 200,
                      height: 60,
                      child: LiquidGlassSurface(
                        variant: LiquidGlassVariant.capsule,
                        borderRadius: BorderRadius.circular(30),
                        grouped: true,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(captured, isNotEmpty);
    final frame = captured.last;
    // 逻辑坐标 (50, 100), 缩放 0.5 -> 逻辑尺寸 100×30, 乘 2× DPR -> 物理 (100, 200, 200, 60), 半径 30.
    expect(frame.globalPhysicalRect.left, closeTo(100.0, 0.5));
    expect(frame.globalPhysicalRect.top, closeTo(200.0, 0.5));
    expect(frame.globalPhysicalRect.width, closeTo(200.0, 0.5));
    expect(frame.globalPhysicalRect.height, closeTo(60.0, 0.5));
    expect(frame.physicalRadius, closeTo(30.0, 0.5));

    // 验证层树中 BackdropFilterLayer 挂载了同一 BackdropKey。
    final layers = <BackdropFilterLayer>[];
    void collect(Layer? node) {
      if (node == null) return;
      if (node is BackdropFilterLayer) layers.add(node);
      if (node is ContainerLayer) {
        var child = node.firstChild;
        while (child != null) {
          collect(child);
          child = child.nextSibling;
        }
      }
    }

    collect(tester.binding.renderViews.first.debugLayer);
    expect(layers, hasLength(1));
    expect(layers.single.backdropKey, same(sharedKey));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Impeller 冷启动着色器异步就绪（shaderReady false -> true）保持子 State 不重建，且停用后释放 BackdropFilterLayer',
      (tester) async {
    var initCount = 0;
    var shaderInvocations = 0;

    Widget buildHarness({
      required bool shaderReady,
      bool backdropEnabled = true,
    }) {
      return LiquidGlassCapabilityScope(
        capability: LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: shaderReady,
          shaderFilterBuilder: (_) {
            shaderInvocations++;
            return ui.ImageFilter.blur(sigmaX: 1.5, sigmaY: 1.5);
          },
        ),
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 192,
                height: 56,
                child: LiquidGlassSurface(
                  variant: LiquidGlassVariant.capsule,
                  backdropEnabled: backdropEnabled,
                  child: _CountingChild(onInit: () => initCount++),
                ),
              ),
            ),
          ),
        ),
      );
    }

    int countBackdropLayers() {
      var count = 0;
      void walk(Layer? node) {
        if (node == null) return;
        if (node is BackdropFilterLayer) count++;
        if (node is ContainerLayer) {
          var child = node.firstChild;
          while (child != null) {
            walk(child);
            child = child.nextSibling;
          }
        }
      }

      walk(tester.binding.renderViews.first.debugLayer);
      return count;
    }

    // 1. 冷启动着色器尚未就绪：走 frostedFallback 滤镜但保持同一渲染管线。
    await tester.pumpWidget(buildHarness(shaderReady: false));
    await tester.pumpAndSettle();
    expect(initCount, 1);
    expect(shaderInvocations, 0);
    expect(countBackdropLayers(), 1);

    // 2. 着色器异步加载完成：平滑切换到 shaderFilterBuilder，子 State 零重建。
    await tester.pumpWidget(buildHarness(shaderReady: true));
    await tester.pumpAndSettle();
    expect(initCount, 1);
    expect(shaderInvocations, greaterThanOrEqualTo(1));
    expect(countBackdropLayers(), 1);

    // 3. 停用 backdropEnabled 后彻底释放 BackdropFilterLayer。
    await tester.pumpWidget(
      buildHarness(shaderReady: true, backdropEnabled: false),
    );
    await tester.pumpAndSettle();
    expect(initCount, 1);
    expect(countBackdropLayers(), 0);
    expect(tester.takeException(), isNull);
  });
}

class _CountingChild extends StatefulWidget {
  final VoidCallback onInit;

  const _CountingChild({required this.onInit});

  @override
  State<_CountingChild> createState() => _CountingChildState();
}

class _CountingChildState extends State<_CountingChild> {
  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
