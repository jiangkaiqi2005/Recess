import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:recess/core/constants/app_constants.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/motion/app_motion.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/load_failed_view.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/features/course/application/course_form_provider.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/domain/unsaved_course_changes.dart';
import 'package:recess/features/course/presentation/course_platform_display.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/features/semester/application/semester_providers.dart';
import 'package:recess/features/settings/application/course_palette_provider.dart';
import 'package:recess/features/settings/application/section_times_provider.dart';

class CourseEditScreen extends ConsumerStatefulWidget {
  final String? courseId;
  const CourseEditScreen({super.key, this.courseId});

  @override
  ConsumerState<CourseEditScreen> createState() => _CourseEditScreenState();
}

class _CourseEditScreenState extends ConsumerState<CourseEditScreen> {
  bool _initialized = false;
  Course? _initialCourse;
  List<CoursePlatform>? _initialPlatforms;

  @override
  Widget build(BuildContext context) {
    final initAsync = ref.watch(courseInitialProvider(widget.courseId));
    final isCopy = widget.courseId?.startsWith('copy:') ?? false;
    final isEdit = widget.courseId != null && widget.courseId!.isNotEmpty && !isCopy;
    final fullWeek = isFullWeekCourseEdit(widget.courseId);
    // 平台区块在列表底部，首帧可能不在屏内而未构建；由页面持有平台表单，
    // 避免 autoDispose 在 init 解析期间回收它，滚到区块时拿到空白的新实例。
    ref.watch(coursePlatformsFormProvider.notifier);

    return _CourseEditPopScope(
      initialCourse: _initialCourse,
      initialPlatforms: _initialPlatforms,
      onPopInvokedWithResult: _handlePopInvoked,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.maybePop(context),
          ),
          title: Text(
            fullWeek ? '编辑整周课' : (isEdit ? '编辑课程' : '添加课程'),
          ),
          centerTitle: false,
          actions: [
            IconButton(
              icon: const Icon(Icons.check),
              tooltip: '保存',
              onPressed: () => _save(context),
            ),
          ],
        ),
        body: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          behavior: HitTestBehavior.translucent,
          child: initAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            // 初始化失败：易懂说明 + 重试；重试按当前路由参数重新执行初始化，
            // 成功后仍走原有「仅初始化一次」的表单与课程平台流程。
            error: (e, _) => LoadFailedView(
              title: '课程加载失败',
              message: '课程数据没有读取出来，点击重试重新加载',
              onRetry: () =>
                  ref.invalidate(courseInitialProvider(widget.courseId)),
            ),
            data: (initial) {
              if (!_initialized) {
                _initialized = true;
                _initialCourse = initial;
                Future.microtask(() async {
                  ref
                      .read(courseFormProvider.notifier)
                      .init(initial, fullWeek: fullWeek);
                  await ref.read(coursePlatformsFormProvider.notifier).init(
                        semesterId: initial.semesterId,
                        courseName: initial.name,
                        originalName: initial.id.isEmpty ? null : initial.name,
                      );
                  if (!mounted) return;
                  setState(() {
                    _initialPlatforms = List.unmodifiable(
                      ref.read(coursePlatformsFormProvider),
                    );
                  });
                });
              }
              return CourseFormBody(
                initial: initial,
                isEdit: isEdit,
                fullWeek: fullWeek,
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _handlePopInvoked(bool didPop, Object? result) async {
    if (didPop) return;
    if (context.mounted && await _confirmDiscard() && context.mounted) {
      context.pop();
    }
  }

  Future<bool> _confirmDiscard() => confirmAction(
        context,
        title: '放弃修改？',
        message: '你有未保存的修改，确定要放弃吗？',
        cancelLabel: '继续编辑',
        confirmLabel: '放弃',
      );

  Future<void> _save(BuildContext context) async {
    final course = ref.read(courseFormProvider);
    if (course.name.trim().isEmpty) {
      AppHaptics.error();
      showMessage(context, '请填写课程名称');
      return;
    }
    try {
      final result = await ref.read(courseFormProvider.notifier).save(
            platforms: ref
                .read(coursePlatformsFormProvider.notifier)
                .pendingForCurrentName,
          );
      if (!context.mounted) return;
      switch (result) {
        case null:
          AppHaptics.error();
          showMessage(context, '请至少选择一周，否则课程不会显示');
        case false:
          AppHaptics.error();
          showMessage(context, '请先在「学期管理」中创建学期');
        case true:
          AppHaptics.success();
          final isCopy = widget.courseId?.startsWith('copy:') ?? false;
          final isEdit =
              widget.courseId != null && widget.courseId!.isNotEmpty && !isCopy;
          final initial = _initialCourse;
          if (isEdit &&
              initial != null &&
              didCourseSlotChange(
                initial: initial,
                saved: course,
                fullWeek: isFullWeekCourseEdit(widget.courseId),
              )) {
            // 编辑已存在课程且变更了星期/节次/周次：旧网格位置已过期，退出走 0.92 淡出。
            PageMorphCoordinator.invalidateCurrentReturnTarget(context);
          }
          context.pop();
      }
    } catch (e) {
      AppHaptics.error();
      if (context.mounted) showMessage(context, '保存失败：$e');
    }
  }
}

class CourseFormBody extends ConsumerStatefulWidget {
  final Course initial;
  final bool isEdit;

  /// 整周课没有星期、节次，也没有课程平台入口，这三块不显示。
  final bool fullWeek;
  const CourseFormBody({
    super.key,
    required this.initial,
    required this.isEdit,
    this.fullWeek = false,
  });

  @override
  ConsumerState<CourseFormBody> createState() => _CourseFormBodyState();
}

class _CourseFormBodyState extends ConsumerState<CourseFormBody> {
  late final _nameCtrl = _controller(widget.initial.name, (text) {
    ref.read(courseFormProvider.notifier).setName(text);
    // 平台按课程名归属：名字一变，列表跟着换成新名字下的平台。
    ref.read(coursePlatformsFormProvider.notifier).setCourseName(text);
  });
  late final _teacherCtrl = _controller(widget.initial.teacher,
      (text) => ref.read(courseFormProvider.notifier).setTeacher(text));
  late final _locationCtrl = _controller(widget.initial.location,
      (text) => ref.read(courseFormProvider.notifier).setLocation(text));
  late final _notesCtrl = _controller(widget.initial.notes,
      (text) => ref.read(courseFormProvider.notifier).setNotes(text));

  TextEditingController _controller(String? value, ValueChanged<String> update) {
    final controller = TextEditingController(text: value ?? '');
    controller.addListener(() => update(controller.text));
    return controller;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _teacherCtrl.dispose();
    _locationCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 各个交互区块用 Consumer + select 独立订阅自身字段，输入文字时不重建整个表单。
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _FieldLabel('课程名称'),
        _input(_nameCtrl, '如：高等数学'),
        const SizedBox(height: 16),
        const _FieldLabel('教师'),
        _input(_teacherCtrl, '选填'),
        const SizedBox(height: 16),
        const _FieldLabel('教室'),
        _input(_locationCtrl, '选填，如：教三-201'),
        if (!widget.fullWeek) ...const [
          SizedBox(height: 20),
          _FieldLabel('星期'),
          _DaySelector(),
          SizedBox(height: 20),
          _FieldLabel('节次'),
          _SectionSelector(),
        ],
        const SizedBox(height: 20),
        const _FieldLabel('上课周次'),
        const _WeeksSelector(),
        const SizedBox(height: 20),
        const _FieldLabel('卡片颜色'),
        const _ColorSelector(),
        if (!widget.fullWeek) ...const [
          SizedBox(height: 20),
          _PlatformSection(),
        ],
        const SizedBox(height: 20),
        const _FieldLabel('备注'),
        _input(_notesCtrl, '选填', lines: 3),
        if (widget.isEdit) ...[
          const SizedBox(height: 24),
          TextButton.icon(
            onPressed: () => _delete(context),
            icon: Icon(Icons.delete_outline,
                color: Theme.of(context).colorScheme.error),
            label: Text('删除课程',
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ],
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _input(TextEditingController controller, String hint, {int lines = 1}) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(hintText: hint, border: const OutlineInputBorder()),
      textInputAction: lines == 1 ? TextInputAction.next : null,
      maxLines: lines,
    );
  }

  Future<void> _delete(BuildContext context) async {
    final id = widget.initial.id;
    if (id.isEmpty) return;
    final confirmed = await confirmAction(
      context,
      title: '删除课程',
      message: '确定要删除这门课程吗？此操作不可撤销。',
      confirmLabel: '删除',
    );
    if (!confirmed || !context.mounted) return;
    try {
      if (widget.fullWeek) {
        await ref.read(fullWeekCourseRepositoryProvider).delete(id);
      } else {
        await ref.read(courseRepositoryProvider).delete(id);
      }
      AppHaptics.success();
      if (context.mounted) {
        // 课程已删除，下层 Drift 流尚未必完成重建，显式失效返回落点走 0.92 淡出。
        PageMorphCoordinator.invalidateCurrentReturnTarget(context);
        context.pop();
      }
    } catch (e) {
      AppHaptics.error();
      if (context.mounted) showMessage(context, '删除失败：$e');
    }
  }
}

/// 路由级退出保护封装：仅自身订阅草稿差异，避免每次输入重建整个 Scaffold 与表单。
class _CourseEditPopScope extends ConsumerWidget {
  final Course? initialCourse;
  final List<CoursePlatform>? initialPlatforms;
  final PopInvokedWithResultCallback<Object?> onPopInvokedWithResult;
  final Widget child;

  const _CourseEditPopScope({
    required this.initialCourse,
    required this.initialPlatforms,
    required this.onPopInvokedWithResult,
    required this.child,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final initial = initialCourse;
    final baselinePlatforms = initialPlatforms;
    final hasChanges = initial != null &&
        baselinePlatforms != null &&
        hasUnsavedCourseChanges(
          draft: ref.watch(courseFormProvider),
          initial: initial,
          platforms: ref.watch(coursePlatformsFormProvider),
          initialPlatforms: baselinePlatforms,
        );
    return PopScope<Object?>(
      // 路由级退出保护：关闭按钮、系统返回键与返回手势都经过这里。
      canPop: !hasChanges,
      onPopInvokedWithResult: onPopInvokedWithResult,
      child: child,
    );
  }
}

class _DaySelector extends ConsumerWidget {
  const _DaySelector();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dayOfWeek = ref.watch(courseFormProvider.select((c) => c.dayOfWeek));
    return Wrap(
      spacing: 8,
      children: List.generate(7, (i) {
        final day = i + 1;
        return ChoiceChip(
          label: Text('周${AppConstants.weekdayLabels[i]}'),
          selected: dayOfWeek == day,
          onSelected: (_) {
            AppHaptics.tick();
            ref.read(courseFormProvider.notifier).setDayOfWeek(day);
          },
        );
      }),
    );
  }
}

class _SectionSelector extends ConsumerWidget {
  const _SectionSelector();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (startSection, endSection) = ref.watch(
      courseFormProvider.select((c) => (c.startSection, c.endSection)),
    );
    final sectionTimes = ref.watch(sectionTimesProvider);
    return Row(
      children: [
        Expanded(
          child: _SectionDropdown(
            label: '起始',
            value: startSection,
            sectionTimes: sectionTimes,
            onChanged: (v) {
              AppHaptics.tick();
              ref.read(courseFormProvider.notifier).setStartSection(v!);
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _SectionDropdown(
            label: '结束',
            value: endSection,
            sectionTimes: sectionTimes,
            onChanged: (v) {
              AppHaptics.tick();
              ref.read(courseFormProvider.notifier).setEndSection(v!);
            },
          ),
        ),
      ],
    );
  }
}

/// 上课周次选择器：保留逐周点击，同时支持横向滑动或长按拖动连续涂抹勾选/取消，
/// 每划过一周触发细腻的刻度震动。
class _WeeksSelector extends ConsumerStatefulWidget {
  const _WeeksSelector();

  @override
  ConsumerState<_WeeksSelector> createState() => _WeeksSelectorState();
}

class _WeeksSelectorState extends ConsumerState<_WeeksSelector> {
  final Map<int, GlobalKey> _chipKeys = <int, GlobalKey>{};
  Offset? _pointerDownPos;
  bool? _paintSelected;
  int? _lastPaintedWeek;

  GlobalKey _keyFor(int week) => _chipKeys.putIfAbsent(week, () => GlobalKey());

  int? _hitWeek(Offset globalPosition) {
    for (final entry in _chipKeys.entries) {
      final box =
          entry.value.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final rect = (box.localToGlobal(Offset.zero) & box.size).inflate(2);
      if (rect.contains(globalPosition)) return entry.key;
    }
    return null;
  }

  void _startPaint(Offset globalPosition, {Offset? initialDownPos}) {
    final anchor = initialDownPos ?? globalPosition;
    final week = _hitWeek(anchor) ?? _hitWeek(globalPosition);
    if (week == null) return;
    final current = ref.read(courseFormProvider).weeks;
    _paintSelected = !current.contains(week);
    _lastPaintedWeek = null;
    _applyPaint(week);
    if (initialDownPos != null) {
      _updatePaint(globalPosition);
    }
  }

  void _updatePaint(Offset globalPosition) {
    final week = _hitWeek(globalPosition);
    if (week == null) return;
    if (_paintSelected == null) {
      _startPaint(globalPosition);
      return;
    }
    _applyPaint(week);
  }

  void _applyPaint(int week) {
    if (week == _lastPaintedWeek) return;
    _lastPaintedWeek = week;
    final target = _paintSelected;
    if (target == null) return;
    final hasWeek = ref.read(courseFormProvider).weeks.contains(week);
    if (hasWeek != target) {
      AppHaptics.tick();
      ref.read(courseFormProvider.notifier).toggleWeek(week);
    }
  }

  void _endPaint() {
    _paintSelected = null;
    _lastPaintedWeek = null;
  }

  @override
  Widget build(BuildContext context) {
    final weeks = ref.watch(courseFormProvider.select((c) => c.weeks));
    final totalWeeks = ref.watch(
      activeSemesterProvider.select(
        (s) => s.whenOrNull(data: (sem) => sem?.totalWeeks) ?? 18,
      ),
    );
    final theme = Theme.of(context);
    final weekSet = weeks.toSet();
    final form = ref.read(courseFormProvider.notifier);
    Widget action(String label, VoidCallback onPressed) => TextButton(
          onPressed: () {
            AppHaptics.tick();
            onPressed();
          },
          child: Text(label),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            action('全选', () =>
                form.setAllWeeks(List.generate(totalWeeks, (i) => i + 1))),
            action('清空', form.clearWeeks),
            action('单周', () => form.setOddWeeks(totalWeeks)),
            action('双周', () => form.setEvenWeeks(totalWeeks)),
            action('反选', () => form.invertWeeks(totalWeeks)),
          ],
        ),
        Row(
          children: [
            Text(
              '滑动可连续勾选',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const Spacer(),
            Text('已选 ${weeks.length} 周', style: theme.textTheme.labelSmall),
          ],
        ),
        const SizedBox(height: 4),
        Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) {
            if (!mounted) return;
            _pointerDownPos = e.position;
          },
          onPointerUp: (_) {
            if (!mounted) return;
            _pointerDownPos = null;
          },
          onPointerCancel: (_) {
            if (!mounted) return;
            _pointerDownPos = null;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (d) =>
                _startPaint(d.globalPosition, initialDownPos: _pointerDownPos),
            onHorizontalDragUpdate: (d) => _updatePaint(d.globalPosition),
            onHorizontalDragEnd: (_) => _endPaint(),
            onHorizontalDragCancel: _endPaint,
            onLongPressStart: (d) =>
                _startPaint(d.globalPosition, initialDownPos: _pointerDownPos),
            onLongPressMoveUpdate: (d) => _updatePaint(d.globalPosition),
            onLongPressEnd: (_) => _endPaint(),
            onLongPressCancel: _endPaint,
            child: Wrap(
              key: const Key('course-edit-weeks-wrap'),
              spacing: 6,
              runSpacing: 6,
              children: List.generate(totalWeeks, (i) {
                final w = i + 1;
                return KeyedSubtree(
                  key: _keyFor(w),
                  child: FilterChip(
                    label: Text('$w'),
                    selected: weekSet.contains(w),
                    onSelected: (_) {
                      AppHaptics.tick();
                      form.toggleWeek(w);
                    },
                  ),
                );
              }),
            ),
          ),
        ),
      ],
    );
  }
}

