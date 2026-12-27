import 'package:material_ui/material_ui.dart';

import 'package:recess/core/motion/page_morph.dart';

typedef _AnchorResolver = PageMorphAnchor? Function();

class _AnchorSlotMap {
  final Map<String, List<_AnchorResolver>> _slots =
      <String, List<_AnchorResolver>>{};

  void register(String id, _AnchorResolver resolver) {
    final list = _slots.putIfAbsent(id, () => <_AnchorResolver>[]);
    if (!list.contains(resolver)) {
      list.add(resolver);
    }
  }

  void unregister(String id, _AnchorResolver resolver) {
    final list = _slots[id];
    if (list == null) return;
    list.remove(resolver);
    if (list.isEmpty) {
      _slots.remove(id);
    }
  }

  PageMorphAnchor? resolve(String id) {
    final list = _slots[id];
    if (list == null || list.isEmpty) return null;
    for (var i = list.length - 1; i >= 0; i--) {
      final anchor = list[i]();
      if (anchor != null) return anchor;
    }
    return null;
  }
}

/// 课表页内的卡片/整周课色条锚点注册表。
///
/// 供课程详情与页面生长返回时按 `courseId` 实时解析当前在屏可见的网格卡片或全天行色条，
/// 避免把几何坐标塞进 `go_router` 的 `state.extra`，也天然支持改星期/删课/翻周后自动感知。
class ScheduleAnchorRegistry {
  final _AnchorSlotMap _courses = _AnchorSlotMap();
  final _AnchorSlotMap _fullWeeks = _AnchorSlotMap();

  void registerCourse(String courseId, PageMorphAnchor? Function() resolver) =>
      _courses.register(courseId, resolver);

  void unregisterCourse(
    String courseId,
    PageMorphAnchor? Function() resolver,
  ) =>
      _courses.unregister(courseId, resolver);

  void registerFullWeekCourse(
    String courseId,
    PageMorphAnchor? Function() resolver,
  ) =>
      _fullWeeks.register(courseId, resolver);

  void unregisterFullWeekCourse(
    String courseId,
    PageMorphAnchor? Function() resolver,
  ) =>
      _fullWeeks.unregister(courseId, resolver);

  /// 按课程 ID 查找当前在屏幕可视区内的网格卡片锚点；不可见或已删除返回 `null`。
  PageMorphAnchor? resolveCourse(String courseId) => _courses.resolve(courseId);

  /// 按整周课 ID 查找当前在屏幕可视区内的全天行色条锚点；不可见或已删除返回 `null`。
  PageMorphAnchor? resolveFullWeekCourse(String courseId) =>
      _fullWeeks.resolve(courseId);
}

/// 为课表子树提供只读引用 [ScheduleAnchorRegistry]，绝不触发子组件重建。
class ScheduleAnchorScope extends InheritedWidget {
  final ScheduleAnchorRegistry registry;

  const ScheduleAnchorScope({
    super.key,
    required this.registry,
    required super.child,
  });

  static ScheduleAnchorRegistry? maybeOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<ScheduleAnchorScope>()
        ?.registry;
  }

  @override
  bool updateShouldNotify(ScheduleAnchorScope oldWidget) =>
      !identical(registry, oldWidget.registry);
}
