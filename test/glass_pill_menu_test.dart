import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/semester.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/glass_pill_menu.dart';
import 'package:recess/core/widgets/liquid_glass_surface.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';
import 'package:recess/data/app_database.dart' as db;
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/data/repositories/semester_repository.dart';
import 'package:recess/features/schedule/application/schedule_providers.dart';
import 'package:recess/features/schedule/presentation/schedule_screen.dart';
import 'package:recess/features/schedule/presentation/week_view.dart';
import 'package:recess/features/semester/application/semester_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final haptics = <String>[];

  setUp(() {
    haptics.clear();
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, (call) async {
      haptics.add((call.arguments as Map)['type'] as String);
      return true;
    });
  });

  tearDown(() {
    AppHaptics.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AppHaptics.channel, null);
  });

  Future<void> pumpHarness(
    WidgetTester tester, {
    required ValueChanged<String> onSelected,
    ValueChanged<Rect>? onSelectedRect,
    bool disableAnimations = false,
    bool bottomRightPlus = false,
  }) async {
    AppHaptics.clock = tester.binding.clock.now;
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final trigger = GlassPillMenuTrigger<String>(
      key: const Key('test-trigger'),
      preferredHorizontalAlignment:
          bottomRightPlus ? Alignment.topRight : Alignment.topLeft,
      preferUpward: bottomRightPlus,
      onSelected: onSelected,
      onSelectedRect: onSelectedRect,
      itemBuilder: (_) => const [
        GlassPillMenuItem(
          value: 'first',
          icon: Icons.looks_one_outlined,
          label: '短项',
          iconBadgeColor: Color(0xFF3568D4),
        ),
        GlassPillMenuItem(
          value: 'second',
          icon: Icons.looks_two_outlined,
          label: '一条明显更长的菜单条目',
          iconBadgeColor: Color(0xFF1F9D76),
        ),
        GlassPillMenuItem(
          value: 'third',
          icon: Icons.delete_outline,
          label: '删除项',
          destructive: true,
        ),
      ],
      floatingAnchorBuilder: bottomRightPlus
          ? (context, progress) {
              final clamped = progress.clamp(0.0, 1.0);
              final bg = Color.lerp(
                Theme.of(context).colorScheme.primary,
                const Color(0xFFE5ECF6),
                clamped,
              )!;
              return Container(
                key: const Key('floating-plus'),
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                alignment: Alignment.center,
                child: Transform.rotate(
                  key: const Key('floating-plus-rotate'),
                  angle: progress * (math.pi / 4),
                  child: const Icon(Icons.add),
                ),
              );
            }
          : (context, progress) => const Align(
                alignment: Alignment.centerLeft,
                child: Text('打开菜单'),
              ),
      builder: (_, isOpen) => bottomRightPlus
          ? Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: Color(0xFF3568D4),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.add),
            )
          : const Text('打开菜单'),
    );

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          size: const Size(360, 800),
          disableAnimations: disableAnimations,
        ),
        child: MaterialApp(
          home: Scaffold(
            appBar: AppBar(
              title: bottomRightPlus ? const Text('固定标题') : trigger,
            ),
            body: bottomRightPlus
                ? Align(
                    alignment: Alignment.bottomRight,
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: trigger,
                    ),
                  )
                : const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  testWidgets('胶囊高 52 dp 间隔 8 dp、贴合各自内容长短不一并朝触发侧对齐；首帧中心距 <= 24 dp，展开 <= 340 ms、收起 <= 200 ms',
      (tester) async {
    String? picked;
    Rect? capturedRect;
    await pumpHarness(
      tester,
      onSelected: (v) => picked = v,
      onSelectedRect: (r) => capturedRect = r,
    );

    final anchorCenter = tester.getCenter(find.byKey(const Key('test-trigger')));
    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();

    // 首帧每颗胶囊中心距锚点中心 <= 24 dp（理想 0 dp）。
    for (var i = 0; i < 3; i++) {
      final pillCenter =
          tester.getCenter(find.byKey(ValueKey('glass-pill-item-$i')));
      expect(
        (pillCenter - anchorCenter).distance,
        lessThanOrEqualTo(24.0),
        reason: 'pill $i 首帧距离触发中心过远',
      );
    }

    // 单击打开不震动。
    expect(haptics, isEmpty);

    // 模拟真实帧间隔推进 336 ms（<= 340 ms），3 颗全部展开停稳且无残留 Ticker。
    for (var f = 0; f < 21; f++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('短项'), findsOneWidget);
    expect(find.text('一条明显更长的菜单条目'), findsOneWidget);
    expect(find.text('删除项'), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 验证高度 52 dp、间隔 8 dp、宽度贴合内容长短不一且共左缘。
    final r0 = tester.getRect(find.byKey(const ValueKey('glass-pill-item-0')));
    final r1 = tester.getRect(find.byKey(const ValueKey('glass-pill-item-1')));
    final r2 = tester.getRect(find.byKey(const ValueKey('glass-pill-item-2')));
    expect(r0.height, closeTo(52.0, 0.5));
    expect(r1.height, closeTo(52.0, 0.5));
    expect(r2.height, closeTo(52.0, 0.5));
    expect(r1.top - r0.bottom, closeTo(8.0, 0.5));
    expect(r2.top - r1.bottom, closeTo(8.0, 0.5));
    expect(r1.width, greaterThan(r0.width + 40.0));
    expect(r0.left, closeTo(r1.left, 0.5));
    expect(r1.left, closeTo(r2.left, 0.5));

    // 点空白处收起，<= 200 ms 完成关闭且不震动。
    await tester.tapAt(const Offset(300, 700));
    await tester.pump();
    for (var f = 0; f < 12; f++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(milliseconds: 8));
    expect(find.text('短项'), findsNothing);
    expect(picked, isNull);
    expect(haptics, isEmpty);
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 再次打开并点选第二项，记录选中胶囊 Rect 并清理浮层。
    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('一条明显更长的菜单条目'));
    await tester.pumpAndSettle();

    expect(picked, 'second');
    expect(capturedRect, isNotNull);
    expect(capturedRect!.height, closeTo(52.0, 0.5));
    expect(find.text('一条明显更长的菜单条目'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('展开到一半打断关闭从当前位置平滑反向无跳变，未触发 stagger 不再弹出',
      (tester) async {
    await pumpHarness(tester, onSelected: (_) {});

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));

    final beforeDismiss =
        tester.getCenter(find.byKey(const ValueKey('glass-pill-item-0')));

    // 展开 40 ms 时（第 3 颗 48 ms stagger 尚未触发）立刻按返回键打断。
    await tester.binding.handlePopRoute();
    await tester.pump();

    final rightAfterDismiss =
        tester.getCenter(find.byKey(const ValueKey('glass-pill-item-0')));
    expect((rightAfterDismiss - beforeDismiss).distance, lessThan(2.0));

    await tester.pumpAndSettle();
    expect(find.text('短项'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('280 ms 长按触发 open，不松手扫选跨项触发 tick，移出胶囊松手保持展开',
      (tester) async {
    String? picked;
    await pumpHarness(tester, onSelected: (v) => picked = v);

    final triggerCenter = tester.getCenter(find.byKey(const Key('test-trigger')));
    final gesture = await tester.startGesture(triggerCenter);
    await tester.pump(AppMotion.longPressDuration + const Duration(milliseconds: 20));
    await tester.pumpAndSettle();

    expect(find.text('短项'), findsOneWidget);
    expect(haptics, ['open']);

    // 滑入第一项，再滑出到空白处松手 -> 保持菜单展开（不执行、不关闭）。
    final firstCenter = tester.getCenter(find.text('短项'));
    await gesture.moveTo(firstCenter);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.moveTo(const Offset(300, 680));
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(picked, isNull);
    expect(find.text('短项'), findsOneWidget);
    expect(haptics, ['open', 'tick']);

    // 关闭后再做一次完整扫选松手执行。
    await tester.tapAt(const Offset(300, 680));
    await tester.pumpAndSettle();
    haptics.clear();

    final gesture2 = await tester.startGesture(triggerCenter);
    await tester.pump(AppMotion.longPressDuration + const Duration(milliseconds: 20));
    await tester.pumpAndSettle();

    final p1 = tester.getCenter(find.text('短项'));
    final p2 = tester.getCenter(find.text('一条明显更长的菜单条目'));
    await gesture2.moveTo(p1);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture2.moveTo(p2);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture2.up();
    await tester.pumpAndSettle();

    expect(picked, 'second');
    expect(haptics, ['open', 'tick', 'tick']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('从空白遮罩按下并拖入胶囊松手不得高亮或误触发菜单项', (tester) async {
    String? picked;
    await pumpHarness(tester, onSelected: (v) => picked = v);

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pumpAndSettle();
    haptics.clear();

    final itemCenter = tester.getCenter(find.text('短项'));
    final gesture = await tester.startGesture(const Offset(300, 700));
    await tester.pump();
    await gesture.moveTo(itemCenter);
    await tester.pump(const Duration(milliseconds: 60));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(picked, isNull);
    expect(haptics, isEmpty);
    expect(find.text('短项'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('通过 ModalRoute.registerPopEntry 拦截返回键：标题零位移且不长出返回箭头',
      (tester) async {
    await pumpHarness(tester, onSelected: (_) {});

    final titlePosBefore = tester.getTopLeft(find.text('打开菜单'));
    expect(find.byType(BackButton), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsNothing);

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pumpAndSettle();

    final titlePosOpen = tester.getTopLeft(find.text('打开菜单'));
    expect(titlePosOpen, titlePosBefore);
    expect(find.byType(BackButton), findsNothing);
    expect(find.byIcon(Icons.arrow_back), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('短项'), findsNothing);
    expect(tester.getTopLeft(find.text('打开菜单')), titlePosBefore);
    expect(find.byType(BackButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('+ 按钮向上右对齐、各胶囊共右缘长短不一，按钮弹簧旋转 45° 变为 × 并可点 × 关闭',
      (tester) async {
    await pumpHarness(
      tester,
      onSelected: (_) {},
      bottomRightPlus: true,
    );

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pumpAndSettle();

    final r0 = tester.getRect(find.byKey(const ValueKey('glass-pill-item-0')));
    final r1 = tester.getRect(find.byKey(const ValueKey('glass-pill-item-1')));
    final r2 = tester.getRect(find.byKey(const ValueKey('glass-pill-item-2')));
    expect(r0.right, closeTo(r1.right, 0.5));
    expect(r1.right, closeTo(r2.right, 0.5));
    expect(r1.width, greaterThan(r0.width + 40.0));

    final rot = tester.widget<Transform>(
      find.byKey(const Key('floating-plus-rotate')),
    );
    expect(rot.transform.entry(0, 0), closeTo(math.cos(math.pi / 4), 0.01));

    final container = tester.widget<Container>(
      find.byKey(const Key('floating-plus')),
    );
    final deco = container.decoration as BoxDecoration;
    expect(deco.color, const Color(0xFFE5ECF6));

    await tester.tap(find.byKey(const Key('floating-plus')));
    await tester.pumpAndSettle();
    expect(find.text('短项'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('读屏 Semantics 点击可执行菜单条目，触发端销毁时强清理浮层不泄漏',
      (tester) async {
    String? picked;
    final semantics = tester.ensureSemantics();
    try {
      await pumpHarness(tester, onSelected: (v) => picked = v);
      await tester.tap(find.byKey(const Key('test-trigger')));
      await tester.pumpAndSettle();

      tester.semantics.tap(find.semantics.byLabel('删除项'));
      await tester.pumpAndSettle();
      expect(picked, 'third');
      expect(find.text('删除项'), findsNothing);

      // 菜单展开状态下销毁宿主组件，应同步强清理浮层且无异常。
      await tester.tap(find.byKey(const Key('test-trigger')));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('短项'), findsOneWidget);

      await tester
          .pumpWidget(const MaterialApp(home: Scaffold(body: Text('已替换'))));
      await tester.pumpAndSettle();
      expect(find.text('短项'), findsNothing);
      expect(find.text('已替换'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('减少动画模式下菜单即时展开与选择且无异常', (tester) async {
    String? picked;
    await pumpHarness(
      tester,
      onSelected: (v) => picked = v,
      disableAnimations: true,
    );

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();
    expect(find.text('删除项'), findsOneWidget);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.tap(find.text('删除项'));
    await tester.pump();
    expect(picked, 'third');
    expect(find.text('删除项'), findsNothing);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '遮罩压暗为浅色 17%、深色 40%，StaticBlurBackdrop 使用静态模糊 RawImage 且自身零 BackdropFilter，胶囊使用统一液态玻璃',
      (tester) async {
    for (final brightness in Brightness.values) {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: brightness == Brightness.dark ? AppTheme.dark : AppTheme.light,
          home: StaticBlurBackdropHost(
            child: Scaffold(
              body: Center(
                child: Builder(
                  builder: (context) => TextButton(
                    onPressed: () {
                      openGlassPillMenu<String>(
                        context: context,
                        anchorRect: const Rect.fromLTWH(20, 80, 100, 44),
                        items: const [
                          GlassPillMenuItem(
                            value: 'a',
                            icon: Icons.edit_outlined,
                            label: '菜单项',
                          ),
                        ],
                      );
                    },
                    child: const Text('触发'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('触发'));
      await tester.pumpAndSettle();

      // StaticBlurBackdrop 自身严格零 BackdropFilter，继续走预模糊静态 RawImage + 压暗。
      expect(
        find.descendant(
          of: find.byType(StaticBlurBackdrop),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(find.byKey(const Key('static-blur-backdrop-image')), findsOneWidget);
      final scrimBox = tester.widget<ColoredBox>(
        find.byKey(const Key('static-blur-backdrop-scrim')),
      );
      final expectedAlpha = brightness == Brightness.dark
          ? kBackdropScrimAlphaDark
          : kBackdropScrimAlphaLight;
      expect(scrimBox.color.a, closeTo(expectedAlpha, 0.01));

      // 菜单胶囊挂载统一 LiquidGlassSurface(capsule, grouped: true) 并置于 BackdropGroup 内。
      final pillFinder = find.byKey(const ValueKey('glass-pill-item-0'));
      final glassFinder = find.descendant(
        of: pillFinder,
        matching: find.byType(LiquidGlassSurface),
      );
      expect(glassFinder, findsOneWidget);
      final glass = tester.widget<LiquidGlassSurface>(glassFinder);
      expect(glass.variant, LiquidGlassVariant.capsule);
      expect(glass.grouped, isTrue);
      expect(glass.backdropEnabled, isTrue);
      expect(
        find.ancestor(
          of: pillFinder,
          matching: find.byType(BackdropGroup),
        ),
        findsOneWidget,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('static-blur-backdrop-image')), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('同帧插入后在首帧构建前立即取消，OverlayEntry 彻底摘除释放且无残留',
      (tester) async {
    late BuildContext hostContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );

    final session = openGlassPillMenu<String>(
      context: hostContext,
      anchorRect: const Rect.fromLTWH(20, 80, 100, 44),
      items: const [
        GlassPillMenuItem(
          value: 'a',
          icon: Icons.edit_outlined,
          label: '瞬时取消项',
        ),
      ],
    );
    // 在任何 pump（即首帧 build）之前立刻取消。
    session.disposeImmediately();
    await tester.pumpAndSettle();

    expect(await session.result, isNull);
    expect(find.text('瞬时取消项'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('扫选悬停 1.04 缩放时选中胶囊仍回报未缩放的精确 52 dp 测量矩形',
      (tester) async {
    Rect? capturedRect;
    await pumpHarness(
      tester,
      onSelected: (_) {},
      onSelectedRect: (r) => capturedRect = r,
    );

    final triggerCenter = tester.getCenter(find.byKey(const Key('test-trigger')));
    final gesture = await tester.startGesture(triggerCenter);
    await tester.pump(AppMotion.longPressDuration + const Duration(milliseconds: 20));
    await tester.pumpAndSettle();

    final itemCenter = tester.getCenter(find.text('短项'));
    await gesture.moveTo(itemCenter);
    // 推进至悬停 1.04 放大到位。
    await tester.pumpAndSettle();
    await gesture.up();
    await tester.pumpAndSettle();

    expect(capturedRect, isNotNull);
    expect(capturedRect!.height, closeTo(kGlassPillHeight, 0.2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('StaticBlurBackdropHost 截屏生成的 ui.Image 随控制器销毁释放，无宿主时静默退化纯压暗',
      (tester) async {
    late BuildContext hostCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: StaticBlurBackdropHost(
          child: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const Center(child: Text('静态背景测试'));
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final controller = StaticBlurBackdropHost.captureController(hostCtx);
    expect(controller, isNotNull);
    expect(controller!.value, isNotNull);
    final snap = controller.value!;
    expect(snap.isDisposed, isFalse);

    controller.dispose();
    expect(controller.isDisposed, isTrue);
    expect(snap.isDisposed, isTrue);
    // 幂等重复 dispose 不抛异常。
    snap.dispose();
    controller.dispose();

    // 无宿主时静默返回 null 并安全渲染纯压暗。
    late BuildContext noHostCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) {
              noHostCtx = ctx;
              return const StaticBlurBackdrop(
                snapshotController: null,
                blurOpacity: 1.0,
                scrimProgress: 1.0,
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(StaticBlurBackdropHost.captureController(noHostCtx), isNull);
    expect(find.byKey(const Key('static-blur-backdrop-image')), findsNothing);
    expect(find.byKey(const Key('static-blur-backdrop-scrim')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('起页项（growsIntoPage: true）点选 0 ms 即时回调交棒并隐藏选中胶囊，其余胶囊迅速收起不阻塞',
      (tester) async {
    String? picked;
    Rect? capturedRect;
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: GlassPillMenuHost(
          child: Scaffold(
            body: Center(
              child: GlassPillMenuTrigger<String>(
                key: const Key('handoff-trigger'),
                onSelected: (v) => picked = v,
                onSelectedRect: (r) => capturedRect = r,
                itemBuilder: (_) => const [
                  GlassPillMenuItem(
                    value: 'grow',
                    icon: Icons.edit_outlined,
                    label: '手动添加',
                    growsIntoPage: true,
                  ),
                  GlassPillMenuItem(
                    value: 'other',
                    icon: Icons.upload_file_outlined,
                    label: '普通动作',
                  ),
                ],
                builder: (_, isOpen) => const Text('触发按钮'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('handoff-trigger')));
    await tester.pumpAndSettle();

    // 点击起页项：同一帧（0 ms）即触发回调与矩形捕获，不再阻塞 180 ms。
    await tester.tap(find.text('手动添加'));
    await tester.pump();
    expect(picked, 'grow');
    expect(capturedRect, isNotNull);
    expect(capturedRect!.height, closeTo(kGlassPillHeight, 0.5));

    // 选中胶囊已交棒隐藏（opacity == 0），其余胶囊正在收起而非僵停。
    final selectedOpacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('glass-pill-item-0')),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(selectedOpacity.opacity, 0.0);

    await tester.pump(const Duration(milliseconds: 80));
    final otherOpacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('glass-pill-item-1')),
            matching: find.byType(Opacity),
          )
          .first,
    );
    expect(otherOpacity.opacity, lessThan(0.95));

    await tester.pumpAndSettle();
    expect(find.text('普通动作'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('非起页项（growsIntoPage: false）点选后不再悬空僵停，随其余胶囊一起收起后执行',
      (tester) async {
    String? picked;
    await pumpHarness(tester, onSelected: (v) => picked = v);

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pumpAndSettle();

    final openRect =
        tester.getRect(find.byKey(const ValueKey('glass-pill-item-1')));

    await tester.tap(find.text('一条明显更长的菜单条目'));
    await tester.pump();
    // 按 16 ms 帧步进推进 96 ms，触发 12 ms 退场 stagger 并进入回缩淡出中段。
    for (var f = 0; f < 6; f++) {
      await tester.pump(const Duration(milliseconds: 16));
    }

    // 收起中段：被选胶囊与其余胶囊一同回缩淡出，不再以 opacity=1.0 悬停原地。
    final midOpacity = tester.widget<Opacity>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('glass-pill-item-1')),
            matching: find.byType(Opacity),
          )
          .first,
    );
    final midCenter =
        tester.getCenter(find.byKey(const ValueKey('glass-pill-item-1')));
    expect(midOpacity.opacity, lessThan(0.95));
    expect((midCenter - openRect.center).distance, greaterThan(5.0));

    await tester.pumpAndSettle();
    expect(picked, 'second');
    expect(find.text('一条明显更长的菜单条目'), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('展开途中点击当前可见胶囊一次即选中，不误触遮罩关闭', (tester) async {
    String? picked;
    await pumpHarness(tester, onSelected: (v) => picked = v);

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 56));

    final pillCenter = tester.getCenter(
      find.byKey(const ValueKey('glass-pill-item-0')),
    );
    await tester.tapAt(pillCenter);
    await tester.pumpAndSettle();

    expect(picked, 'first');
    expect(find.text('短项'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('按下可见飞行胶囊后胶囊继续移动，原地短点松手仍选中按下项', (tester) async {
    String? picked;
    await pumpHarness(tester, onSelected: (v) => picked = v);

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 56));

    final downCenter = tester.getCenter(
      find.byKey(const ValueKey('glass-pill-item-0')),
    );
    final gesture = await tester.startGesture(downCenter);
    await tester.pump(const Duration(milliseconds: 48));
    final upPillCenter = tester.getCenter(
      find.byKey(const ValueKey('glass-pill-item-0')),
    );
    await gesture.up();
    await tester.pumpAndSettle();

    expect(
      (upPillCenter - downCenter).distance,
      greaterThan(10.0),
      reason: '本用例必须覆盖按下与松手之间胶囊明显移动的场景',
    );
    expect(picked, 'first');
    expect(tester.takeException(), isNull);
  });

  testWidgets('菜单展开早期点击锚点本身只收起菜单，不误选压在锚点上的胶囊', (tester) async {
    String? picked;
    await pumpHarness(tester, onSelected: (v) => picked = v);

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));

    await tester.tapAt(tester.getCenter(find.byKey(const Key('test-trigger'))));
    await tester.pumpAndSettle();

    expect(picked, isNull);
    expect(find.text('短项'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      '同屏多颗菜单胶囊经 BackdropGroup 共享单一 BackdropKey，并覆盖 liquidShader / frostedFallback / accessibilitySolid 三档与浅深主题',
      (tester) async {
    Future<void> pumpThemedMenu({
      required ThemeData theme,
      LiquidGlassCapability? capability,
      bool highContrast = false,
    }) async {
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(720, 1600);
      addTearDown(tester.view.reset);

      Widget app = MaterialApp(
        key: UniqueKey(),
        theme: theme,
        home: GlassPillMenuHost(
          child: StaticBlurBackdropHost(
            child: Scaffold(
              appBar: AppBar(
                automaticallyImplyLeading: false,
                title: GlassPillMenuTrigger<String>(
                  key: const Key('glass-mode-trigger'),
                  onSelected: (_) {},
                  itemBuilder: (_) => const [
                    GlassPillMenuItem(
                      value: 'add',
                      icon: Icons.edit_outlined,
                      label: '手动添加',
                      iconBadgeColor: Color(0xFF3568D4),
                    ),
                    GlassPillMenuItem(
                      value: 'import',
                      icon: Icons.file_upload_outlined,
                      label: '文件导入',
                      iconBadgeColor: Color(0xFFD97706),
                    ),
                    GlassPillMenuItem(
                      value: 'delete',
                      icon: Icons.delete_outline,
                      label: '删除课程',
                      destructive: true,
                    ),
                  ],
                  builder: (_, __) => const Text('菜单触发'),
                ),
              ),
              body: const SizedBox.expand(),
            ),
          ),
        ),
      );
      if (highContrast) {
        app = MediaQuery(
          data: const MediaQueryData(highContrast: true),
          child: app,
        );
      }
      if (capability != null) {
        app = LiquidGlassCapabilityScope(
          capability: capability,
          child: app,
        );
      }
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('glass-mode-trigger')));
      await tester.pumpAndSettle();
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      // 1. frostedFallback：3 颗胶囊全部挂载 LiquidGlassSurface(capsule, grouped: true) 且共享同一 BackdropKey。
      await pumpThemedMenu(
        theme: theme,
        capability: const LiquidGlassCapability(
          supportsShaderFilter: false,
          shaderReady: false,
        ),
      );

      final overlay = find.byKey(const Key('glass-pill-menu-overlay'));
      final groupFinder = find.descendant(
        of: overlay,
        matching: find.byType(BackdropGroup),
      );
      expect(groupFinder, findsOneWidget);
      final groupKey = tester.widget<BackdropGroup>(groupFinder).backdropKey;

      final surfaces = tester
          .widgetList<LiquidGlassSurface>(
            find.descendant(
              of: overlay,
              matching: find.byType(LiquidGlassSurface),
            ),
          )
          .toList();
      expect(surfaces, hasLength(3));
      for (final surface in surfaces) {
        expect(surface.variant, LiquidGlassVariant.capsule);
        expect(surface.grouped, isTrue);
        expect(surface.backdropEnabled, isTrue);
      }

      final renderFilters = tester
          .renderObjectList<RenderBackdropFilter>(
            find.descendant(
              of: overlay,
              matching: find.byType(BackdropFilter),
            ),
          )
          .toList();
      expect(renderFilters, hasLength(3));
      for (final rf in renderFilters) {
        expect(rf.backdropKey, same(groupKey));
      }
      expect(tester.binding.hasScheduledFrame, isFalse);

      // 2. liquidShader：每颗胶囊走着色器路径上报真实物理矩形，且层树中 BackdropFilterLayer 共享同一 BackdropKey。
      final shaderFrames = <LiquidGlassShaderFrame>[];
      await pumpThemedMenu(
        theme: theme,
        capability: LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          shaderFilterBuilder: (frame) {
            shaderFrames.add(frame);
            return ui.ImageFilter.blur(
              sigmaX: frame.physicalBlurPx,
              sigmaY: frame.physicalBlurPx,
            );
          },
        ),
      );
      final shaderGroupKey = tester
          .widget<BackdropGroup>(
            find.descendant(
              of: find.byKey(const Key('glass-pill-menu-overlay')),
              matching: find.byType(BackdropGroup),
            ),
          )
          .backdropKey;
      expect(shaderFrames.length, greaterThanOrEqualTo(3));
      for (var i = 0; i < 3; i++) {
        final logicalRect =
            tester.getRect(find.byKey(ValueKey('glass-pill-item-$i')));
        final expectedPhys = Rect.fromLTWH(
          logicalRect.left * 2.0,
          logicalRect.top * 2.0,
          logicalRect.width * 2.0,
          logicalRect.height * 2.0,
        );
        final matched = shaderFrames.lastWhere(
          (f) =>
              (f.globalPhysicalRect.center - expectedPhys.center).distance <
              2.0,
        );
        expect(matched.variant, LiquidGlassVariant.capsule);
        expect(matched.brightness, theme.brightness);
        expect(
          matched.globalPhysicalRect.width,
          closeTo(expectedPhys.width, 1.0),
        );
        expect(
          matched.globalPhysicalRect.height,
          closeTo(kGlassPillHeight * 2.0, 1.0),
        );
        expect(
          matched.physicalRadius,
          closeTo((kGlassPillHeight / 2) * 2.0, 1.0),
        );
        expect(matched.physicalLensScale, greaterThan(0.0));
      }

      final backdropLayers = <BackdropFilterLayer>[];
      void collectLayers(Layer? node) {
        if (node == null) return;
        if (node is BackdropFilterLayer) backdropLayers.add(node);
        if (node is ContainerLayer) {
          var child = node.firstChild;
          while (child != null) {
            collectLayers(child);
            child = child.nextSibling;
          }
        }
      }

      collectLayers(tester.binding.renderViews.first.debugLayer);
      expect(backdropLayers, hasLength(3));
      for (final layer in backdropLayers) {
        expect(layer.backdropKey, same(shaderGroupKey));
      }
      expect(tester.binding.hasScheduledFrame, isFalse);

      // 3. accessibilitySolid（reduceTransparency 与系统 highContrast 均零 BackdropFilter）。
      await pumpThemedMenu(
        theme: theme,
        capability: const LiquidGlassCapability(
          supportsShaderFilter: true,
          shaderReady: true,
          reduceTransparency: true,
        ),
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('glass-pill-menu-overlay')),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);

      await pumpThemedMenu(theme: theme, highContrast: true);
      expect(
        find.descendant(
          of: find.byKey(const Key('glass-pill-menu-overlay')),
          matching: find.byType(BackdropFilter),
        ),
        findsNothing,
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('胶囊入场淡入与收起期间暂停实时 backdrop 采样避开局部透明层隔离，停稳后开启且静止零 Ticker',
      (tester) async {
    await pumpHarness(tester, onSelected: (_) {});

    await tester.tap(find.byKey(const Key('test-trigger')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));

    // 入场早期 opacity < 1 且仍在飞行：backdropEnabled 为 false，避免落入局部 Opacity saveLayer。
    final enteringSurface = tester.widget<LiquidGlassSurface>(
      find.descendant(
        of: find.byKey(const ValueKey('glass-pill-item-0')),
        matching: find.byType(LiquidGlassSurface),
      ),
    );
    expect(enteringSurface.backdropEnabled, isFalse);

    // 展开停稳后：Opacity 为 1.0 且全部胶囊启用 backdropEnabled，静止零活动 Ticker。
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      final pill = find.byKey(ValueKey('glass-pill-item-$i'));
      final settledOpacity = tester.widget<Opacity>(
        find.ancestor(of: pill, matching: find.byType(Opacity)).first,
      );
      final settledSurface = tester.widget<LiquidGlassSurface>(
        find.descendant(of: pill, matching: find.byType(LiquidGlassSurface)),
      );
      expect(settledOpacity.opacity, 1.0);
      expect(settledSurface.backdropEnabled, isTrue);
    }
    expect(tester.binding.hasScheduledFrame, isFalse);

    // 触发关闭后首帧：立即停用实时 backdrop 采样，避免退场重叠与透明层隔离。
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final closingSurface = tester.widget<LiquidGlassSurface>(
      find.descendant(
        of: find.byKey(const ValueKey('glass-pill-item-0')),
        matching: find.byType(LiquidGlassSurface),
      ),
    );
    expect(closingSurface.backdropEnabled, isFalse);

    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('扫选悬停提供液态高光强调与 1.04 缩放反馈，危险项保持错误语义色，转场锚点底色与光学令牌一致',
      (tester) async {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            appBar: AppBar(
              title: GlassPillMenuTrigger<String>(
                key: const Key('hover-trigger'),
                onSelected: (_) {},
                itemBuilder: (_) => const [
                  GlassPillMenuItem(
                    value: 'add',
                    icon: Icons.edit_outlined,
                    label: '手动添加',
                    iconBadgeColor: Color(0xFF3568D4),
                  ),
                  GlassPillMenuItem(
                    value: 'delete',
                    icon: Icons.delete_outline,
                    label: '删除课程',
                    destructive: true,
                  ),
                ],
                builder: (_, __) => const Text('触发'),
              ),
            ),
            body: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final triggerCenter =
          tester.getCenter(find.byKey(const Key('hover-trigger')));
      final gesture = await tester.startGesture(triggerCenter);
      await tester.pump(
        AppMotion.longPressDuration + const Duration(milliseconds: 20),
      );
      await tester.pumpAndSettle();

      final pill0 = find.byKey(const ValueKey('glass-pill-item-0'));
      final pill1 = find.byKey(const ValueKey('glass-pill-item-1'));
      final restWidth0 = tester.getRect(pill0).width;

      // 悬停普通项：tintOverlay 生效且胶囊放大约 1.04 倍，BackdropGroup 的 BackdropKey 保持稳定。
      final groupBeforeHover = tester
          .widget<BackdropGroup>(find.byType(BackdropGroup))
          .backdropKey;
      await gesture.moveTo(tester.getCenter(find.text('手动添加')));
      await tester.pumpAndSettle();

      final hoveredSurface0 = tester.widget<LiquidGlassSurface>(
        find.descendant(of: pill0, matching: find.byType(LiquidGlassSurface)),
      );
      expect(hoveredSurface0.tintOverlay, isNotNull);
      expect(hoveredSurface0.tintOverlay!.a, greaterThan(0.1));
      expect(tester.getRect(pill0).width, closeTo(restWidth0 * 1.04, 2.0));
      expect(
        tester.widget<BackdropGroup>(find.byType(BackdropGroup)).backdropKey,
        same(groupBeforeHover),
      );

      // 扫选至危险项「删除课程」：应用错误语义 tintOverlay 且文字图标保持 scheme.error。
      await gesture.moveTo(tester.getCenter(find.text('删除课程')));
      await tester.pumpAndSettle();

      final scheme = theme.colorScheme;
      final hoveredSurface1 = tester.widget<LiquidGlassSurface>(
        find.descendant(of: pill1, matching: find.byType(LiquidGlassSurface)),
      );
      expect(hoveredSurface1.tintOverlay, isNotNull);
      expect(hoveredSurface1.tintOverlay!.r, closeTo(scheme.error.r, 0.02));
      expect(hoveredSurface1.tintOverlay!.g, closeTo(scheme.error.g, 0.02));
      expect(hoveredSurface1.tintOverlay!.b, closeTo(scheme.error.b, 0.02));
      final deleteText = tester.widget<Text>(find.text('删除课程'));
      expect(deleteText.style?.color, scheme.error);

      // 移出松手保持展开后按返回关闭。
      await gesture.moveTo(const Offset(320, 700));
      await tester.pump(const Duration(milliseconds: 60));
      await gesture.up();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // 转场锚点底色与 LiquidGlassTokens.morphAnchorColor 一致。
      final expectedAnchorColor = resolveLiquidGlassTokens(
        variant: LiquidGlassVariant.capsule,
        brightness: theme.brightness,
        mode: LiquidGlassRenderMode.frostedFallback,
      ).morphAnchorColor;
      expect(glassPillSurfaceColor(theme.brightness), expectedAnchorColor);
      final anchor = buildGlassPillMorphAnchor(
        pillRect: const Rect.fromLTWH(16, 120, 148, 52),
        item: const GlassPillMenuItem(
          value: 'add',
          icon: Icons.edit_outlined,
          label: '手动添加',
          iconBadgeColor: Color(0xFF3568D4),
        ),
        brightness: theme.brightness,
      );
      expect(anchor.backgroundColor, expectedAnchorColor);
      expect(tester.takeException(), isNull);
    }
  });

  group('ScheduleScreen 标题菜单与课程卡片长按液态玻璃胶囊菜单集成测试', () {
    late db.AppDatabase database;
    final today = DateTime(2026, 9, 23);
    // 让今天落在第 3 周（周三）。
    final semesterStart =
        today.subtract(Duration(days: today.weekday - 1 + 7 * 2));

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      PageMorphCoordinator.resetForTest();
      database = db.AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      PageMorphCoordinator.resetForTest();
      await database.close();
    });

    Future<List<Route<dynamic>>> pumpScheduleMenuHost(
      WidgetTester tester, {
      required ThemeData theme,
      LiquidGlassCapability? capability,
      bool highContrast = false,
      bool withRouter = false,
    }) async {
      AppHaptics.clock = tester.binding.clock.now;
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(720, 1600);
      addTearDown(tester.view.reset);

      final repo = SemesterRepository(database);
      await tester.runAsync(() async {
        await repo.upsert(Semester(
          id: 'sem-pill',
          name: '胶囊菜单测试学期',
          startDate: semesterStart,
          totalWeeks: 18,
        ));
        await repo.setActive('sem-pill');
      });

      const courses = [
        Course(
          id: 'c1',
          semesterId: 'sem-pill',
          name: '信号与系统',
          teacher: '陈老师',
          location: 'A201',
          dayOfWeek: 3,
          startSection: 3,
          endSection: 4,
          weeks: [3, 4],
        ),
      ];

      final pushed = <Route<dynamic>>[];
      Widget app;
      if (withRouter) {
        final router = GoRouter(
          initialLocation: '/',
          observers: [_RecordingObserver(pushed)],
          routes: [
            GoRoute(
              path: '/',
              pageBuilder: (_, state) => MaterialPage<void>(
                key: state.pageKey,
                child: ScheduleScreen(now: () => today),
              ),
            ),
            for (final path in ['/course/edit', '/import'])
              GoRoute(
                path: path,
                pageBuilder: (_, state) => PageMorphCoordinator.buildPage(
                  state: state,
                  child: Scaffold(body: Text('目标页:$path')),
                ),
              ),
          ],
        );
        addTearDown(router.dispose);
        app = MaterialApp.router(
          key: UniqueKey(),
          theme: theme,
          routerConfig: router,
        );
      } else {
        app = MaterialApp(
          key: UniqueKey(),
          theme: theme,
          home: ScheduleScreen(now: () => today),
        );
      }

      if (highContrast) {
        app = MediaQuery(
          data: const MediaQueryData(highContrast: true),
          child: app,
        );
      }
      if (capability != null) {
        app = LiquidGlassCapabilityScope(
          capability: capability,
          child: app,
        );
      }

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(database),
            selectedWeekProvider.overrideWith(
              (ref) => SelectedWeekNotifier(ref, now: () => today),
            ),
            scheduleCoursesProvider.overrideWith((_) => Stream.value(courses)),
            scheduleFullWeekCoursesProvider.overrideWith(
              (_) => Stream.value(const []),
            ),
          ],
          child: app,
        ),
      );
      await tester.pumpAndSettle();
      return pushed;
    }

    int stackChildPaintOrder(
      WidgetTester tester, {
      required Finder stackFinder,
      required Finder targetFinder,
    }) {
      final stackRo = tester.renderObject(stackFinder);
      final children = <RenderObject>[];
      stackRo.visitChildren(children.add);
      RenderObject? node = tester.renderObject(targetFinder);
      while (node != null && !identical(node.parent, stackRo)) {
        node = node.parent;
      }
      expect(node, isNotNull, reason: '目标节点必须位于指定 Stack 下');
      return children.indexOf(node!);
    }

    void verifyDockRecededBeneathStaticBlur(WidgetTester tester) {
      final hostStack = find
          .descendant(
            of: find.byType(GlassPillMenuHost),
            matching: find.byType(Stack),
          )
          .first;
      final dockOrder = stackChildPaintOrder(
        tester,
        stackFinder: hostStack,
        targetFinder: find.byKey(const Key('schedule-bottom-bar')),
      );
      final menuOrder = stackChildPaintOrder(
        tester,
        stackFinder: hostStack,
        targetFinder: find.byKey(const Key('glass-pill-menu-overlay')),
      );
      expect(
        menuOrder,
        greaterThan(dockOrder),
        reason: '胶囊菜单与静态模糊层必须绘制在包含悬浮底栏的 StaticBlurBackdropHost 之上',
      );

      final blurImage = find.byKey(const Key('static-blur-backdrop-image'));
      final scrim = find.byKey(const Key('static-blur-backdrop-scrim'));
      expect(blurImage, findsOneWidget);
      expect(scrim, findsOneWidget);

      final blurRect = tester.getRect(blurImage);
      final dockRect = tester.getRect(
        find.byKey(const Key('schedule-dock-capsule')),
      );
      expect(
        blurRect.left <= dockRect.left + 0.5 &&
            blurRect.top <= dockRect.top + 0.5 &&
            blurRect.right >= dockRect.right - 0.5 &&
            blurRect.bottom >= dockRect.bottom - 0.5,
        isTrue,
        reason: '静态模糊快照必须完整覆盖悬浮底栏胶囊',
      );
    }

    testWidgets(
        '标题菜单在浅深主题与三档渲染下均接入共享 BackdropGroup 液态玻璃，底栏退入静态模糊下、标题清晰零位移且静止零 Ticker',
        (tester) async {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        for (final mode in LiquidGlassRenderMode.values) {
          final shaderFrames = <LiquidGlassShaderFrame>[];
          final capability = switch (mode) {
            LiquidGlassRenderMode.liquidShader => LiquidGlassCapability(
                supportsShaderFilter: true,
                shaderReady: true,
                shaderFilterBuilder: (frame) {
                  shaderFrames.add(frame);
                  return ui.ImageFilter.blur(
                    sigmaX: frame.physicalBlurPx,
                    sigmaY: frame.physicalBlurPx,
                  );
                },
              ),
            LiquidGlassRenderMode.frostedFallback =>
              const LiquidGlassCapability(
                supportsShaderFilter: false,
                shaderReady: false,
              ),
            LiquidGlassRenderMode.accessibilitySolid =>
              const LiquidGlassCapability(
                supportsShaderFilter: true,
                shaderReady: true,
                reduceTransparency: true,
              ),
          };

          await pumpScheduleMenuHost(
            tester,
            theme: theme,
            capability: capability,
          );

          final titleBefore =
              tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));
          await tester.tap(find.byKey(const Key('schedule-week-menu')));
          await tester.pumpAndSettle();

          // 标题零位移且不出现返回箭头。
          expect(
            tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
            titleBefore,
          );
          expect(find.byType(BackButton), findsNothing);
          expect(find.text('第 3 周'), findsOneWidget);

          // 悬浮底栏退入静态模糊与压暗层下方，且菜单浮层内：静态模糊 < 胶囊列表 < 清晰标题副本。
          verifyDockRecededBeneathStaticBlur(tester);
          final overlayStack = find
              .descendant(
                of: find.byKey(const Key('glass-pill-menu-overlay')),
                matching: find.byType(Stack),
              )
              .first;
          final blurIdx = stackChildPaintOrder(
            tester,
            stackFinder: overlayStack,
            targetFinder: find.byType(StaticBlurBackdrop),
          );
          final pillsIdx = stackChildPaintOrder(
            tester,
            stackFinder: overlayStack,
            targetFinder: find.byKey(const ValueKey('glass-pill-item-0')),
          );
          final titleCloneIdx = stackChildPaintOrder(
            tester,
            stackFinder: overlayStack,
            targetFinder: find.text('第 3 周'),
          );
          expect(pillsIdx, greaterThan(blurIdx));
          expect(titleCloneIdx, greaterThan(pillsIdx));

          // 5 颗标题菜单胶囊全部挂载统一 LiquidGlassSurface(capsule, grouped: true) 且共享同一 BackdropKey。
          final overlay = find.byKey(const Key('glass-pill-menu-overlay'));
          final groupKey = tester
              .widget<BackdropGroup>(
                find.descendant(
                  of: overlay,
                  matching: find.byType(BackdropGroup),
                ),
              )
              .backdropKey;
          final pillSurfaces = tester
              .widgetList<LiquidGlassSurface>(
                find.descendant(
                  of: overlay,
                  matching: find.byType(LiquidGlassSurface),
                ),
              )
              .toList();
          expect(pillSurfaces, hasLength(5));
          for (final surface in pillSurfaces) {
            expect(surface.variant, LiquidGlassVariant.capsule);
            expect(surface.grouped, isTrue);
            expect(surface.backdropEnabled, isTrue);
          }

          if (mode == LiquidGlassRenderMode.accessibilitySolid) {
            expect(
              find.descendant(
                of: overlay,
                matching: find.byType(BackdropFilter),
              ),
              findsNothing,
            );
          } else if (mode == LiquidGlassRenderMode.frostedFallback) {
            final filters = tester
                .renderObjectList<RenderBackdropFilter>(
                  find.descendant(
                    of: overlay,
                    matching: find.byType(BackdropFilter),
                  ),
                )
                .toList();
            expect(filters, hasLength(5));
            for (final f in filters) {
              expect(f.backdropKey, same(groupKey));
            }
          } else {
            expect(shaderFrames, isNotEmpty);
          }

          // WeekView 内始终保持零 BackdropFilter、零 LayoutBuilder。
          expect(
            find.descendant(
              of: find.byType(WeekView),
              matching: find.byType(BackdropFilter),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: find.byType(WeekView),
              matching: find.byType(LayoutBuilder),
            ),
            findsNothing,
          );
          expect(tester.binding.hasScheduledFrame, isFalse);

          // 点击位于模糊层下方的底栏「今日」区域：仅收起菜单而不切入单日态。
          await tester.tapAt(
            tester.getCenter(find.byKey(const Key('schedule-dock-today'))),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('glass-pill-menu-overlay')), findsNothing);
          expect(find.byKey(const Key('schedule-day-title-text')), findsNothing);
          expect(
            tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
            titleBefore,
          );
          expect(tester.binding.hasScheduledFrame, isFalse);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets(
        '课程卡片长按菜单在浅深主题与三档渲染下均接入共享 BackdropGroup 液态玻璃：底栏退入静态模糊下、浮起卡片 1.03x 置顶清晰、扫选与返回关闭正常',
        (tester) async {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        for (final mode in LiquidGlassRenderMode.values) {
          final shaderFrames = <LiquidGlassShaderFrame>[];
          final capability = switch (mode) {
            LiquidGlassRenderMode.liquidShader => LiquidGlassCapability(
                supportsShaderFilter: true,
                shaderReady: true,
                shaderFilterBuilder: (frame) {
                  shaderFrames.add(frame);
                  return ui.ImageFilter.blur(
                    sigmaX: frame.physicalBlurPx,
                    sigmaY: frame.physicalBlurPx,
                  );
                },
              ),
            LiquidGlassRenderMode.frostedFallback =>
              const LiquidGlassCapability(
                supportsShaderFilter: false,
                shaderReady: false,
              ),
            LiquidGlassRenderMode.accessibilitySolid =>
              const LiquidGlassCapability(
                supportsShaderFilter: true,
                shaderReady: true,
                reduceTransparency: true,
              ),
          };

          await pumpScheduleMenuHost(
            tester,
            theme: theme,
            capability: capability,
          );

          final titleBefore =
              tester.getTopLeft(find.byKey(const Key('schedule-week-menu')));
          final cardFinder = find.byType(CourseCard).first;
          final cardCenter = tester.getCenter(cardFinder);
          final cardWidthBefore = tester.getRect(cardFinder).width;

          final gesture = await tester.startGesture(cardCenter);
          await tester.pump(
            AppMotion.longPressDuration + const Duration(milliseconds: 20),
          );
          await tester.pumpAndSettle();

          expect(find.text('编辑课程'), findsOneWidget);
          expect(find.text('复制课程'), findsOneWidget);
          expect(find.text('删除课程'), findsOneWidget);
          expect(
            tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
            titleBefore,
          );

          // 悬浮底栏退入静态模糊下，浮起 1.03× 课程卡片绘制在静态模糊与压暗遮罩之上。
          verifyDockRecededBeneathStaticBlur(tester);
          final overlay = find.byKey(const Key('glass-pill-menu-overlay'));
          final overlayStack = find
              .descendant(of: overlay, matching: find.byType(Stack))
              .first;
          final blurIdx = stackChildPaintOrder(
            tester,
            stackFinder: overlayStack,
            targetFinder: find.byType(StaticBlurBackdrop),
          );
          final liftedCard = find.descendant(
            of: overlay,
            matching: find.byType(CourseCard),
          );
          expect(liftedCard, findsOneWidget);
          final liftedCardIdx = stackChildPaintOrder(
            tester,
            stackFinder: overlayStack,
            targetFinder: liftedCard,
          );
          expect(liftedCardIdx, greaterThan(blurIdx));
          expect(
            tester.getRect(liftedCard).width,
            closeTo(cardWidthBefore * 1.03, 1.5),
          );

          // 3 颗卡片快捷胶囊全部使用统一液态玻璃并共享同一 BackdropKey。
          final groupKey = tester
              .widget<BackdropGroup>(
                find.descendant(
                  of: overlay,
                  matching: find.byType(BackdropGroup),
                ),
              )
              .backdropKey;
          final pillSurfaces = tester
              .widgetList<LiquidGlassSurface>(
                find.descendant(
                  of: overlay,
                  matching: find.byType(LiquidGlassSurface),
                ),
              )
              .toList();
          expect(pillSurfaces, hasLength(3));
          for (final s in pillSurfaces) {
            expect(s.variant, LiquidGlassVariant.capsule);
            expect(s.grouped, isTrue);
            expect(s.backdropEnabled, isTrue);
          }
          if (mode == LiquidGlassRenderMode.accessibilitySolid) {
            expect(
              find.descendant(
                of: overlay,
                matching: find.byType(BackdropFilter),
              ),
              findsNothing,
            );
          } else if (mode == LiquidGlassRenderMode.frostedFallback) {
            final filters = tester
                .renderObjectList<RenderBackdropFilter>(
                  find.descendant(
                    of: overlay,
                    matching: find.byType(BackdropFilter),
                  ),
                )
                .toList();
            expect(filters, hasLength(3));
            for (final f in filters) {
              expect(f.backdropKey, same(groupKey));
            }
          } else {
            expect(shaderFrames, isNotEmpty);
          }

          // 不松手扫选至「删除课程」：错误语义高亮且卡片菜单仍保持展开，移出松手后按返回键关闭。
          await gesture.moveTo(tester.getCenter(find.text('删除课程')));
          await tester.pumpAndSettle();
          final deletePill = find.byKey(const ValueKey('glass-pill-item-2'));
          final deleteSurface = tester.widget<LiquidGlassSurface>(
            find.descendant(
              of: deletePill,
              matching: find.byType(LiquidGlassSurface),
            ),
          );
          expect(deleteSurface.tintOverlay, isNotNull);
          expect(
            deleteSurface.tintOverlay!.r,
            closeTo(theme.colorScheme.error.r, 0.02),
          );

          await gesture.moveTo(const Offset(340, 760));
          await tester.pump(const Duration(milliseconds: 60));
          await gesture.up();
          await tester.pumpAndSettle();
          expect(find.text('编辑课程'), findsOneWidget);

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('编辑课程'), findsNothing);
          expect(
            tester.getTopLeft(find.byKey(const Key('schedule-week-menu'))),
            titleBefore,
          );
          expect(tester.binding.hasScheduledFrame, isFalse);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets(
        '标题菜单「手动添加 / 文件导入」与卡片长按「编辑课程」页面生长转场起点锚点底色与 LiquidGlassTokens 对齐',
        (tester) async {
      for (final theme in [AppTheme.light, AppTheme.dark]) {
        final pushed = await pumpScheduleMenuHost(
          tester,
          theme: theme,
          withRouter: true,
        );
        final expectedBg = resolveLiquidGlassTokens(
          variant: LiquidGlassVariant.capsule,
          brightness: theme.brightness,
          mode: LiquidGlassRenderMode.frostedFallback,
        ).morphAnchorColor;

        // 1. 标题菜单 -> 手动添加
        await tester.tap(find.byKey(const Key('schedule-week-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('手动添加'));
        await tester.pumpAndSettle();
        expect(pushed.last, isA<MorphPageRoute<void>>());
        expect(
          (pushed.last as MorphPageRoute<void>).spec.origin.backgroundColor,
          expectedBg,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // 2. 标题菜单 -> 文件导入
        await tester.tap(find.byKey(const Key('schedule-week-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('文件导入'));
        await tester.pumpAndSettle();
        expect(pushed.last, isA<MorphPageRoute<void>>());
        expect(
          (pushed.last as MorphPageRoute<void>).spec.origin.backgroundColor,
          expectedBg,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        // 3. 长按课程卡片 -> 编辑课程
        await tester.longPress(find.byType(CourseCard).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('编辑课程'));
        await tester.pumpAndSettle();
        expect(pushed.last, isA<MorphPageRoute<void>>());
        expect(
          (pushed.last as MorphPageRoute<void>).spec.origin.backgroundColor,
          expectedBg,
        );
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(tester.binding.hasScheduledFrame, isFalse);
        expect(tester.takeException(), isNull);
      }
    });
  });
}

class _RecordingObserver extends NavigatorObserver {
  final List<Route<dynamic>> pushed;
  _RecordingObserver(this.pushed);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }
}