class _ColorSelector extends ConsumerWidget {
  const _ColorSelector();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorValue =
        ref.watch(courseFormProvider.select((c) => c.colorValue));
    final theme = Theme.of(context);
    final paletteStyle = ref.watch(coursePaletteStyleProvider);
    final displayColor =
        AppConstants.courseDisplayColor(colorValue, style: paletteStyle);
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: AppConstants.courseSwatchPalette(paletteStyle).map((c) {
        final selected = displayColor == c;
        return TactilePress(
          pressedScale: 0.88,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () {
              AppHaptics.tick();
              if (!selected) {
                ref.read(courseFormProvider.notifier).setColor(c);
              }
            },
            child: SpringValueBuilder(
              target: selected ? 1.12 : 1.0,
              spring: AppMotion.pop,
              builder: (context, scale, child) =>
                  Transform.scale(scale: scale, child: child),
              child: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Color(AppConstants.courseDisplayColor(
                    c,
                    dark: theme.brightness == Brightness.dark,
                    style: paletteStyle,
                  )),
                  shape: BoxShape.circle,
                  border: selected
                      ? Border.all(
                          color: theme.colorScheme.onSurface,
                          width: 2,
                        )
                      : null,
                ),
                child: selected
                    ? const Icon(Icons.check, color: Colors.white, size: 18)
                    : null,
              ),
            ),
          ),
        );
      }).toList(),
    );
  }
}

