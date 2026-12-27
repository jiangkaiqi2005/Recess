import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:recess/core/haptics/app_haptics.dart';
import 'package:recess/core/models/import_diagnostic.dart';
import 'package:recess/core/widgets/action_feedback.dart';
import 'package:recess/features/import/application/import_provider.dart';
import 'import_confirm_dialog.dart';
import 'import_preview_list.dart';
import 'import_target_semester.dart';

/// 文件导入流程：选择文件 → 解析 → 预览勾选 → 确认导入。
class ImportScreen extends ConsumerWidget {
  const ImportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(importProvider, (previous, next) {
      if (next.status == ImportStatus.preview &&
          next.errorMessage != null &&
          previous?.status == ImportStatus.importing) {
        AppHaptics.error();
        showMessage(context, next.errorMessage!);
      } else if (next.status == ImportStatus.done &&
          previous?.status != ImportStatus.done) {
        AppHaptics.success();
      } else if (next.status == ImportStatus.error &&
          previous?.status != ImportStatus.error) {
        AppHaptics.error();
      }
    });
    final state = ref.watch(importProvider);
    final notifier = ref.read(importProvider.notifier);
    final count = state.status == ImportStatus.preview ? state.selectedCount : null;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          Future.microtask(() {
            if (notifier.mounted) notifier.reset();
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('导入课程'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
        body: _buildBody(context, state, notifier),
        floatingActionButton: count != null
            ? FloatingActionButton.extended(
                onPressed: count > 0
                    ? () => _confirmAndImport(context, ref, notifier)
                    : null,
                icon: const Icon(Icons.download_done),
                label: Text('导入 $count 门'),
              )
            : null,
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    ImportState state,
    ImportNotifier notifier,
  ) {
    final theme = Theme.of(context);
    switch (state.status) {
      case ImportStatus.idle:
      case ImportStatus.picking:
        final busy = state.status == ImportStatus.picking;
        return Column(
          children: [
            if (!busy)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: ImportTargetSemester(),
              ),
            Expanded(
              child: _statusView(
                context,
                icon: Icons.file_upload_outlined,
                color: theme.colorScheme.primary,
                title: '从文件导入课程',
                description: '支持 .ics（日历导出）与 .json（课程模板）。',
                action: FilledButton.icon(
                  onPressed: busy ? null : notifier.pickAndParse,
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.folder_open),
                  label: Text(busy ? '请选择文件…' : '选择文件'),
                ),
              ),
            ),
          ],
        );
      case ImportStatus.parsing:
      case ImportStatus.importing:
        return const Center(child: CircularProgressIndicator());
      case ImportStatus.preview:
        return _PreviewList(state: state);
      case ImportStatus.done:
        return _statusView(
          context,
          icon: Icons.check_circle_outline,
          color: const Color(0xFF34B37E),
          title: importSummary(state.mode, state.importedCount),
          diagnostics: state.diagnostics,
          action: FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('完成'),
          ),
        );
      case ImportStatus.error:
        return _statusView(
          context,
          icon: Icons.error_outline,
          color: theme.colorScheme.error,
          title: '导入失败',
          description: state.errorMessage ?? '未知错误',
          diagnostics: state.diagnostics,
          failed: true,
          action: FilledButton(onPressed: notifier.reset, child: const Text('返回')),
        );
    }
  }

  /// 二次确认后再执行导入（替换/合并均需确认）。
  Future<void> _confirmAndImport(
    BuildContext context,
    WidgetRef ref,
    ImportNotifier notifier,
  ) async {
    final submission = await notifier.prepareImport();
    if (submission == null || !context.mounted) return;
    if (await confirmImportSubmission(context, ref, submission)) {
      await notifier.confirmImport(submission);
    }
  }

  Widget _statusView(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    required Widget action,
    String? description,
    List<ImportDiagnostic> diagnostics = const [],
    bool failed = false,
  }) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 72, color: color),
            const SizedBox(height: 24),
            Text(title, style: theme.textTheme.titleLarge,
                textAlign: description == null ? TextAlign.center : null),
            if (description != null) ...[
              const SizedBox(height: 8),
              Text(
                description,
                style: failed
                    ? theme.textTheme.bodyMedium
                    : theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                textAlign: TextAlign.center,
              ),
            ],
            if (diagnostics.isNotEmpty) ...[
              const SizedBox(height: 16),
              ImportDiagnosticsCard(
                diagnostics: diagnostics,
                initiallyExpanded: failed,
              ),
            ],
            const SizedBox(height: 24),
            action,
          ],
        ),
      ),
    );
  }
}

/// 解析后的预览列表，可逐条勾选。
class _PreviewList extends ConsumerWidget {
  final ImportState state;

  const _PreviewList({required this.state});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final notifier = ref.read(importProvider.notifier);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Text('共解析 ${state.courses.length} 门',
                  style: theme.textTheme.titleSmall),
              const Spacer(),
              TextButton(
                onPressed: () => notifier.setAllSelected(true),
                child: const Text('全选'),
              ),
              TextButton(
                onPressed: () => notifier.setAllSelected(false),
                child: const Text('全不选'),
              ),
            ],
          ),
        ),
        ImportModeSelector(
          mode: state.mode,
          onChanged: (mode) {
            AppHaptics.tick();
            notifier.setMode(mode);
          },
        ),
        if (state.diagnostics.isNotEmpty)
          ImportDiagnosticsCard(diagnostics: state.diagnostics),
        Expanded(
          child: ImportPreviewList(
            courses: state.courses,
            mode: state.mode,
            divider: true,
            onToggle: (index) {
              AppHaptics.tick();
              notifier.toggleSelected(index);
            },
          ),
        ),
      ],
    );
  }
}

/// 导入诊断摘要卡片：「N 条记录未完整导入」+ 可展开的逐条原因。
///
/// 预览、错误、完成页共用；只呈现信息，不阻断有效课程的导入。
class ImportDiagnosticsCard extends StatefulWidget {
  final List<ImportDiagnostic> diagnostics;

  /// 错误页（零有效课程）直接展开具体原因。
  final bool initiallyExpanded;

  const ImportDiagnosticsCard({
    super.key,
    required this.diagnostics,
    this.initiallyExpanded = false,
  });

  @override
  State<ImportDiagnosticsCard> createState() => _ImportDiagnosticsCardState();
}

class _ImportDiagnosticsCardState extends State<ImportDiagnosticsCard> {
  late bool _expanded = widget.initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final skipped = widget.diagnostics
        .where((d) => d.kind == ImportDiagnosticKind.skipped)
        .length;
    final partial = widget.diagnostics.length - skipped;
    final parts = [
      if (skipped > 0) '跳过 $skipped 条',
      if (partial > 0) '部分忽略 $partial 条',
    ];
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline,
                  size: 18, color: theme.colorScheme.onSecondaryContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '未完整导入：${parts.join('，')}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Text(_expanded ? '收起' : '查看原因'),
              ),
            ],
          ),
          if (_expanded)
            ...widget.diagnostics.map(
              (d) => Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  d.message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
