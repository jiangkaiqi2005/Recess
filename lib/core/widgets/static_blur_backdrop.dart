import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// 静态模糊与压暗遮罩的统一压暗深度（规格 §4.4：浅色 17%，深色 40%）。
const double kBackdropScrimAlphaLight = 0.17;
const double kBackdropScrimAlphaDark = 0.40;
const Color kBackdropScrimBaseLight = Color(0xFF0B1220);
const Color kBackdropScrimBaseDark = Color(0xFF060911);

/// 根据当前明暗主题返回标准压暗底色（不含进度缩放）。
Color backdropScrimColor(Brightness brightness) {
  return brightness == Brightness.dark
      ? kBackdropScrimBaseDark.withValues(alpha: kBackdropScrimAlphaDark)
      : kBackdropScrimBaseLight.withValues(alpha: kBackdropScrimAlphaLight);
}

/// 一次性的静态模糊背景快照，持有离屏模糊后的 [ui.Image] 与其在根坐标系的覆盖区域。
///
/// 使用方在浮层销毁或未挂载即取消时必须调用 [dispose]；重复调用安全幂等。
class StaticBlurSnapshot {
  final ui.Image image;
  final Rect rect;
  bool _disposed = false;

  StaticBlurSnapshot({
    required this.image,
    required this.rect,
  });

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    image.dispose();
  }
}

/// 静态模糊快照句柄：优先同步截屏模糊一次；若点击瞬间目标边界恰好在本帧被按钮按压/涟漪标脏，
/// 则在本帧绘制完成后的 post-frame 回调里补截一次（首帧 blurOpacity 为 0，次帧淡入时已就绪）。
///
/// 销毁时自动取消挂起回调并幂等释放底层 [ui.Image]，杜绝显存泄漏。
class StaticBlurSnapshotController extends ValueNotifier<StaticBlurSnapshot?> {
  bool _disposed = false;

  StaticBlurSnapshotController([super.value]);

  bool get isDisposed => _disposed;

  void _complete(StaticBlurSnapshot snapshot) {
    if (_disposed) {
      snapshot.dispose();
      return;
    }
    value?.dispose();
    value = snapshot;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    value?.dispose();
    super.dispose();
  }
}

/// 静态模糊截图边界宿主：包住课表页整体（含顶栏、网格与悬浮底栏），
/// 供胶囊菜单与课程详情打开时同步截一次、离屏模糊一次后作为静态图淡入。
///
/// 全程零 `BackdropFilter`；若当前树中无宿主、尚未绘制完成或截图异常，
/// 自动静默退化为纯压暗。
class StaticBlurBackdropHost extends StatefulWidget {
  final Widget child;

  const StaticBlurBackdropHost({super.key, required this.child});

  /// 捕获最近宿主边界并返回 [StaticBlurSnapshotController]；若无宿主返回 `null`。
  static StaticBlurSnapshotController? captureController(
    BuildContext context, {
    double pixelRatio = 0.33,
    double blurSigma = 5.0,
  }) {
    final scope =
        context.getInheritedWidgetOfExactType<_StaticBlurBackdropScope>();
    return scope?.state.captureController(
      pixelRatio: pixelRatio,
      blurSigma: blurSigma,
    );
  }

  @override
  State<StaticBlurBackdropHost> createState() => _StaticBlurBackdropHostState();
}

class _StaticBlurBackdropHostState extends State<StaticBlurBackdropHost> {
  final GlobalKey _boundaryKey = GlobalKey();

  RenderRepaintBoundary? _readyBoundary() {
    final renderObject = _boundaryKey.currentContext?.findRenderObject();
    if (renderObject is! RenderRepaintBoundary ||
        !renderObject.hasSize ||
        renderObject.size.isEmpty) {
      return null;
    }
    return renderObject;
  }