/// 「课程平台」区块：列表 + 添加/编辑/删除。改动随页面「保存」一起持久化。
class _PlatformSection extends ConsumerWidget {
  const _PlatformSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final courseName =
        ref.watch(courseFormProvider.select((c) => c.name.trim()));
    final platforms = ref.watch(coursePlatformsFormProvider);
    final notifier = ref.read(coursePlatformsFormProvider.notifier);

    Future<void> edit(int? index) async {
      final result = await showDialog<CoursePlatform>(
        context: context,
        builder: (_) => _CoursePlatformDialog(
          initial: index == null ? null : platforms[index],
        ),
      );
      if (result == null) return;
      if (index == null) {
        notifier.add(result);
      } else {
        notifier.replaceAt(index, result);
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(child: _FieldLabel('课程平台')),
            TextButton.icon(
              onPressed: () => edit(null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加平台'),
            ),
          ],
        ),
        Text(
          courseName.isEmpty
              ? '本学期所有同名课程共享这些平台'
              : '本学期所有名为“$courseName”的课程共享这些平台',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        for (var i = 0; i < platforms.length; i++)
          Card(
            margin: const EdgeInsets.only(bottom: 8),
            child: ListTile(
              leading: Icon(coursePlatformIcon(platforms[i].purpose)),
              title: Text(coursePlatformTitle(platforms[i])),
              subtitle: platforms[i].url == null
                  ? null
                  : Text(
                      platformUrlLabel(platforms[i].url!),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: '删除平台',
                onPressed: () {
                  notifier.removeAt(i);
                },
              ),
              onTap: () => edit(i),
            ),
          ),
      ],
    );
  }
}

