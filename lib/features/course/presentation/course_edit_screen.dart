import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/models/course_platform.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/load_failed_view.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/features/course/application/course_form_provider.dart';
import 'package:recess/features/course/application/course_platforms_provider.dart';
import 'package:recess/features/course/domain/unsaved_course_changes.dart';
import 'package:recess/features/course/presentation/course_color_selector.dart';
import 'package:recess/features/course/presentation/course_mini_timetable.dart';
import 'package:recess/features/course/presentation/course_platform_section.dart';
import 'package:recess/features/course/presentation/course_section_stepper.dart';
import 'package:recess/features/course/presentation/course_weeks_selector.dart';

class CourseEditScreen extends ConsumerStatefulWidget {
  final String? courseId;
  const CourseEditScreen({super.key, this.courseId});

  @override
  ConsumerState<CourseEditScreen> createState() => _CourseEditScreenState();
}

class _CourseEditScreenState extends ConsumerState<CourseEditScreen> {
  bool _initialized = false;
  bool _formReady = false;
  Course? _initialCourse;
  List<CoursePlatform>? _initialPlatforms;

  @override
  Widget build(BuildContext context) {
    final initAsync = ref.watch(courseInitialProvider(widget.courseId));
    final isCopy = widget.courseId?.startsWith('copy:') ?? false;
    final isEdit =
        widget.courseId != null && widget.courseId!.isNotEmpty && !isCopy;
    final fullWeek = isFullWeekCourseEdit(widget.courseId);
    final theme = Theme.of(context);
    // 由页面持有表单与平台两个 autoDispose notifier，既避免 init 微任务与首帧挂载之间
    // 被回收重置，也避免平台区块滚出视口时丢失已加载草稿；监听 .notifier 不触发重建。
    ref.watch(courseFormProvider.notifier);
    ref.watch(coursePlatformsFormProvider.notifier);

    return _CourseEditPopScope(
      initialCourse: _initialCourse,
      initialPlatforms: _initialPlatforms,
      onPopInvokedWithResult: _handlePopInvoked,
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          centerTitle: true,
          backgroundColor: theme.scaffoldBackgroundColor,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          leadingWidth: 56,
          leading: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: _CloseCircleButton(
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
          ),
          title: Text(
            fullWeek ? '编辑整周课' : (isEdit ? '编辑课程' : '添加课程'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: _SaveCircleButton(
                  initialCourse: _initialCourse,
                  initialPlatforms: _initialPlatforms,
                  onPressed: () => _save(context),
                ),
              ),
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
                  if (!mounted) return;
                  ref
                      .read(courseFormProvider.notifier)
                      .init(initial, fullWeek: fullWeek);
                  setState(() => _formReady = true);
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
              // 等待微任务把真实 initial 写入 courseFormProvider 后再首次挂载表单，
              // 彻底消除第 0 帧默认占位态（周一 1–2 节/空名）闪动与入页伪下落弹簧动画。
              if (!_formReady) {
                return const Center(child: CircularProgressIndicator());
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

/// 顶栏左侧 36×36 圆形关闭钮（使用 Material CircleBorder，避免与 8 颗色板圆形 Container 混淆）。
class _CloseCircleButton extends StatelessWidget {
  final VoidCallback onPressed;
  const _CloseCircleButton({required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: '关闭',
      child: TactilePress(
        pressedScale: 0.92,
        child: Material(
          key: const Key('course-edit-close-button'),
          color: colorScheme.surface,
          shape: CircleBorder(
            side: BorderSide(color: colorScheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: 36,
              child: Icon(
                Icons.close,
                size: 19,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏右侧 36×36 圆形保存钮：按布尔脏态订阅，有改动时点亮为 App 主题蓝。
class _SaveCircleButton extends ConsumerWidget {
  final Course? initialCourse;
  final List<CoursePlatform>? initialPlatforms;
  final VoidCallback onPressed;

  const _SaveCircleButton({
    required this.initialCourse,
    required this.initialPlatforms,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDirty = watchCourseUnsavedChanges(
      ref,
      initialCourse: initialCourse,
      initialPlatforms: initialPlatforms,
    );
    final colorScheme = Theme.of(context).colorScheme;
    final backgroundColor =
        isDirty ? colorScheme.primary : colorScheme.primaryContainer;
    final foregroundColor =
        isDirty ? colorScheme.onPrimary : colorScheme.onPrimaryContainer;

    return Tooltip(
      message: '保存',
      child: TactilePress(
        pressedScale: 0.92,
        child: Material(
          key: const Key('course-edit-save-button'),
          color: backgroundColor,
          elevation: isDirty ? 2 : 0,
          shadowColor: colorScheme.primary.withAlpha(90),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: 36,
              child: Icon(
                Icons.check,
                size: 20,
                color: foregroundColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 路由级退出保护封装：按布尔脏态订阅，避免已脏后继续输入重复重建自身或下层表单。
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
    final hasChanges = watchCourseUnsavedChanges(
      ref,
      initialCourse: initialCourse,
      initialPlatforms: initialPlatforms,
    );
    return PopScope<Object?>(
      // 路由级退出保护：关闭按钮、系统返回键与返回手势都经过这里。
      canPop: !hasChanges,
      onPopInvokedWithResult: onPopInvokedWithResult,
      child: child,
    );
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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final colorScheme = theme.colorScheme;

    // 各个交互区块用 Consumer + select 独立订阅自身字段，输入文字时不重建整个表单。
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: CourseMiniTimetableCard(
            key: const Key('course-edit-mini-timetable'),
            fullWeek: widget.fullWeek,
          ),
        ),
        DecoratedSliver(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border(
              top: BorderSide(
                color: colorScheme.outlineVariant.withAlpha(
                  isDark ? 160 : 185,
                ),
              ),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(isDark ? 70 : 13),
                blurRadius: 24,
                offset: const Offset(0, -6),
              ),
            ],
          ),
          sliver: SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
            sliver: SliverList.list(
              children: [
                // TextField 0：大号无框课程名称
                TextField(
                  controller: _nameCtrl,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    hintText: '输入课程名称…',
                    hintStyle: TextStyle(
                      color: colorScheme.onSurfaceVariant.withAlpha(155),
                      fontWeight: FontWeight.w600,
                    ),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
                const SizedBox(height: 10),
                const CourseColorSelector(
                  key: Key('course-edit-color-section'),
                ),
                if (!widget.fullWeek) ...const [
                  SizedBox(height: 14),
                  CourseSectionStepper(
                    key: Key('course-edit-section-stepper'),
                  ),
                ],
                const SizedBox(height: 14),
                const CourseWeeksSelector(
                  key: Key('course-edit-weeks-section'),
                ),
                const SizedBox(height: 14),
                // TextField 1（左：教师）与 TextField 2（右：教室）
                Row(
                  children: [
                    Expanded(
                      child: _SoftCompactField(
                        controller: _teacherCtrl,
                        icon: Icons.person_outline,
                        hintText: '教师（选填）',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _SoftCompactField(
                        controller: _locationCtrl,
                        icon: Icons.location_on_outlined,
                        hintText: '教室（选填）',
                      ),
                    ),
                  ],
                ),
                if (!widget.fullWeek) ...const [
                  SizedBox(height: 16),
                  CoursePlatformSection(
                    key: Key('course-edit-platform-section'),
                  ),
                ],
                const SizedBox(height: 14),
                // TextField 3：备注
                _SoftNotesField(controller: _notesCtrl),
                if (widget.isEdit) ...[
                  const SizedBox(height: 18),
                  TactilePress(
                    child: SizedBox(
                      width: double.infinity,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          backgroundColor: colorScheme.error.withAlpha(
                            isDark ? 36 : 24,
                          ),
                          foregroundColor: colorScheme.error,
                          minimumSize: const Size.fromHeight(46),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        onPressed: () => _delete(context),
                        icon: const Icon(Icons.delete_outline, size: 19),
                        label: const Text('删除课程'),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: ColoredBox(color: colorScheme.surface),
        ),
      ],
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

/// 软底圆角单行输入框（教师 / 教室双栏复用）。
class _SoftCompactField extends StatelessWidget {
  final TextEditingController controller;
  final IconData icon;
  final String hintText;

  const _SoftCompactField({
    required this.controller,
    required this.icon,
    required this.hintText,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final fillColor = AppColors.surfaceMuted(theme.brightness);

    return TextField(
      controller: controller,
      textInputAction: TextInputAction.next,
      style: theme.textTheme.bodyMedium?.copyWith(fontSize: 13.5),
      decoration: InputDecoration(
        hintText: hintText,
        hintStyle: TextStyle(
          fontSize: 13.5,
          color: colorScheme.onSurfaceVariant.withAlpha(155),
        ),
        prefixIcon: Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        prefixIconConstraints:
            const BoxConstraints(minWidth: 36, minHeight: 36),
        filled: true,
        fillColor: fillColor,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Colors.transparent, width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: const BorderSide(color: Colors.transparent, width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
      ),
    );
  }
}

/// 软底圆角多行备注框：前导图标与首行对齐，获焦时高亮描边。
class _SoftNotesField extends StatelessWidget {
  final TextEditingController controller;
  const _SoftNotesField({required this.controller});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final fillColor = AppColors.surfaceMuted(theme.brightness);

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return DecoratedBox(
            decoration: BoxDecoration(
              color: focused ? colorScheme.surface : fillColor,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(
                color: focused ? colorScheme.primary : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 10, 12, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.notes_outlined,
                      size: 18,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 2,
                      maxLines: 4,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        height: 1.45,
                      ),
                      decoration: InputDecoration(
                        hintText: '备注（选填）',
                        hintStyle: TextStyle(
                          fontSize: 13.5,
                          color: colorScheme.onSurfaceVariant.withAlpha(155),
                        ),
                        filled: false,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