  StaticBlurSnapshotController? captureController({
    double pixelRatio = 0.33,
    double blurSigma = 5.0,
  }) {
    final boundary = _readyBoundary();
    if (boundary == null) return null;

    final immediate = _captureSync(
      boundary,
      pixelRatio: pixelRatio,
      blurSigma: blurSigma,
    );
    if (immediate != null) {
      return StaticBlurSnapshotController(immediate);
    }

    // 若本帧刚好被按压/涟漪标脏导致 debugNeedsPaint == true，则在本帧绘制完成后补截一次。
    final controller = StaticBlurSnapshotController();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || controller.isDisposed) return;
      final deferredBoundary = _readyBoundary();
      if (deferredBoundary == null) return;
      final deferred = _captureSync(
        deferredBoundary,
        pixelRatio: pixelRatio,
        blurSigma: blurSigma,
      );
      if (deferred != null) {
        controller._complete(deferred);
      }
    });
    return controller;
  }

  StaticBlurSnapshot? _captureSync(
    RenderRepaintBoundary renderObject, {
    double pixelRatio = 0.33,
    double blurSigma = 5.0,
  }) {

    var needsPaint = false;
    assert(() {
      needsPaint = renderObject.debugNeedsPaint;
      return true;
    }());
    if (needsPaint) return null;

    ui.Image? small;
    ui.Picture? picture;
    ui.Image? blurred;
    var transferred = false;
    try {
      // 先求取边界矩形，再分配最终模糊图，防止异常路径泄漏 blurred。
      final rect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
      small = renderObject.toImageSync(pixelRatio: pixelRatio);
      if (small.width <= 0 || small.height <= 0) return null;

      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final paint = ui.Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: ui.TileMode.clamp,
        );
      canvas.drawImage(small, Offset.zero, paint);
      picture = recorder.endRecording();
      blurred = picture.toImageSync(small.width, small.height);
      final snapshot = StaticBlurSnapshot(image: blurred, rect: rect);
      transferred = true;
      return snapshot;
    } catch (_) {
      return null;
    } finally {
      if (!transferred) {
        blurred?.dispose();
      }
      picture?.dispose();
      small?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    return _StaticBlurBackdropScope(
      state: this,
      child: RepaintBoundary(
        key: _boundaryKey,
        child: widget.child,
      ),
    );
  }
}

class _StaticBlurBackdropScope extends InheritedWidget {
  final _StaticBlurBackdropHostState state;

  const _StaticBlurBackdropScope({
    required this.state,
    required super.child,
  });

  @override
  bool updateShouldNotify(_StaticBlurBackdropScope oldWidget) =>
      !identical(state, oldWidget.state);
}

/// 静态模糊图 + 压暗遮罩层：只画预模糊好的静态 [RawImage] 与纯色压暗，绝不使用 `BackdropFilter`。
class StaticBlurBackdrop extends StatelessWidget {
  final StaticBlurSnapshotController? snapshotController;

  /// 模糊静态图不透明度 `[0, 1]`。
  final double blurOpacity;

  /// 压暗层进度 `[0, 1]`，乘以主题压暗上限（浅色 17%、深色 40%）。
  final double scrimProgress;

  const StaticBlurBackdrop({
    super.key,
    required this.snapshotController,
    required this.blurOpacity,
    required this.scrimProgress,
  });

  @override
  Widget build(BuildContext context) {
    final controller = snapshotController;
    if (controller == null) {
      return _buildLayer(context, null);
    }
    return ValueListenableBuilder<StaticBlurSnapshot?>(
      valueListenable: controller,
      builder: (context, snapshot, _) => _buildLayer(context, snapshot),
    );
  }

  Widget _buildLayer(BuildContext context, StaticBlurSnapshot? snapshot) {
    final clampedBlur = blurOpacity.clamp(0.0, 1.0);
    final clampedScrim = scrimProgress.clamp(0.0, 1.0);
    if (clampedBlur <= 0.002 && clampedScrim <= 0.002) {
      return const SizedBox.shrink();
    }

    final baseScrim = backdropScrimColor(Theme.of(context).brightness);
    final showBlur = snapshot != null &&
        !snapshot.isDisposed &&
        clampedBlur > 0.002;

    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (showBlur)
            Positioned.fromRect(
              rect: snapshot.rect,
              child: Opacity(
                key: const Key('static-blur-backdrop-image'),
                opacity: clampedBlur,
                child: RawImage(
                  image: snapshot.image,
                  fit: BoxFit.fill,
                  filterQuality: FilterQuality.medium,
                ),
              ),
            ),
          if (clampedScrim > 0.002)
            Positioned.fill(
              child: ColoredBox(
                key: const Key('static-blur-backdrop-scrim'),
                color: baseScrim.withValues(
                  alpha: (baseScrim.a * clampedScrim).clamp(0.0, 1.0),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
