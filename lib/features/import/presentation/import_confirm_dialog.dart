import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/data/providers/database_providers.dart';
import 'package:recess/features/import/application/import_commit.dart';
import 'package:recess/features/import/domain/import_course.dart';

/// 两个入口均按提交快照计数。替换会同时清除普通课和整周课。
Future<bool> confirmImportSubmission(
  BuildContext context,
  WidgetRef ref,
  ImportSubmission submission,
) async {
  if (submission.isEmpty) return false;
  final courses = ref.read(courseRepositoryProvider);
  final fullWeek = ref.read(fullWeekCourseRepositoryProvider);
  final id = submission.semesterId;
  final existing = (await courses.getCourses(id)).length +
      (await fullWeek.getAll(id)).length;
  if (!context.mounted) return false;
  return showImportConfirmDialog(
    context,
    mode: submission.mode,
    importCount: submission.count,
    existingCount: existing,
  );
}

String importSummary(ImportMode mode, int count) => mode == ImportMode.merge
    ? '已在现有课表中追加 $count 门课程'
    : '已用 $count 门课程替换当前课表';

/// 导入执行前的二次确认弹窗。返回 true 表示用户确认继续。
Future<bool> showImportConfirmDialog(
  BuildContext context, {
  required ImportMode mode,
  required int importCount,
  required int existingCount,
}) {
  final isReplace = mode == ImportMode.replace;
  final message = isReplace
      ? '将删除当前学期的 $existingCount 门现有课程，导入所选 $importCount 门课程。'
          '\n\n此操作不可撤销。'
      : '将在现有 $existingCount 门课程的基础上，追加导入 $importCount 门课程。'
          '\n\n与现有课程时间冲突的条目会在预览中提示。';
  return confirmAction(
    context,
    title: isReplace ? '替换当前课表？' : '合并到当前课表？',
    message: message,
    confirmLabel: isReplace ? '替换' : '追加',
    filled: true,
  );
}