/// 新增与修改课程平台共用的弹窗：用途、平台名（必填）、链接（可选）。
class _CoursePlatformDialog extends StatefulWidget {
  final CoursePlatform? initial;
  const _CoursePlatformDialog({this.initial});

  @override
  State<_CoursePlatformDialog> createState() => _CoursePlatformDialogState();
}

class _CoursePlatformDialogState extends State<_CoursePlatformDialog> {
  late CoursePlatformPurpose _purpose =
      widget.initial?.purpose ?? CoursePlatformPurpose.onlineCourse;
  late final _nameCtrl = TextEditingController(text: widget.initial?.name);
  late final _urlCtrl = TextEditingController(
    text: widget.initial?.url == null
        ? null
        : platformUrlLabel(widget.initial!.url!),
  );
  String? _nameError;
  String? _urlError;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _nameError = '请填写平台名');
      return;
    }
    final url = normalizePlatformUrl(_urlCtrl.text);
    if (url.isNotEmpty && !isAllowedPlatformUrl(url)) {
      setState(() => _urlError = '需为 http(s):// 开头的完整地址或邮箱');
      return;
    }
    Navigator.of(context).pop(CoursePlatform(
      purpose: _purpose,
      name: name,
      url: url.isEmpty ? null : url,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.initial == null ? '添加平台' : '编辑平台'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<CoursePlatformPurpose>(
              initialValue: _purpose,
              decoration: const InputDecoration(labelText: '用途'),
              items: [
                for (final purpose in CoursePlatformPurpose.values)
                  DropdownMenuItem(
                    value: purpose,
                    child: Row(
                      children: [
                        Icon(coursePlatformIcon(purpose), size: 20),
                        const SizedBox(width: 10),
                        Text(purpose.label),
                      ],
                    ),
                  ),
              ],
              onChanged: (v) {
                if (v != null) setState(() => _purpose = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _nameCtrl,
              decoration: InputDecoration(
                labelText: '平台名',
                hintText: '如：学习通',
                errorText: _nameError,
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _urlCtrl,
              decoration: InputDecoration(
                labelText: '链接或邮箱（可选）',
                hintText: 'https:// 或 name@example.com',
                errorText: _urlError,
                errorMaxLines: 2,
              ),
              keyboardType: TextInputType.url,
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  const _FieldLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
          text,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
      );
}

class _SectionDropdown extends StatelessWidget {
  final String label;
  final int value;
  final Map<int, SectionTime> sectionTimes;
  final void Function(int?) onChanged;

  const _SectionDropdown({
    required this.label,
    required this.value,
    required this.sectionTimes,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final maxSections = sectionTimes.length;
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: value > 0 && value <= maxSections ? value : null,
          isExpanded: true,
          items: List.generate(maxSections, (i) {
            final s = i + 1;
            final sectionTime = sectionTimes[s];
            final display = sectionTime != null &&
                    sectionTime.startTime.isNotEmpty
                ? '第$s节 · ${sectionTime.timeRange}'
                : '第$s节';
            return DropdownMenuItem(
              value: s,
              child: Text(display),
            );
          }),
          onChanged: onChanged,
        ),
      ),
    );
  }
}
