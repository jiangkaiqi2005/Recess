import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/widgets/glass_pill_menu.dart';
import 'package:recess/core/widgets/static_blur_backdrop.dart';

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

  testWidgets('遮罩压暗为浅色 17%、深色 40%，有宿主时使用静态模糊 RawImage 且零 BackdropFilter',
      (tester) async {
    for (final brightness in Brightness.values) {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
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

      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.byKey(const Key('static-blur-backdrop-image')), findsOneWidget);
      final scrimBox = tester.widget<ColoredBox>(
        find.byKey(const Key('static-blur-backdrop-scrim')),
      );
      final expectedAlpha = brightness == Brightness.dark
          ? kBackdropScrimAlphaDark
          : kBackdropScrimAlphaLight;
      expect(scrimBox.color.a, closeTo(expectedAlpha, 0.01));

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
}
