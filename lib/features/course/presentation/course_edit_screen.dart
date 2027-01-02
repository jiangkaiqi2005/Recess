import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/course.dart';
import 'package:recess/core/motion/page_morph.dart';
import 'package:recess/core/theme/app_theme.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/core/widgets/load_failed_view.dart';
import 'package:recess/core/widgets/tactile_press.dart';
import 'package:recess/features/course/application/course_edit_session.dart';
import 'package:recess/features/course/presentation/course_color_selector.dart';
import 'package:recess/features/course/presentation/course_mini_timetable.dart';
import 'package:recess/features/course/presentation/course_platform_section.dart';
import 'package:recess/features/course/presentation/course_section_stepper.dart';
import 'package:recess/features/course/presentation/course_weeks_selector.dart';

class CourseEditScreen extends ConsumerWidget {
  final String? courseId;
  final CourseEditTarget? target;

  const CourseEditScreen({super.key, this.courseId, this.target})
    : assert(courseId == null || target == null, '不能同时传入 courseId 与 target');

  CourseEditTarget get _effectiveTarget =>
      target ?? CourseEditTarget.fromRouteExtra(courseId);

  String _appBarTitle(CourseEditTarget target) {
    if (target.isFullWeek) return '编辑整周课';
    return target.isEdit ? '编辑课程' : '添加课程';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final effectiveTarget = _effectiveTarget;
    // 仅订阅加载/错误/初始课程阶段，输入任意字段不触发整页重建，同时自然保活 autoDispose 会话。
    final phase = ref.watch(
      courseEditSessionProvider(effectiveTarget).select(
        (async) => (
          isLoading: async.isLoading,
          hasError: async.hasError,
          initialCourse: async.valueOrNull?.initialCourse,
        ),
      ),
    );
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return _CourseEditPopScope(
      target: effectiveTarget,
      onPopInvokedWithResult: (didPop, result) =>
          _handlePopInvoked(context, didPop),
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
              child: _AppBarCircleButton(
                buttonKey: const Key('course-edit-close-button'),
                tooltip: '关闭',
                backgroundColor: colorScheme.surface,
                borderSide: BorderSide(color: colorScheme.outlineVariant),
                icon: Icons.close,
                iconSize: 19,
                iconColor: colorScheme.onSurfaceVariant,
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
          ),
          title: Text(
            _appBarTitle(effectiveTarget),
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
                  target: effectiveTarget,
                  onPressed: () => _save(context, ref, effectiveTarget),
                ),
              ),
            ),
          ],
        ),
        body: GestureDetector(
          onTap: () => FocusScope.of(context).unfocus(),
          behavior: HitTestBehavior.translucent,
          child: phase.hasError
              ? LoadFailedView(
                  title: '课程加载失败',
                  message: '课程数据没有读取出来，点击重试重新加载',
                  onRetry: () =>
                      ref.invalidate(courseEditSessionProvider(effectiveTarget)),
                )
              : (phase.isLoading || phase.initialCourse == null)
                  ? const Center(child: CircularProgressIndicator())
                  : CourseFormBody(
                      target: effectiveTarget,
                      initial: phase.initialCourse!,
                    ),
        ),
      ),
    );
  }

  Future<void> _handlePopInvoked(BuildContext context, bool didPop) async {
    if (didPop) return;
    if (context.mounted && await _confirmDiscard(context) && context.mounted) {
      context.pop();
    }
  }

  Future<bool> _confirmDiscard(BuildContext context) => confirmAction(
        context,
        title: '放弃修改？',
        message: '你有未保存的修改，确定要放弃吗？',
        cancelLabel: '继续编辑',
        confirmLabel: '放弃',
      );

  Future<void> _save(
    BuildContext context,
    WidgetRef ref,
    CourseEditTarget target,
  ) async {
    try {
      final result =
          await ref.read(courseEditSessionProvider(target).notifier).save();
      if (!context.mounted) return;
      switch (result) {
        case CourseSaveInvalid(reason: CourseSaveValidationError.missingName):
          AppHaptics.error();
          showMessage(context, '请填写课程名称');
        case CourseSaveInvalid(
            reason: CourseSaveValidationError.noActiveSemester,
          ):
          AppHaptics.error();
          showMessage(context, '请先在「学期管理」中创建学期');
        case CourseSaveInvalid(reason: CourseSaveValidationError.missingWeeks):
          AppHaptics.error();
          showMessage(context, '请至少选择一周，否则课程不会显示');
        case CourseSaved(:final slotChanged):
          AppHaptics.success();
          if (slotChanged) {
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

/// 顶栏 36×36 圆形操作钮（使用 Material CircleBorder，避免与 8 颗色板圆形 Container 混淆）。
class _AppBarCircleButton extends StatelessWidget {
  final Key buttonKey;
  final String tooltip;
  final Color backgroundColor;
  final BorderSide borderSide;
  final double elevation;
  final Color? shadowColor;
  final IconData icon;
  final double iconSize;
  final Color iconColor;
  final VoidCallback onPressed;

  const _AppBarCircleButton({
    required this.buttonKey,
    required this.tooltip,
    required this.backgroundColor,
    this.borderSide = BorderSide.none,
    this.elevation = 0,
    this.shadowColor,
    required this.icon,
    required this.iconSize,
    required this.iconColor,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TactilePress(
        pressedScale: 0.92,
        child: Material(
          key: buttonKey,
          color: backgroundColor,
          elevation: elevation,
          shadowColor: shadowColor,
          shape: CircleBorder(side: borderSide),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox.square(
              dimension: 36,
              child: Icon(icon, size: iconSize, color: iconColor),
            ),
          ),
        ),
      ),
    );
  }
}

/// 顶栏右侧 36×36 圆形保存钮：按布尔脏态订阅，有改动时点亮为 App 主题蓝。
class _SaveCircleButton extends ConsumerWidget {
  final CourseEditTarget target;
  final VoidCallback onPressed;

  const _SaveCircleButton({
    required this.target,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDirty = ref.watch(
      courseEditSessionProvider(target).select(
        (async) => async.valueOrNull?.hasUnsavedChanges ?? false,
      ),
    );
    final colorScheme = Theme.of(context).colorScheme;
    return _AppBarCircleButton(
      buttonKey: const Key('course-edit-save-button'),
      tooltip: '保存',
      backgroundColor:
          isDirty ? colorScheme.primary : colorScheme.primaryContainer,
      elevation: isDirty ? 2 : 0,
      shadowColor: colorScheme.primary.withAlpha(90),
      icon: Icons.check,
      iconSize: 20,
      iconColor:
          isDirty ? colorScheme.onPrimary : colorScheme.onPrimaryContainer,
      onPressed: onPressed,
    );
  }
}

/// 路由级退出保护封装：按布尔脏态订阅，避免已脏后继续输入重复重建自身或下层表单。
class _CourseEditPopScope extends ConsumerWidget {
  final CourseEditTarget target;
  final PopInvokedWithResultCallback<Object?> onPopInvokedWithResult;
  final Widget child;

  const _CourseEditPopScope({
    required this.target,
    required this.onPopInvokedWithResult,
    required this.child,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasChanges = ref.watch(
      courseEditSessionProvider(target).select(
        (async) => async.valueOrNull?.hasUnsavedChanges ?? false,
      ),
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
  final CourseEditTarget target;
  final Course initial;

  const CourseFormBody({
    super.key,
    required this.target,
    required this.initial,
  });

  @override
  ConsumerState<CourseFormBody> createState() => _CourseFormBodyState();
}

class _CourseFormBodyState extends ConsumerState<CourseFormBody> {
  CourseEditSessionNotifier get _session =>
      ref.read(courseEditSessionProvider(widget.target).notifier);

  late final _nameCtrl = _controller(
    widget.initial.name,
    (text) => unawaited(_session.setName(text)),
  );
  late final _teacherCtrl =
      _controller(widget.initial.teacher, (text) => _session.setTeacher(text));
  late final _locationCtrl =
      _controller(widget.initial.location, (text) => _session.setLocation(text));
  late final _notesCtrl =
      _controller(widget.initial.notes, (text) => _session.setNotes(text));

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
    final target = widget.target;
    final isFullWeek = target.isFullWeek;

    // 各个交互区块用 Consumer + select 独立订阅自身字段，输入文字时不重建整个表单。
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: CourseMiniTimetableCard(
            key: const Key('course-edit-mini-timetable'),
            target: target,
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
                CourseColorSelector(
                  key: const Key('course-edit-color-section'),
                  target: target,
                ),
                if (!isFullWeek) ...[
                  const SizedBox(height: 14),
                  CourseSectionStepper(
                    key: const Key('course-edit-section-stepper'),
                    target: target,
                  ),
                ],
                const SizedBox(height: 14),
                CourseWeeksSelector(
                  key: const Key('course-edit-weeks-section'),
                  target: target,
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
                if (!isFullWeek) ...[
                  const SizedBox(height: 16),
                  CoursePlatformSection(
                    key: const Key('course-edit-platform-section'),
                    target: target,
                  ),
                ],
                const SizedBox(height: 14),
                // TextField 3：备注
                _SoftNotesField(controller: _notesCtrl),
                if (target.isEdit) ...[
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
    if (!widget.target.isEdit) return;
    final confirmed = await confirmAction(
      context,
      title: '删除课程',
      message: '确定要删除这门课程吗？此操作不可撤销。',
      confirmLabel: '删除',
    );
    if (!confirmed || !context.mounted) return;
    try {
      final deleted = await _session.delete();
      if (!deleted || !context.mounted) return;
      AppHaptics.success();
      // 课程已删除，下层 Drift 流尚未必完成重建，显式失效返回落点走 0.92 淡出。
      PageMorphCoordinator.invalidateCurrentReturnTarget(context);
      context.pop();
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

    OutlineInputBorder border(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(13),
          borderSide: BorderSide(color: color, width: 1.5),
        );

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
        border: border(Colors.transparent),
        enabledBorder: border(Colors.transparent),
        focusedBorder: border(colorScheme.primary),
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
